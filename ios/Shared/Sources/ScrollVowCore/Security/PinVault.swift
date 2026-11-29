import CommonCrypto
import Foundation

// MARK: - Format rules

enum PinFormatError: Error, Equatable, Sendable {
    case wrongLength(minimum: Int, maximum: Int)
    case notDigits
    case tooSimple

    var message: String {
        switch self {
        case .wrongLength(let minimum, let maximum):
            return "Use between \(minimum) and \(maximum) digits."
        case .notDigits:
            return "A PIN can only contain the digits 0 to 9."
        case .tooSimple:
            return "That PIN is too easy to guess. Avoid repeated or sequential digits."
        }
    }
}

enum PinPolicy {
    static let minimumLength = 4
    static let maximumLength = 8

    static func validate(_ pin: String) -> PinFormatError? {
        guard (minimumLength...maximumLength).contains(pin.count) else {
            return .wrongLength(minimum: minimumLength, maximum: maximumLength)
        }
        let digits = pin.compactMap { character -> Int? in
            guard character.isASCII else { return nil }
            return character.wholeNumberValue
        }
        guard digits.count == pin.count else {
            return .notDigits
        }
        if Set(digits).count == 1 {
            return .tooSimple
        }
        let steps = zip(digits, digits.dropFirst()).map { $1 - $0 }
        if steps.allSatisfy({ $0 == 1 }) || steps.allSatisfy({ $0 == -1 }) {
            return .tooSimple
        }
        return nil
    }
}

// MARK: - Derivation

/// What is stored instead of the PIN. The PIN itself is never written
/// anywhere, never logged, and never leaves the process.
struct PinRecord: Codable, Equatable, Sendable {
    var version: Int
    var algorithm: String
    var iterations: Int
    var salt: Data
    var hash: Data
    var createdAt: Date
}

enum PinHasher {
    static let algorithm = "pbkdf2-hmac-sha256"
    /// OWASP's current recommendation for PBKDF2-HMAC-SHA256. A numeric PIN
    /// has little entropy, so key stretching only raises the cost of an
    /// offline attack; the Keychain and the attempt limiter do the real work.
    static let defaultIterations = 600_000
    static let saltLength = 16
    static let keyLength = 32

    static func randomSalt() -> Data {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<saltLength).map { _ in
            UInt8.random(in: UInt8.min...UInt8.max, using: &generator)
        }
        return Data(bytes)
    }

    static func derive(pin: String, salt: Data, iterations: Int) -> Data? {
        let password = Array(pin.utf8CString.dropLast())
        let saltBytes = [UInt8](salt)
        var derived = [UInt8](repeating: 0, count: keyLength)
        let status = CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2),
            password,
            password.count,
            saltBytes,
            saltBytes.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
            UInt32(iterations),
            &derived,
            keyLength
        )
        guard status == Int32(kCCSuccess) else { return nil }
        return Data(derived)
    }

    static func makeRecord(pin: String, iterations: Int, now: Date) -> PinRecord? {
        let salt = randomSalt()
        guard let hash = derive(pin: pin, salt: salt, iterations: iterations) else { return nil }
        return PinRecord(
            version: 1,
            algorithm: algorithm,
            iterations: iterations,
            salt: salt,
            hash: hash,
            createdAt: now
        )
    }

    /// Comparison whose duration does not depend on where the inputs differ.
    static func constantTimeEquals(_ lhs: Data, _ rhs: Data) -> Bool {
        let left = [UInt8](lhs)
        let right = [UInt8](rhs)
        guard left.count == right.count else { return false }
        var difference: UInt8 = 0
        for index in 0..<left.count {
            difference |= left[index] ^ right[index]
        }
        return difference == 0
    }
}

// MARK: - Vault

struct PinAttemptState: Codable, Equatable, Sendable {
    var failedAttempts: Int
    /// Seconds of lockout still to serve, counted down with monotonic time.
    var lockoutRemaining: Double
    var lastMonotonic: Double?

    static let clear = PinAttemptState(failedAttempts: 0, lockoutRemaining: 0, lastMonotonic: nil)
}

enum PinVerification: Equatable, Sendable {
    case success
    case incorrect(attemptsBeforeLockout: Int)
    case lockedOut(seconds: Double)
    case notSet
    case storageFailure
}

enum PinSetResult: Equatable, Sendable {
    case success
    case invalidFormat(PinFormatError)
    case currentPinRequired
    case currentPinRejected(PinVerification)
    case storageFailure
}

struct PinStatus: Equatable, Sendable {
    var isPinSet: Bool
    var failedAttempts: Int
    var lockoutRemaining: Double
}

