import XCTest
@testable import ScrollVowCore

final class VowKeyTests: XCTestCase {
    private let now = Fixtures.referenceDate
    private let salt = Data(repeating: 7, count: VowKeyRing.saltLength)
    private let tag = Data("scrollvow-tag-0001".utf8)
    private let code = Data("https://example.invalid/printed-code".utf8)

    func testARegisteredPayloadMatchesItsKeyAndNothingElse() throws {
        var ring = VowKeyRing(salt: salt)
        let key = try ring.register(payload: tag, name: " Fridge tag ", kind: .nfc, at: now, id: "k1")

        XCTAssertEqual(key.name, "Fridge tag")
        XCTAssertEqual(ring.match(tag)?.id, "k1")
        XCTAssertNil(ring.match(code))
        XCTAssertNil(ring.match(Data("short".utf8)))
    }

    func testOnlyADigestIsKept() throws {
        var ring = VowKeyRing(salt: salt)
        let key = try ring.register(payload: tag, name: "Tag", kind: .nfc, at: now)
        XCTAssertEqual(key.digest.count, 32)
        XCTAssertNotEqual(key.digest, tag)
        let encoded = try JSONEncoder().encode(ring)
        XCTAssertNil(String(data: encoded, encoding: .utf8)?.range(of: "scrollvow-tag-0001"))
    }

    func testTheSamePayloadUnderAnotherSaltDoesNotMatch() throws {
        var ring = VowKeyRing(salt: salt)
        _ = try ring.register(payload: tag, name: "Tag", kind: .nfc, at: now)
        var other = VowKeyRing(salt: Data(repeating: 8, count: VowKeyRing.saltLength))
        _ = try other.register(payload: code, name: "Code", kind: .qr, at: now)
        XCTAssertNotEqual(ring.digest(of: tag), other.digest(of: tag))
    }

    func testPayloadsAndNamesAreBounded() {
        var ring = VowKeyRing(salt: salt)
        XCTAssertThrowsError(try ring.register(payload: Data(count: 7), name: "Tag", kind: .nfc, at: now)) {
            XCTAssertEqual($0 as? VowKeyError, .payloadTooShort(minimum: 8))
        }
        XCTAssertThrowsError(try ring.register(payload: Data(count: 1025), name: "Tag", kind: .qr, at: now)) {
            XCTAssertEqual($0 as? VowKeyError, .payloadTooLong(maximum: 1024))
        }
        XCTAssertThrowsError(try ring.register(payload: tag, name: "   ", kind: .nfc, at: now)) {
            XCTAssertEqual($0 as? VowKeyError, .nameInvalid(maximum: 40))
        }
        XCTAssertTrue(ring.isEmpty)
    }

    func testAPayloadIsRegisteredOnceAndTheRingHoldsThree() throws {
        var ring = VowKeyRing(salt: salt)
        _ = try ring.register(payload: tag, name: "One", kind: .nfc, at: now)
        XCTAssertThrowsError(try ring.register(payload: tag, name: "Again", kind: .nfc, at: now)) {
            XCTAssertEqual($0 as? VowKeyError, .alreadyRegistered)
        }
        _ = try ring.register(payload: code, name: "Two", kind: .qr, at: now)
        _ = try ring.register(payload: Data("third-payload".utf8), name: "Three", kind: .qr, at: now)
        XCTAssertThrowsError(
            try ring.register(payload: Data("fourth-payload".utf8), name: "Four", kind: .qr, at: now)
        ) {
            XCTAssertEqual($0 as? VowKeyError, .ringFull(maximum: 3))
        }
    }

    func testRemovingAKeyStopsItMatching() throws {
        var ring = VowKeyRing(salt: salt)
        _ = try ring.register(payload: tag, name: "Tag", kind: .nfc, at: now, id: "k1")
        try ring.remove(id: "k1")
        XCTAssertNil(ring.match(tag))
        XCTAssertThrowsError(try ring.remove(id: "k1")) { XCTAssertEqual($0 as? VowKeyError, .unknownKey) }
    }

    func testThePersistedRingRoundTrips() throws {
        var ring = VowKeyRing(salt: salt)
        _ = try ring.register(payload: tag, name: "Tag", kind: .nfc, at: now, id: "k1")
        let decoded = try JSONDecoder().decode(VowKeyRing.self, from: JSONEncoder().encode(ring))
        XCTAssertEqual(decoded, ring)
        XCTAssertEqual(decoded.match(tag)?.id, "k1")
    }

    func testAPresentationCountsOnlyWithinItsWindow() {
        let presentation = VowKeyPresentation(keyId: "k1", at: now)
        XCTAssertTrue(presentation.isFresh(at: now))
        XCTAssertTrue(presentation.isFresh(at: now.addingTimeInterval(VowKeyRing.presentationWindow)))
        XCTAssertFalse(presentation.isFresh(at: now.addingTimeInterval(VowKeyRing.presentationWindow + 1)))
        // A clock set back before the presentation does not stretch it.
        XCTAssertFalse(presentation.isFresh(at: now.addingTimeInterval(-1)))
    }

