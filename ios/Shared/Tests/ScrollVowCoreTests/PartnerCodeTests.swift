import XCTest
@testable import ScrollVowCore

final class PartnerCodeTests: XCTestCase {
    /// The RFC 6238 test secret (SHA-1).
    private let rfcSecret = Data("12345678901234567890".utf8)

    func testCodesMatchTheRFC6238Vectors() {
        // RFC 6238 appendix B gives 8 digits; authenticator apps show the last 6.
        let vectors: [(TimeInterval, String)] = [
            (59, "287082"),
            (1_111_111_109, "081804"),
            (1_111_111_111, "050471"),
            (1_234_567_890, "005924"),
            (2_000_000_000, "279037"),
        ]
        for (time, expected) in vectors {
            let counter = PartnerCode.counter(at: Date(timeIntervalSince1970: time))
            XCTAssertEqual(PartnerCode.code(secret: rfcSecret, counter: counter), expected, "at \(time)")
        }
    }

    func testBase32MatchesRFC4648() {
        XCTAssertEqual(PartnerCode.base32(rfcSecret), "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ")
        XCTAssertEqual(PartnerCode.base32(Data("f".utf8)), "MY")
        XCTAssertEqual(PartnerCode.base32(Data("foobar".utf8)), "MZXW6YTBOI")
        XCTAssertEqual(PartnerCode.grouped(Data("foobar".utf8)), "MZXW 6YTB OI")
    }

    func testTheProvisioningLinkCarriesTheSecret() {
        let uri = PartnerCode.provisioningURI(secret: rfcSecret)
        XCTAssertTrue(uri.hasPrefix("otpauth://totp/"))
        XCTAssertTrue(uri.contains("secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"))
        XCTAssertTrue(uri.contains("digits=6"))
        XCTAssertTrue(uri.contains("period=30"))
    }

    func testCodesAreAcceptedOneStepEitherSideAndNoFurther() {
        let now = Date(timeIntervalSince1970: 1_234_567_890)
        let step = PartnerCode.counter(at: now)
        for offset in [-1, 0, 1] as [Int64] {
            let code = PartnerCode.code(secret: rfcSecret, counter: step + offset)
            XCTAssertEqual(PartnerCode.matchingCounter(code, secret: rfcSecret, at: now, after: nil), step + offset)
        }
        for offset in [-2, 2] as [Int64] {
            let code = PartnerCode.code(secret: rfcSecret, counter: step + offset)
            XCTAssertNil(PartnerCode.matchingCounter(code, secret: rfcSecret, at: now, after: nil))
        }
    }

    func testACodeIsNotAcceptedTwice() {
        let now = Date(timeIntervalSince1970: 1_234_567_890)
        let step = PartnerCode.counter(at: now)
        let code = PartnerCode.code(secret: rfcSecret, counter: step)
        XCTAssertNil(PartnerCode.matchingCounter(code, secret: rfcSecret, at: now, after: step))
        // Nor an older one after a newer was used.
        let older = PartnerCode.code(secret: rfcSecret, counter: step - 1)
        XCTAssertNil(PartnerCode.matchingCounter(older, secret: rfcSecret, at: now, after: step))
    }

    func testMalformedCodesAreRefused() {
        let now = Date(timeIntervalSince1970: 59)
        XCTAssertNil(PartnerCode.matchingCounter("28708", secret: rfcSecret, at: now, after: nil))
        XCTAssertNil(PartnerCode.matchingCounter("28708a", secret: rfcSecret, at: now, after: nil))
        XCTAssertNotNil(PartnerCode.matchingCounter("287 082", secret: rfcSecret, at: now, after: nil))
    }

    // MARK: In the vault

    private func vault(_ clock: FakeClock, _ store: SecureStore = InMemorySecureStore()) -> PinVault {
        PinVault(store: store, clock: clock, iterations: 1_000)
    }

    func testThePartnerSwitchesToCodesAndEachCodeWorksOnce() {
        let clock = FakeClock(wall: Date(timeIntervalSince1970: 1_234_567_890))
        let vault = vault(clock)
        let secret = Data(repeating: 9, count: PartnerCode.secretLength)
        let first = PartnerCode.code(secret: secret, counter: PartnerCode.counter(at: clock.wall))

        XCTAssertEqual(vault.setPartnerSecret(secret, confirmationCode: first, current: nil), .success)
        XCTAssertEqual(vault.status().method, .code)
        // The code used to confirm cannot approve a change.
        XCTAssertNotEqual(vault.verify(first), .success)

        clock.wall = clock.wall.addingTimeInterval(60)
        let later = PartnerCode.code(secret: secret, counter: PartnerCode.counter(at: clock.wall))
        XCTAssertEqual(vault.verify(later), .success)
        XCTAssertNotEqual(vault.verify(later), .success)
    }

