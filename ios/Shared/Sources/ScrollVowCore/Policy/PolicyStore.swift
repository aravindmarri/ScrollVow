import CryptoKit
import Foundation

enum PolicyLoadResult: Equatable {
    case loaded(PolicyDocument, recoveredFromBackup: Bool)
    /// No policy has ever been saved.
    case missing
    /// Neither the primary file nor the backup could be read.
    case corrupt(reason: String)
}

/// Versioned, checksummed, atomic persistence for the enforcement policy.
///
/// Writes go to a temporary file that is then renamed over the target, so a
/// reader in another process sees either the old document or the new one,
/// never a torn write. Before a document is replaced, the previous good copy
/// is kept as a backup; if the primary file ever fails its checksum, the
/// backup is used instead and the caller is told.
///
/// Only the main app saves. Extensions only ever load.
final class PolicyStore {
    private struct Envelope: Codable {
        var formatVersion: Int
        var checksum: String
        var payload: Data
    }

    private enum ReadResult {
        case success(PolicyDocument)
        case missing
        case failure(String)
    }

    static let envelopeFormatVersion = 1

    let directory: StateDirectory

    init(directory: StateDirectory) {
        self.directory = directory
    }

    func load() -> PolicyLoadResult {
        switch read(directory.policyURL) {
        case .success(let policy):
            return .loaded(policy, recoveredFromBackup: false)
        case .missing:
            if case .success(let backup) = read(directory.policyBackupURL) {
                return .loaded(backup, recoveredFromBackup: true)
            }
            return .missing
        case .failure(let reason):
            if case .success(let backup) = read(directory.policyBackupURL) {
                return .loaded(backup, recoveredFromBackup: true)
            }
            return .corrupt(reason: reason)
        }
    }

    func save(_ policy: PolicyDocument) throws {
        try directory.prepare()

        let payload = try SVCoding.encoder().encode(policy)
        let envelope = Envelope(
            formatVersion: PolicyStore.envelopeFormatVersion,
            checksum: PolicyStore.checksum(of: payload),
            payload: payload
        )
        let data = try SVCoding.encoder().encode(envelope)

        // Keep the last document that verified before replacing it.
        if case .success = read(directory.policyURL) {
            let fileManager = FileManager.default
            try? fileManager.removeItem(at: directory.policyBackupURL)
            try? fileManager.copyItem(at: directory.policyURL, to: directory.policyBackupURL)
        }

        try data.write(to: directory.policyURL, options: StateDirectory.writeOptions)
    }

    static func checksum(of data: Data) -> String {
        SHA256.hash(data: data).map { byte in
            let text = String(byte, radix: 16)
            return text.count == 1 ? "0" + text : text
        }.joined()
    }

    private func read(_ url: URL) -> ReadResult {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return .missing
        }
        guard let data = try? Data(contentsOf: url) else {
            return .failure("unreadable")
        }
        guard let envelope = try? SVCoding.decoder().decode(Envelope.self, from: data) else {
            return .failure("malformed_envelope")
        }
        guard envelope.formatVersion == PolicyStore.envelopeFormatVersion else {
            return .failure("unsupported_envelope_version")
        }
        guard PolicyStore.checksum(of: envelope.payload) == envelope.checksum else {
            return .failure("checksum_mismatch")
        }
        guard let policy = try? SVCoding.decoder().decode(PolicyDocument.self, from: envelope.payload) else {
            return .failure("malformed_policy")
        }
        guard policy.schemaVersion <= PolicyDocument.currentSchemaVersion else {
            // Written by a newer version of the app. Refuse to guess.
            return .failure("unsupported_schema_version")
        }
        return .success(PolicyMigrator.migrate(policy))
    }
}

/// Upgrades older policy documents in place. Schema version 1 is the first
/// released format, so there is nothing to convert yet; new versions add a
/// step here and a test in `PolicyStoreTests`.
enum PolicyMigrator {
    static func migrate(_ policy: PolicyDocument) -> PolicyDocument {
        var migrated = policy
        if migrated.schemaVersion < PolicyDocument.currentSchemaVersion {
            migrated.schemaVersion = PolicyDocument.currentSchemaVersion
        }
        return migrated
    }
}