    func testRandomSaltsDiffer() {
        XCTAssertNotEqual(VowKeyRing.randomSalt(), VowKeyRing.randomSalt())
        XCTAssertEqual(VowKeyRing.randomSalt().count, VowKeyRing.saltLength)
    }

    // MARK: Lost keys

    private func reading(_ wallOffset: TimeInterval, _ monotonic: Double) -> ClockReading {
        ClockReading(wall: now.addingTimeInterval(wallOffset), monotonic: monotonic, timeZone: TimeZone(identifier: "UTC")!)
    }

    private func ringWithAKey() throws -> VowKeyRing {
        var ring = VowKeyRing(salt: salt)
        _ = try ring.register(payload: tag, name: "Tag", kind: .nfc, at: now, id: "k1")
        return ring
    }

    func testAResetWaitsSeventyTwoHoursOnBothClocks() throws {
        var ring = try ringWithAKey()
        ring.requestReset(at: reading(0, 1_000))
        XCTAssertEqual(ring.resetDueAt, now.addingTimeInterval(VowKeyRing.resetDelay))

        // Wall clock moved forward three days, monotonic barely moved.
        XCTAssertFalse(ring.applyResetIfDue(at: reading(VowKeyRing.resetDelay, 1_060)))
        XCTAssertFalse(ring.isEmpty)
        // A minute short on the monotonic clock.
        XCTAssertFalse(ring.applyResetIfDue(at: reading(VowKeyRing.resetDelay, 1_000 + VowKeyRing.resetDelay - 60)))
        // Both clocks agree that three days passed.
        XCTAssertTrue(ring.applyResetIfDue(at: reading(VowKeyRing.resetDelay, 1_000 + VowKeyRing.resetDelay)))
        XCTAssertTrue(ring.isEmpty)
        XCTAssertNil(ring.resetRequest)
    }

    func testAfterARestartTheWallClockDecides() throws {
        var ring = try ringWithAKey()
        ring.requestReset(at: reading(0, 50_000))
        XCTAssertFalse(ring.applyResetIfDue(at: reading(VowKeyRing.resetDelay - 1, 10)))
        XCTAssertTrue(ring.applyResetIfDue(at: reading(VowKeyRing.resetDelay, 10)))
    }

    func testAskingAgainDoesNotRestartTheWaitAndCancellingKeepsTheKeys() throws {
        var ring = try ringWithAKey()
        ring.requestReset(at: reading(0, 0))
        ring.requestReset(at: reading(3_600, 3_600))
        XCTAssertEqual(ring.resetRequest?.wall, now)
        ring.cancelReset()
        XCTAssertNil(ring.resetRequest)
        XCTAssertFalse(ring.applyResetIfDue(at: reading(VowKeyRing.resetDelay * 2, VowKeyRing.resetDelay * 2)))
        XCTAssertEqual(ring.keys.count, 1)
    }

    func testAnEmptyRingHasNothingToReset() {
        var ring = VowKeyRing(salt: salt)
        ring.requestReset(at: reading(0, 0))
        XCTAssertNil(ring.resetRequest)
    }

    func testRegisteringAKeyWithdrawsAWaitingReset() throws {
        var ring = try ringWithAKey()
        ring.requestReset(at: reading(0, 0))
        _ = try ring.register(payload: code, name: "Code", kind: .qr, at: now)
        XCTAssertNil(ring.resetRequest)
    }

    func testARingSavedBeforeResetsDecodes() throws {
        let legacy = #"{"version":1,"salt":"\#(salt.base64EncodedString())","keys":[]}"#
        let decoded = try JSONDecoder().decode(VowKeyRing.self, from: Data(legacy.utf8))
        XCTAssertNil(decoded.resetRequest)
    }

    // MARK: The gate

    func testAKeyIsNeededOnlyToWeakenActiveProtection() {
        XCTAssertTrue(VowKeyGate.isRequired(ringIsEmpty: false, isActivated: true, isReduction: true))
        XCTAssertFalse(VowKeyGate.isRequired(ringIsEmpty: true, isActivated: true, isReduction: true))
        XCTAssertFalse(VowKeyGate.isRequired(ringIsEmpty: false, isActivated: false, isReduction: true))
        XCTAssertFalse(VowKeyGate.isRequired(ringIsEmpty: false, isActivated: true, isReduction: false))
    }

    func testAPresentationIsUsedOnce() {
        var presentation: VowKeyPresentation? = VowKeyPresentation(keyId: "k1", at: now)
        XCTAssertTrue(VowKeyGate.consume(&presentation, at: now.addingTimeInterval(30)))
        XCTAssertNil(presentation)
        XCTAssertFalse(VowKeyGate.consume(&presentation, at: now.addingTimeInterval(31)))
    }

    func testAStalePresentationIsDiscarded() {
        var presentation: VowKeyPresentation? = VowKeyPresentation(keyId: "k1", at: now)
        XCTAssertFalse(VowKeyGate.consume(&presentation, at: now.addingTimeInterval(VowKeyRing.presentationWindow + 1)))
        XCTAssertNil(presentation)
    }
}