/// Accountability PIN storage, verification and rate limiting.
///
/// The PIN gates *requests* to reduce protection. It never lifts a shield and
/// never shortens a cooldown.
final class PinVault {
    static let recordKey = "accountability.pin.v1"
    static let attemptsKey = "accountability.attempts.v1"
    static let freeAttempts = 2

    private let store: SecureStore
    private let clock: SystemClock
    private let iterations: Int

    init(store: SecureStore, clock: SystemClock, iterations: Int = PinHasher.defaultIterations) {
        self.store = store
        self.clock = clock
        self.iterations = iterations
    }

    /// Lockout that follows the given number of consecutive failures.
    static func lockoutSeconds(afterFailures failures: Int) -> Double {
        switch failures {
        case ..<3: return 0
        case 3: return 60
        case 4: return 5 * 60
        case 5: return 15 * 60
        case 6: return 60 * 60
        default: return 4 * 60 * 60
        }
    }

    var isPinSet: Bool {
        loadRecord() != nil
    }

    func status() -> PinStatus {
        let attempts = refreshedAttempts(persist: true)
        return PinStatus(
            isPinSet: isPinSet,
            failedAttempts: attempts.failedAttempts,
            lockoutRemaining: attempts.lockoutRemaining
        )
    }

    func verify(_ pin: String) -> PinVerification {
        guard let record = loadRecord() else { return .notSet }

        var attempts = refreshedAttempts(persist: false)
        if attempts.lockoutRemaining > 0 {
            save(attempts)
            return .lockedOut(seconds: attempts.lockoutRemaining)
        }

        let derived = PinHasher.derive(pin: pin, salt: record.salt, iterations: record.iterations)
        if let derived, PinHasher.constantTimeEquals(derived, record.hash) {
            attempts.failedAttempts = 0
            attempts.lockoutRemaining = 0
            guard save(attempts) else { return .storageFailure }
            return .success
        }

        attempts.failedAttempts += 1
        attempts.lockoutRemaining = PinVault.lockoutSeconds(afterFailures: attempts.failedAttempts)
        guard save(attempts) else { return .storageFailure }
        if attempts.lockoutRemaining > 0 {
            return .lockedOut(seconds: attempts.lockoutRemaining)
        }
        return .incorrect(attemptsBeforeLockout: max(0, PinVault.freeAttempts + 1 - attempts.failedAttempts))
    }

    /// Sets a PIN, or replaces the existing one after verifying it.
    func setPin(_ newPin: String, currentPin: String?) -> PinSetResult {
        if let formatError = PinPolicy.validate(newPin) {
            return .invalidFormat(formatError)
        }
        if isPinSet {
            guard let currentPin else { return .currentPinRequired }
            let verification = verify(currentPin)
            guard verification == .success else { return .currentPinRejected(verification) }
        }
        guard let record = PinHasher.makeRecord(pin: newPin, iterations: iterations, now: clock.read().wall),
              let data = try? SVCoding.encoder().encode(record) else {
            return .storageFailure
        }
        do {
            try store.write(data, for: PinVault.recordKey)
        } catch {
            return .storageFailure
        }
        _ = save(.clear)
        return .success
    }

    /// Removes the PIN. Only called by the engine once the corresponding
    /// policy change has actually been applied.
    @discardableResult
    func removePin() -> Bool {
        do {
            try store.delete(PinVault.recordKey)
            try store.delete(PinVault.attemptsKey)
            return true
        } catch {
            return false
        }
    }

    // MARK: Private

    private func loadRecord() -> PinRecord? {
        guard let data = try? store.read(PinVault.recordKey) else { return nil }
        return try? SVCoding.decoder().decode(PinRecord.self, from: data)
    }

    /// Loads the attempt state and counts the lockout down by the monotonic
    /// time that has passed. After a restart only the time since boot counts.
    private func refreshedAttempts(persist: Bool) -> PinAttemptState {
        var attempts = PinAttemptState.clear
        if let data = try? store.read(PinVault.attemptsKey),
           let stored = try? SVCoding.decoder().decode(PinAttemptState.self, from: data) {
            attempts = stored
        }

        let monotonic = clock.read().monotonic
        if let last = attempts.lastMonotonic {
            let elapsed = monotonic >= last ? monotonic - last : max(0, monotonic)
            attempts.lockoutRemaining = max(0, attempts.lockoutRemaining - elapsed)
        }
        attempts.lastMonotonic = monotonic

        if persist {
            save(attempts)
        }
        return attempts
    }

    @discardableResult
    private func save(_ attempts: PinAttemptState) -> Bool {
        var stamped = attempts
        if stamped.lastMonotonic == nil {
            stamped.lastMonotonic = clock.read().monotonic
        }
        guard let data = try? SVCoding.encoder().encode(stamped) else { return false }
        do {
            try store.write(data, for: PinVault.attemptsKey)
            return true
        } catch {
            return false
        }
    }
}
