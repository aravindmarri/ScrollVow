import CryptoKit
import Foundation

/// Seals a backup with a passphrase, and opens it again.
///
/// A backup is a file the user keeps wherever they like (Files, iCloud
/// Drive, a USB stick, an email to themselves). ScrollVow never sends it
/// anywhere: the share sheet is the user's choice. So the file is sealed:
/// AES-256-GCM, with the key stretched from the passphrase by
/// PBKDF2-HMAC-SHA256 and a random salt. A wrong passphrase and a changed
/// file look the same: the seal does not open.
///
/// The envelope is plain JSON so that a future version can read it:
///
///     {"format":"scrollvow-backup","version":1,"kdf":"pbkdf2-hmac-sha256",
///      "iterations":600000,"salt":"…","sealed":"…"}
///
/// `sealed` is the GCM combined form (nonce, ciphertext, tag), base64.
enum BackupSeal {
    static let format = "scrollvow-backup"
    static let version = 1
    static let minimumPassphraseLength = 8
    /// Larger files are refused before anything is derived or decoded.
    static let maximumFileBytes = 2 * 1024 * 1024
    /// Bounds on what a file may ask for, so that a crafted file cannot make
    /// the phone derive a key for minutes.
    static let iterationRange = 100_000...2_000_000

    /// Binds the ciphertext to this format and version.
    private static let associatedData = Data("scrollvow-backup-v1".utf8)

    enum OpenError: Error, Equatable {
        /// Not a ScrollVow backup, or from a version this one cannot read.
        case notABackup
        /// The passphrase is wrong, or the file was changed.
        case cannotOpen
    }

    struct Envelope: Codable, Equatable {
        var format: String
        var version: Int
        var kdf: String
        var iterations: Int
        var salt: String
        var sealed: String
    }

    static func isAcceptable(passphrase: String) -> Bool {
        passphrase.count >= minimumPassphraseLength
    }

    /// Seals `contents`. `nil` if the passphrase is too short or the key
    /// cannot be derived.
    static func seal(
        _ contents: Data,
        passphrase: String,
        iterations: Int = PinHasher.defaultIterations,
        salt: Data = PinHasher.randomSalt()
    ) -> Data? {
        guard isAcceptable(passphrase: passphrase), iterationRange.contains(iterations) else { return nil }
        guard let key = deriveKey(passphrase: passphrase, salt: salt, iterations: iterations) else { return nil }
        guard let box = try? AES.GCM.seal(contents, using: key, authenticating: associatedData),
              let combined = box.combined
        else { return nil }
        let envelope = Envelope(
            format: format,
            version: version,
            kdf: PinHasher.algorithm,
            iterations: iterations,
            salt: salt.base64EncodedString(),
            sealed: combined.base64EncodedString()
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(envelope)
    }

    /// Opens a sealed file.
    static func open(_ file: Data, passphrase: String) -> Result<Data, OpenError> {
        guard file.count <= maximumFileBytes,
              let envelope = try? JSONDecoder().decode(Envelope.self, from: file),
              envelope.format == format,
              envelope.version == version,
              envelope.kdf == PinHasher.algorithm,
              iterationRange.contains(envelope.iterations),
              let salt = Data(base64Encoded: envelope.salt),
              salt.count >= 16,
              let combined = Data(base64Encoded: envelope.sealed)
        else { return .failure(.notABackup) }
        guard let key = deriveKey(passphrase: passphrase, salt: salt, iterations: envelope.iterations),
              let box = try? AES.GCM.SealedBox(combined: combined),
              let contents = try? AES.GCM.open(box, using: key, authenticating: associatedData)
        else { return .failure(.cannotOpen) }
        return .success(contents)
    }

    private static func deriveKey(passphrase: String, salt: Data, iterations: Int) -> SymmetricKey? {
        guard let bytes = PinHasher.derive(pin: passphrase, salt: salt, iterations: iterations) else { return nil }
        return SymmetricKey(data: bytes)
    }
}
