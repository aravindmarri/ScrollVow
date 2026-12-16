import CryptoKit
import Foundation

/// How a VowKey is presented to the phone.
enum VowKeyKind: String, Codable, Sendable, CaseIterable {
    /// A commodity NFC tag, read as NDEF.
    case nfc
    /// A printed QR code.
    case qr
}

/// A physical object the user registered as friction: an NFC tag or a QR
/// code, kept somewhere inconvenient.
///
/// Only a salted digest of what the object holds is kept. A tag or a code can
/// be copied, so a VowKey is friction, not authentication: it never replaces
/// the delay a weakening change waits for.
struct VowKey: Codable, Equatable, Identifiable, Sendable {
    var id: String
    /// The user's name for it, such as "Tag on the fridge".
    var name: String
    var kind: VowKeyKind
    /// SHA-256 of the ring's salt followed by the payload.
    var digest: Data
    var addedAt: Date
}

enum VowKeyError: Error, Equatable, Sendable {
    case payloadTooShort(minimum: Int)
    case payloadTooLong(maximum: Int)
    case nameInvalid(maximum: Int)
    case alreadyRegistered
    case ringFull(maximum: Int)
    case unknownKey

    var message: String {
        switch self {
        case .payloadTooShort(let minimum):
            return "That tag or code holds too little to tell it apart (fewer than \(minimum) bytes)."
        case .payloadTooLong(let maximum):
            return "That tag or code holds more than \(maximum) bytes."
        case .nameInvalid(let maximum):
            return "Give the key a name of 1 to \(maximum) characters."
        case .alreadyRegistered:
            return "That tag or code is already a VowKey."
        case .ringFull(let maximum):
            return "There can be at most \(maximum) VowKeys."
        case .unknownKey:
            return "That VowKey no longer exists."
        }
    }
}

/// The registered VowKeys and the salt their digests use.
///
/// Pure value logic: storage and the scanners live in the app target.
struct VowKeyRing: Codable, Equatable, Sendable {
    static let maximumKeys = 3
    static let minimumPayloadBytes = 8
    static let maximumPayloadBytes = 1024
    static let maximumNameLength = 40
    static let saltLength = 16

    /// How long a presented key counts for a change, in seconds.
    static let presentationWindow: TimeInterval = 120

    /// How long "I lost my VowKeys" waits before every key is forgotten.
    static let resetDelay: TimeInterval = 72 * 3600

    var version: Int
    var salt: Data
    private(set) var keys: [VowKey]
    /// A waiting request to forget every key, for when they are lost.
    private(set) var resetRequest: VowKeyResetRequest?

    init(salt: Data, keys: [VowKey] = []) {
        self.version = 1
        self.salt = salt
        self.keys = keys
        self.resetRequest = nil
    }

    // MARK: Lost keys

    /// Asks to forget every key once [resetDelay] has passed. Asking again
    /// does not restart the wait.
    mutating func requestReset(at reading: ClockReading) {
        guard !keys.isEmpty, resetRequest == nil else { return }
        resetRequest = VowKeyResetRequest(wall: reading.wall, monotonic: reading.monotonic)
    }

    /// Withdraws the request. Nothing changes.
    mutating func cancelReset() {
        resetRequest = nil
    }

    /// When the reset may happen, by the wall clock. `nil` without a request.
    var resetDueAt: Date? { resetRequest.map { $0.wall.addingTimeInterval(Self.resetDelay) } }

    /// Forgets every key when the request is due. Returns true when it did.
    mutating func applyResetIfDue(at reading: ClockReading) -> Bool {
        guard let request = resetRequest, request.isDue(at: reading, delay: Self.resetDelay) else {
            return false
        }
        keys.removeAll()
        resetRequest = nil
        return true
    }

