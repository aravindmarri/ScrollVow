import Foundation

/// JSON coding shared by every persisted structure.
enum SVCoding {
    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }
}

/// Where enforcement state lives: a folder inside the App Group container, so
/// the app and its extensions all see the same files.
///
/// Files are written with `completeUntilFirstUserAuthentication` protection.
/// That keeps them encrypted at rest while still letting the monitor extension
/// read them when a schedule boundary passes with the screen locked.
struct StateDirectory: Sendable {
    let root: URL

    init(root: URL) {
        self.root = root
    }

    /// Info.plist key that carries the App Group identifier into every target.
    static let appGroupInfoKey = "SVAppGroupIdentifier"

    static var configuredAppGroupIdentifier: String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: appGroupInfoKey) as? String,
              !value.isEmpty,
              !value.contains("$(") else {
            return nil
        }
        return value
    }

    /// The shared directory, or `nil` when the App Group is not provisioned.
    static func appGroup() -> StateDirectory? {
        guard let identifier = configuredAppGroupIdentifier,
              let container = FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: identifier
              ) else {
            return nil
        }
        let root = container
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("ScrollVow", isDirectory: true)
        return StateDirectory(root: root)
    }

    var policyURL: URL { root.appendingPathComponent("policy.json") }
    var policyBackupURL: URL { root.appendingPathComponent("policy.backup.json") }
    var ledgerURL: URL { root.appendingPathComponent("ledger.json") }
    var runtimeURL: URL { root.appendingPathComponent("runtime.json") }
    var journalURL: URL { root.appendingPathComponent("events.jsonl") }
    var lockURL: URL { root.appendingPathComponent("state.lock") }
    var settingsURL: URL { root.appendingPathComponent("settings.json") }
    var partnerApprovalsURL: URL { root.appendingPathComponent("partner-approvals.json") }
    var shieldMessagesURL: URL { root.appendingPathComponent("shield-messages.json") }
    var diagnosticsURL: URL { root.appendingPathComponent("diagnostics.log") }
    var diagnosticsRotatedURL: URL { root.appendingPathComponent("diagnostics.1.log") }
    var evidenceURL: URL { root.appendingPathComponent("evidence.json") }
    var historyURL: URL { root.appendingPathComponent("history.json") }

    /// The token file of a blocked list. The main list (slot 0) keeps the
    /// names it had before lists existed, so nothing has to be moved.
    func selectionURL(slot: Int, stage: String? = nil) -> URL {
        var name = "selection"
        if slot != 0 {
            name += ".\(slot)"
        }
        if let stage {
            name += "." + stage
        }
        return root.appendingPathComponent(name + ".plist")
    }

    /// Creates the directory and keeps it out of iCloud and iTunes backups.
    func prepare() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutableRoot = root
        try? mutableRoot.setResourceValues(values)
    }

    static var writeOptions: Data.WritingOptions {
        [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
    }
}

/// Typed helpers for small JSON state files.
enum StateFiles {
    static func load<Value: Decodable>(_ type: Value.Type, from url: URL) -> Value? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? SVCoding.decoder().decode(type, from: data)
    }

    @discardableResult
    static func save<Value: Encodable>(_ value: Value, to url: URL) -> Bool {
        guard let data = try? SVCoding.encoder().encode(value) else { return false }
        do {
            try data.write(to: url, options: StateDirectory.writeOptions)
            return true
        } catch {
            return false
        }
    }
}

/// An advisory lock shared by the app and its extensions.
///
/// The app, the monitor extension and the shield-action extension can all run
/// at the same moment. Read-modify-write sequences on the shared state files
/// take this lock so that no update is lost. It must not be taken re-entrantly.
final class FileLock {
    private let url: URL

    init(url: URL) {
        self.url = url
    }

    func withLock<Value>(_ body: () throws -> Value) rethrows -> Value {
        let descriptor = open(url.path, O_CREAT | O_RDWR, 0o600)
        if descriptor >= 0 {
            flock(descriptor, LOCK_EX)
        }
        defer {
            if descriptor >= 0 {
                flock(descriptor, LOCK_UN)
                close(descriptor)
            }
        }
        return try body()
    }
}
