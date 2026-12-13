import XCTest
@testable import ScrollVowCore

final class BackupSealTests: XCTestCase {
    // The lowest accepted count keeps the tests fast; the app uses the default.
    private let iterations = BackupSeal.iterationRange.lowerBound
    private let contents = Data(#"{"version":1,"schedules":[]}"#.utf8)

    private func sealed(_ passphrase: String = "correct horse") throws -> Data {
        try XCTUnwrap(BackupSeal.seal(contents, passphrase: passphrase, iterations: iterations))
    }

    func testARoundTripGivesBackTheContents() throws {
        let file = try sealed()
        XCTAssertEqual(try BackupSeal.open(file, passphrase: "correct horse").get(), contents)
    }

    func testTheFileDoesNotContainTheContentsInTheClear() throws {
        let file = try sealed()
        let text = String(decoding: file, as: UTF8.self)
        XCTAssertFalse(text.contains("schedules"))
        XCTAssertTrue(text.contains(#""format":"scrollvow-backup""#))
    }

    func testTwoSealsOfTheSameContentsDiffer() throws {
        XCTAssertNotEqual(try sealed(), try sealed())
    }

    func testAWrongPassphraseDoesNotOpen() throws {
        let file = try sealed()
        XCTAssertEqual(BackupSeal.open(file, passphrase: "correct horsf"), .failure(.cannotOpen))
    }

    func testAChangedFileDoesNotOpen() throws {
        var envelope = try JSONDecoder().decode(BackupSeal.Envelope.self, from: try sealed())
        var bytes = [UInt8](try XCTUnwrap(Data(base64Encoded: envelope.sealed)))
        bytes[bytes.count / 2] ^= 0x01
        envelope.sealed = Data(bytes).base64EncodedString()
        let file = try JSONEncoder().encode(envelope)
        XCTAssertEqual(BackupSeal.open(file, passphrase: "correct horse"), .failure(.cannotOpen))
    }

    func testOtherFilesAreNotBackups() throws {
        XCTAssertEqual(BackupSeal.open(Data("hello".utf8), passphrase: "correct horse"), .failure(.notABackup))
        XCTAssertEqual(BackupSeal.open(contents, passphrase: "correct horse"), .failure(.notABackup))

        var envelope = try JSONDecoder().decode(BackupSeal.Envelope.self, from: try sealed())
        envelope.version = 2
        XCTAssertEqual(
            BackupSeal.open(try JSONEncoder().encode(envelope), passphrase: "correct horse"),
            .failure(.notABackup)
        )
    }

    func testAFileCannotAskForAnUnboundedKeyDerivation() throws {
        var envelope = try JSONDecoder().decode(BackupSeal.Envelope.self, from: try sealed())
        envelope.iterations = 50_000_000
        XCTAssertEqual(
            BackupSeal.open(try JSONEncoder().encode(envelope), passphrase: "correct horse"),
            .failure(.notABackup)
        )
    }

    func testOversizedFilesAreRefusedUnread() {
        let large = Data(repeating: 0x20, count: BackupSeal.maximumFileBytes + 1)
        XCTAssertEqual(BackupSeal.open(large, passphrase: "correct horse"), .failure(.notABackup))
    }

    func testShortPassphrasesAreRefused() {
        XCTAssertFalse(BackupSeal.isAcceptable(passphrase: "1234567"))
        XCTAssertTrue(BackupSeal.isAcceptable(passphrase: "12345678"))
        XCTAssertNil(BackupSeal.seal(contents, passphrase: "short", iterations: iterations))
    }
}
