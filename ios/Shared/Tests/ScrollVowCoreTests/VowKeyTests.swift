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
}