    func testAWrongConfirmationChangesNothing() {
        let clock = FakeClock(wall: Date(timeIntervalSince1970: 1_234_567_890))
        let vault = vault(clock)
        let secret = Data(repeating: 9, count: PartnerCode.secretLength)
        XCTAssertNotEqual(vault.setPartnerSecret(secret, confirmationCode: "000000", current: nil), .success)
        XCTAssertFalse(vault.isPinSet)
    }

    func testReplacingAPinWithCodesNeedsThePin() {
        let clock = FakeClock(wall: Date(timeIntervalSince1970: 1_234_567_890))
        let vault = vault(clock)
        XCTAssertEqual(vault.setPin("4821", currentPin: nil), .success)
        let secret = Data(repeating: 9, count: PartnerCode.secretLength)
        let code = PartnerCode.code(secret: secret, counter: PartnerCode.counter(at: clock.wall))
        XCTAssertEqual(vault.setPartnerSecret(secret, confirmationCode: code, current: nil), .currentPinRequired)
        XCTAssertEqual(vault.setPartnerSecret(secret, confirmationCode: code, current: "4821"), .success)
        XCTAssertEqual(vault.status().method, .code)
        // The old PIN no longer approves anything.
        XCTAssertNotEqual(vault.verify("4821"), .success)
    }

    func testWrongCodesAreRateLimitedLikePins() {
        let clock = FakeClock(wall: Date(timeIntervalSince1970: 1_234_567_890))
        let vault = vault(clock)
        let secret = Data(repeating: 9, count: PartnerCode.secretLength)
        let code = PartnerCode.code(secret: secret, counter: PartnerCode.counter(at: clock.wall))
        XCTAssertEqual(vault.setPartnerSecret(secret, confirmationCode: code, current: nil), .success)
        _ = vault.verify("111111")
        _ = vault.verify("222222")
        if case .lockedOut = vault.verify("333333") {} else { XCTFail("expected a lockout") }
    }

    func testAPinRecordSavedBeforeVowPartnerStillDecodes() throws {
        let old = #"{"version":1,"algorithm":"pbkdf2-hmac-sha256","iterations":1000,"salt":"AAAA","hash":"AAAA","createdAt":0}"#
        let record = try SVCoding.decoder().decode(PinRecord.self, from: Data(old.utf8))
        XCTAssertFalse(record.usesPartnerCodes)
    }
}

final class PartnerApprovalLogTests: XCTestCase {
    func testTheLogKeepsTheNewestHundred() {
        var log = PartnerApprovalLog()
        for index in 0..<(PartnerApprovalLog.limit + 7) {
            log.append(PartnerApproval(at: Date(timeIntervalSince1970: Double(index)), result: .approved, method: .code, kind: nil))
        }
        XCTAssertEqual(log.entries.count, PartnerApprovalLog.limit)
        XCTAssertEqual(log.entries.first?.at, Date(timeIntervalSince1970: 7))
        XCTAssertEqual(log.newestFirst.first?.at, Date(timeIntervalSince1970: Double(PartnerApprovalLog.limit + 6)))
    }

    func testVerificationsMapToResults() {
        XCTAssertEqual(PartnerApprovalLog.result(of: .success), .approved)
        XCTAssertEqual(PartnerApprovalLog.result(of: .incorrect(attemptsBeforeLockout: 1)), .refused)
        XCTAssertEqual(PartnerApprovalLog.result(of: .lockedOut(seconds: 60)), .lockedOut)
        XCTAssertNil(PartnerApprovalLog.result(of: .notSet))
    }

    func testTheLogRoundTrips() throws {
        var log = PartnerApprovalLog()
        log.append(PartnerApproval(at: Fixtures.referenceDate, result: .refused, method: .pin, kind: .deleteSchedule))
        let decoded = try SVCoding.decoder().decode(PartnerApprovalLog.self, from: SVCoding.encoder().encode(log))
        XCTAssertEqual(decoded, log)
    }
}
