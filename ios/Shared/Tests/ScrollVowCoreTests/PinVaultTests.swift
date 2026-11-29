import XCTest
@testable import ScrollVowCore

final class PinVaultTests: XCTestCase {
    /// A small iteration count keeps the suite fast. Production uses
    /// `PinHasher.defaultIterations`.
    private let testIterations = 1_000

    private func makeVault(store: SecureStore = InMemorySecureStore(), clock: FakeClock = FakeClock()) -> PinVault {
        PinVault(store: store, clock: clock, iterations: testIterations)
    }

    private func hex(_ data: Data) -> String {
        data.map { byte in
            let text = String(byte, radix: 16)
            return text.count == 1 ? "0" + text : text
        }.joined()
    }

    // MARK: Format

    func testPinFormatRules() {
        XCTAssertNil(PinPolicy.validate("4821"))
        XCTAssertNil(PinPolicy.validate("13579"))
        XCTAssertNil(PinPolicy.validate("90210773"))

        XCTAssertEqual(PinPolicy.validate("123"), .wrongLength(minimum: 4, maximum: 8))
        XCTAssertEqual(PinPolicy.validate("123456789"), .wrongLength(minimum: 4, maximum: 8))
        XCTAssertEqual(PinPolicy.validate(""), .wrongLength(minimum: 4, maximum: 8))
        XCTAssertEqual(PinPolicy.validate("12a4"), .notDigits)
        XCTAssertEqual(PinPolicy.validate("12 4"), .notDigits)
        XCTAssertEqual(PinPolicy.validate("\u{0661}\u{0662}\u{0663}\u{0664}"), .notDigits)
        XCTAssertEqual(PinPolicy.validate("0000"), .tooSimple)
        XCTAssertEqual(PinPolicy.validate("777777"), .tooSimple)
        XCTAssertEqual(PinPolicy.validate("1234"), .tooSimple)
        XCTAssertEqual(PinPolicy.validate("456789"), .tooSimple)
        XCTAssertEqual(PinPolicy.validate("4321"), .tooSimple)
    }

    // MARK: Derivation

    func testPbkdf2MatchesPublishedVectors() {
        let salt = Data("salt".utf8)
        XCTAssertEqual(
            PinHasher.derive(pin: "password", salt: salt, iterations: 1).map(hex),
            "120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b"
        )
        XCTAssertEqual(
            PinHasher.derive(pin: "password", salt: salt, iterations: 2).map(hex),
            "ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43"
        )
        XCTAssertEqual(
            PinHasher.derive(pin: "482193", salt: Data(0..<16), iterations: 1_000).map(hex),
            "58d1a4ae150d308c1351f083e9c9e28e1259b62e52dea427c2ebf20a3b0cb75f"
        )
    }

    func testSaltsAreRandomAndRecordsDiffer() {
        let first = PinHasher.makeRecord(pin: "482193", iterations: testIterations, now: Fixtures.referenceDate)
        let second = PinHasher.makeRecord(pin: "482193", iterations: testIterations, now: Fixtures.referenceDate)
        XCTAssertNotNil(first)
        XCTAssertEqual(first?.salt.count, PinHasher.saltLength)
        XCTAssertEqual(first?.hash.count, PinHasher.keyLength)
        XCTAssertNotEqual(first?.salt, second?.salt)
        XCTAssertNotEqual(first?.hash, second?.hash)
    }

    func testConstantTimeComparison() {
        XCTAssertTrue(PinHasher.constantTimeEquals(Data([1, 2, 3]), Data([1, 2, 3])))
        XCTAssertFalse(PinHasher.constantTimeEquals(Data([1, 2, 3]), Data([1, 2, 4])))
        XCTAssertFalse(PinHasher.constantTimeEquals(Data([1, 2, 3]), Data([1, 2])))
        XCTAssertTrue(PinHasher.constantTimeEquals(Data(), Data()))
    }

    func testProductionIterationCountIsNotWeakened() {
        XCTAssertGreaterThanOrEqual(PinHasher.defaultIterations, 600_000)
    }

    // MARK: Storage

    func testThePinItselfIsNeverStored() throws {
        let store = InMemorySecureStore()
        let vault = makeVault(store: store)
        XCTAssertEqual(vault.setPin("482193", currentPin: nil), .success)

        let stored = try XCTUnwrap(try store.read(PinVault.recordKey))
        let text = String(decoding: stored, as: UTF8.self)
        XCTAssertFalse(text.contains("482193"))

        let record = try SVCoding.decoder().decode(PinRecord.self, from: stored)
        XCTAssertEqual(record.algorithm, "pbkdf2-hmac-sha256")
        XCTAssertEqual(record.iterations, testIterations)
        XCTAssertNotEqual(record.hash, Data("482193".utf8))
    }

    func testSetAndVerify() {
        let vault = makeVault()
        XCTAssertFalse(vault.isPinSet)
        XCTAssertEqual(vault.verify("482193"), .notSet)

        XCTAssertEqual(vault.setPin("482193", currentPin: nil), .success)
        XCTAssertTrue(vault.isPinSet)
        XCTAssertEqual(vault.verify("482193"), .success)
    }