    static func randomSalt() -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<saltLength).map { _ in UInt8.random(in: UInt8.min...UInt8.max, using: &generator) })
    }

    var isEmpty: Bool { keys.isEmpty }

    func digest(of payload: Data) -> Data {
        var hasher = SHA256()
        hasher.update(data: salt)
        hasher.update(data: payload)
        return Data(hasher.finalize())
    }

    static func check(payload: Data) -> VowKeyError? {
        if payload.count < minimumPayloadBytes { return .payloadTooShort(minimum: minimumPayloadBytes) }
        if payload.count > maximumPayloadBytes { return .payloadTooLong(maximum: maximumPayloadBytes) }
        return nil
    }

    /// Registers [payload] under [name]. Returns the new key.
    mutating func register(
        payload: Data,
        name: String,
        kind: VowKeyKind,
        at now: Date,
        id: String = UUID().uuidString
    ) throws -> VowKey {
        if let problem = Self.check(payload: payload) { throw problem }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= Self.maximumNameLength else {
            throw VowKeyError.nameInvalid(maximum: Self.maximumNameLength)
        }
        let digest = digest(of: payload)
        guard !keys.contains(where: { Self.constantTimeEqual($0.digest, digest) }) else {
            throw VowKeyError.alreadyRegistered
        }
        guard keys.count < Self.maximumKeys else { throw VowKeyError.ringFull(maximum: Self.maximumKeys) }
        let key = VowKey(id: id, name: trimmed, kind: kind, digest: digest, addedAt: now)
        keys.append(key)
        // Registering a key shows the user still has one: a waiting
        // reset is no longer needed.
        resetRequest = nil
        return key
    }

    /// Removes a key. Whether removing one may happen now is for the strict
    /// mode rules to decide, not the ring.
    mutating func remove(id: String) throws {
        guard let index = keys.firstIndex(where: { $0.id == id }) else { throw VowKeyError.unknownKey }
        keys.remove(at: index)
    }

    /// The key [payload] belongs to, if any.
    func match(_ payload: Data) -> VowKey? {
        guard Self.check(payload: payload) == nil else { return nil }
        let digest = digest(of: payload)
        return keys.first { Self.constantTimeEqual($0.digest, digest) }
    }

    static func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var difference: UInt8 = 0
        for (left, right) in zip(lhs, rhs) { difference |= left ^ right }
        return difference == 0
    }
}

/// A key shown to the phone, which counts for one change within the window.
struct VowKeyPresentation: Equatable, Sendable {
    var keyId: String
    var at: Date

    /// True from the moment of presentation until the window ends. A clock
    /// set back before the presentation does not make it last longer.
    func isFresh(at now: Date, window: TimeInterval = VowKeyRing.presentationWindow) -> Bool {
        let elapsed = now.timeIntervalSince(at)
        return elapsed >= 0 && elapsed <= window
    }
}

/// A request to forget every VowKey, waiting for its delay.
///
/// The delay must pass on the wall clock and, while the phone has not
/// restarted, on the monotonic clock too, so moving the clock forward does
/// not shorten it. After a restart only the wall clock is left to judge by.
struct VowKeyResetRequest: Codable, Equatable, Sendable {
    var wall: Date
    var monotonic: Double

    func isDue(at reading: ClockReading, delay: TimeInterval) -> Bool {
        guard reading.wall.timeIntervalSince(wall) >= delay else { return false }
        let restarted = reading.monotonic < monotonic
        return restarted || reading.monotonic - monotonic >= delay
    }
}

/// When a VowKey must be shown, and using up a key once it has been.
enum VowKeyGate {
    /// A key is needed for a change that weakens active protection, once
    /// at least one key is registered. Removing a key counts as weakening.
    static func isRequired(ringIsEmpty: Bool, isActivated: Bool, isReduction: Bool) -> Bool {
        !ringIsEmpty && isActivated && isReduction
    }

    /// Uses up [presentation] for one change: it is cleared either way, and
    /// the answer is whether it was there and still fresh.
    static func consume(_ presentation: inout VowKeyPresentation?, at now: Date) -> Bool {
        guard let current = presentation else { return false }
        presentation = nil
        return current.isFresh(at: now)
    }
}
