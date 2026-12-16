import Foundation

/// Keeps the VowKey ring in the Keychain, scans keys, and remembers the key
/// shown most recently for the one change it may be used for.
///
/// The presentation lives only in memory: quitting the app forgets it.
@MainActor
final class VowKeyService {
    enum Outcome {
        case done
        case cancelled
        case unavailable(String)
        case notRecognised
        case rejected(String)
    }

    private static let ringKey = "vowkey.ring"

    private let store: SecureStore
    private let clock: SystemClock
    private let scanner = VowKeyScanner()
    private(set) var presentation: VowKeyPresentation?

    init(store: SecureStore, clock: SystemClock = DeviceClock()) {
        self.store = store
        self.clock = clock
    }

    // MARK: The ring

    /// The saved ring, or a new empty one with a fresh salt when none is
    /// saved or it cannot be read.
    func ring() -> VowKeyRing {
        if let data = try? store.read(Self.ringKey),
           let ring = try? JSONDecoder().decode(VowKeyRing.self, from: data) {
            return ring
        }
        return VowKeyRing(salt: VowKeyRing.randomSalt())
    }

    private func save(_ ring: VowKeyRing) throws {
        try store.write(try JSONEncoder().encode(ring), for: Self.ringKey)
    }

    /// Whether any key is registered. A due reset is applied first.
    var hasKeys: Bool {
        applyDueReset()
        return !ring().isEmpty
    }

    /// Forgets every key once a waiting reset is due. Returns true when it did.
    @discardableResult
    func applyDueReset() -> Bool {
        var current = ring()
        guard current.applyResetIfDue(at: clock.read()) else { return false }
        try? save(current)
        presentation = nil
        return true
    }

    /// Called on a fresh install: Keychain items outlive an uninstall.
    func forgetAll() {
        try? store.delete(Self.ringKey)
        presentation = nil
    }

    // MARK: Scanning

    /// Scans a new key and registers it. Adding a key only adds friction,
    /// so it never waits.
    func register(kind: VowKeyKind, name: String) async -> Outcome {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= VowKeyRing.maximumNameLength else {
            return .rejected(VowKeyError.nameInvalid(maximum: VowKeyRing.maximumNameLength).message)
        }
        guard ring().keys.count < VowKeyRing.maximumKeys else {
            return .rejected(VowKeyError.ringFull(maximum: VowKeyRing.maximumKeys).message)
        }
        let scanned = await scanner.scan(kind)
        guard case .payload(let payload) = scanned else { return outcome(of: scanned) }
        var current = ring()
        do {
            _ = try current.register(payload: payload, name: trimmed, kind: kind, at: clock.read().wall)
            try save(current)
            return .done
        } catch let error as VowKeyError {
            return .rejected(error.message)
        } catch {
            return .rejected("The key could not be saved. Nothing was changed.")
        }
    }

    /// Scans a key and, if it is registered, remembers it for one change.
    func present(kind: VowKeyKind) async -> Outcome {
        applyDueReset()
        guard !ring().isEmpty else { return .rejected("There is no VowKey to show.") }
        let scanned = await scanner.scan(kind)
        guard case .payload(let payload) = scanned else { return outcome(of: scanned) }
        guard let key = ring().match(payload) else {
            presentation = nil
            return .notRecognised
        }
        presentation = VowKeyPresentation(keyId: key.id, at: clock.read().wall)
        return .done
    }

    /// Uses up the presented key for one change.
    func consumePresentation() -> Bool {
        VowKeyGate.consume(&presentation, at: clock.read().wall)
    }

    /// Removes a key. Removing one weakens friction, so it needs a key to
    /// have been shown, like any other weakening change.
    func remove(id: String) -> Outcome {
        guard consumePresentation() else {
            return .rejected("Show one of your VowKeys first.")
        }
        var current = ring()
        do {
            try current.remove(id: id)
            try save(current)
            return .done
        } catch let error as VowKeyError {
            return .rejected(error.message)
        } catch {
            return .rejected("The key could not be removed. Nothing was changed.")
        }
    }

    /// "I lost my VowKeys": every key is forgotten after the reset delay.
    func requestReset() -> Outcome {
        var current = ring()
        guard !current.isEmpty else { return .rejected("There is no VowKey to forget.") }
        current.requestReset(at: clock.read())
        do {
            try save(current)
            return .done
        } catch {
            return .rejected("The request could not be saved. Nothing was changed.")
        }
    }

    /// Withdraws a waiting reset. Keeps friction, so it is always allowed.
    func cancelReset() -> Outcome {
        var current = ring()
        current.cancelReset()
        do {
            try save(current)
            return .done
        } catch {
            return .rejected("The request could not be withdrawn.")
        }
    }

    private func outcome(of result: VowKeyScanner.Result) -> Outcome {
        switch result {
        case .payload: return .done
        case .cancelled: return .cancelled
        case .unavailable(let message): return .unavailable(message)
        case .failed(let message): return .rejected(message)
        }
    }
}