    func testWeakPinsAreRejected() {
        let vault = makeVault()
        XCTAssertEqual(vault.setPin("1111", currentPin: nil), .invalidFormat(.tooSimple))
        XCTAssertFalse(vault.isPinSet)
    }

    func testChangingThePinRequiresTheCurrentOne() {
        let vault = makeVault()
        XCTAssertEqual(vault.setPin("482193", currentPin: nil), .success)

        XCTAssertEqual(vault.setPin("907351", currentPin: nil), .currentPinRequired)
        XCTAssertEqual(
            vault.setPin("907351", currentPin: "000001"),
            .currentPinRejected(.incorrect(attemptsBeforeLockout: 2))
        )
        XCTAssertEqual(vault.verify("482193"), .success)

        XCTAssertEqual(vault.setPin("907351", currentPin: "482193"), .success)
        XCTAssertEqual(vault.verify("907351"), .success)
    }

    func testRemovingThePin() {
        let vault = makeVault()
        XCTAssertEqual(vault.setPin("482193", currentPin: nil), .success)
        XCTAssertTrue(vault.removePin())
        XCTAssertFalse(vault.isPinSet)
        XCTAssertEqual(vault.verify("482193"), .notSet)
    }

    // MARK: Rate limiting

    func testLockoutSchedule() {
        XCTAssertEqual(PinVault.lockoutSeconds(afterFailures: 0), 0)
        XCTAssertEqual(PinVault.lockoutSeconds(afterFailures: 2), 0)
        XCTAssertEqual(PinVault.lockoutSeconds(afterFailures: 3), 60)
        XCTAssertEqual(PinVault.lockoutSeconds(afterFailures: 4), 300)
        XCTAssertEqual(PinVault.lockoutSeconds(afterFailures: 5), 900)
        XCTAssertEqual(PinVault.lockoutSeconds(afterFailures: 6), 3600)
        XCTAssertEqual(PinVault.lockoutSeconds(afterFailures: 7), 14_400)
        XCTAssertEqual(PinVault.lockoutSeconds(afterFailures: 50), 14_400)
    }

    func testRepeatedFailuresLockTheVault() {
        let clock = FakeClock()
        let vault = makeVault(clock: clock)
        XCTAssertEqual(vault.setPin("482193", currentPin: nil), .success)

        XCTAssertEqual(vault.verify("000001"), .incorrect(attemptsBeforeLockout: 2))
        XCTAssertEqual(vault.verify("000002"), .incorrect(attemptsBeforeLockout: 1))
        XCTAssertEqual(vault.verify("000003"), .lockedOut(seconds: 60))

        // Even the correct PIN is refused while locked out.
        clock.advance(30)
        XCTAssertEqual(vault.verify("482193"), .lockedOut(seconds: 30))

        clock.advance(31)
        XCTAssertEqual(vault.verify("482193"), .success)
        XCTAssertEqual(vault.status().failedAttempts, 0)
    }

    func testLockoutsEscalate() {
        let clock = FakeClock()
        let vault = makeVault(clock: clock)
        XCTAssertEqual(vault.setPin("482193", currentPin: nil), .success)

        for attempt in 0..<3 {
            _ = vault.verify("00000\(attempt)")
        }
        clock.advance(61)
        XCTAssertEqual(vault.verify("000009"), .lockedOut(seconds: 300))
        clock.advance(301)
        XCTAssertEqual(vault.verify("000008"), .lockedOut(seconds: 900))
    }

    func testChangingTheWallClockDoesNotShortenALockout() {
        let clock = FakeClock()
        let vault = makeVault(clock: clock)
        XCTAssertEqual(vault.setPin("482193", currentPin: nil), .success)
        for attempt in 0..<3 {
            _ = vault.verify("00000\(attempt)")
        }

        clock.tamper(by: 3600)
        XCTAssertEqual(vault.verify("482193"), .lockedOut(seconds: 60))
    }

    func testALockoutSurvivesARestart() {
        let clock = FakeClock(monotonic: 90_000)
        let store = InMemorySecureStore()
        let vault = makeVault(store: store, clock: clock)
        XCTAssertEqual(vault.setPin("482193", currentPin: nil), .success)
        for attempt in 0..<3 {
            _ = vault.verify("00000\(attempt)")
        }

        // Restart: the monotonic clock starts again from zero.
        clock.reboot(offSeconds: 0, uptime: 10)
        let restarted = makeVault(store: store, clock: clock)
        XCTAssertEqual(restarted.verify("482193"), .lockedOut(seconds: 50))

        clock.advance(51)
        XCTAssertEqual(restarted.verify("482193"), .success)
    }

    func testStatusReportsTheLockout() {
        let clock = FakeClock()
        let vault = makeVault(clock: clock)
        XCTAssertEqual(vault.status(), PinStatus(isPinSet: false, failedAttempts: 0, lockoutRemaining: 0))

        XCTAssertEqual(vault.setPin("482193", currentPin: nil), .success)
        for attempt in 0..<3 {
            _ = vault.verify("00000\(attempt)")
        }
        clock.advance(20)
        let status = vault.status()
        XCTAssertTrue(status.isPinSet)
        XCTAssertEqual(status.failedAttempts, 3)
        XCTAssertEqual(status.lockoutRemaining, 40, accuracy: 0.001)
    }
}
