import XCTest
@testable import ScrollVowCore

final class ConservativeClockTests: XCTestCase {
    private let hour: Double = 3600
    private let day: Double = 86_400

    private func observe(_ clock: FakeClock, _ ledger: inout TimeLedger, pending: [String] = []) -> ClockAssessment {
        ConservativeClock.observe(clock.read(), ledger: &ledger, pendingChangeIds: pending)
    }

    // MARK: Credit

    func testFirstObservationCreditsNothing() {
        let clock = FakeClock()
        var ledger = TimeLedger()

        let assessment = observe(clock, &ledger, pending: ["a"])

        XCTAssertEqual(assessment.creditedSeconds, 0)
        XCTAssertFalse(assessment.clockSuspicious)
        XCTAssertFalse(assessment.rebootDetected)
        XCTAssertEqual(assessment.instants.count, 1)
        XCTAssertEqual(ledger.pendingCredits["a"], 0)
    }

    func testRealTimeIsCreditedToPendingChanges() {
        let clock = FakeClock()
        var ledger = TimeLedger()
        _ = observe(clock, &ledger, pending: ["a"])

        clock.advance(6 * hour)
        let assessment = observe(clock, &ledger, pending: ["a"])

        XCTAssertEqual(assessment.creditedSeconds, 6 * hour, accuracy: 0.001)
        XCTAssertEqual(ledger.pendingCredits["a"] ?? -1, 6 * hour, accuracy: 0.001)
    }

    func testAChangeCreatedLaterStartsFromZero() {
        let clock = FakeClock()
        var ledger = TimeLedger()
        _ = observe(clock, &ledger, pending: ["a"])

        // Five hours pass, and "b" is created just before this observation.
        clock.advance(5 * hour)
        _ = observe(clock, &ledger, pending: ["a", "b"])

        XCTAssertEqual(ledger.pendingCredits["a"] ?? -1, 5 * hour, accuracy: 0.001)
        XCTAssertEqual(ledger.pendingCredits["b"], 0)

        clock.advance(hour)
        _ = observe(clock, &ledger, pending: ["a", "b"])
        XCTAssertEqual(ledger.pendingCredits["b"] ?? -1, hour, accuracy: 0.001)
    }

    func testCreditsForChangesThatNoLongerExistAreDropped() {
        let clock = FakeClock()
        var ledger = TimeLedger()
        _ = observe(clock, &ledger, pending: ["a", "b"])
        clock.advance(hour)
        _ = observe(clock, &ledger, pending: ["b"])
        XCTAssertNil(ledger.pendingCredits["a"])
        XCTAssertNotNil(ledger.pendingCredits["b"])
    }

    // MARK: Clock tampering

    func testMovingTheClockForwardCreditsNothingAndIsFlagged() {
        let clock = FakeClock()
        var ledger = TimeLedger()
        _ = observe(clock, &ledger, pending: ["a"])
        let honestNow = clock.wall

        clock.tamper(by: 30 * hour)
        let assessment = observe(clock, &ledger, pending: ["a"])

        XCTAssertEqual(assessment.creditedSeconds, 0, accuracy: 0.001)
        XCTAssertEqual(ledger.pendingCredits["a"], 0)
        XCTAssertTrue(assessment.clockSuspicious)
        XCTAssertTrue(assessment.becameSuspicious)
        // Protection is evaluated at the device time AND at the believed time.
        XCTAssertEqual(assessment.instants.count, 2)
        XCTAssertEqual(assessment.instants[0].date, clock.wall)
        XCTAssertEqual(assessment.instants[1].date.timeIntervalSince(honestNow), 0, accuracy: 0.001)
    }

    func testMovingTheClockBackwardsIsAlsoFlagged() {
        let clock = FakeClock()
        var ledger = TimeLedger()
        _ = observe(clock, &ledger)

        clock.tamper(by: -3 * hour)
        XCTAssertTrue(observe(clock, &ledger).clockSuspicious)
    }

    func testSmallAdjustmentsAreTolerated() {
        let clock = FakeClock()
        var ledger = TimeLedger()
        _ = observe(clock, &ledger)

        clock.advance(hour)
        clock.tamper(by: 45) // a network time correction
        let assessment = observe(clock, &ledger)

        XCTAssertFalse(assessment.clockSuspicious)
        XCTAssertEqual(assessment.instants.count, 1)
    }

    func testTheTrustedTimelineKeepsAdvancingWhileSuspicious() {
        let clock = FakeClock()
        var ledger = TimeLedger()
        _ = observe(clock, &ledger)
        let honestStart = clock.wall

        clock.tamper(by: 10 * hour)
        _ = observe(clock, &ledger)
        clock.advance(2 * hour)
        let assessment = observe(clock, &ledger)

        XCTAssertTrue(assessment.clockSuspicious)
        XCTAssertFalse(assessment.becameSuspicious)
        XCTAssertEqual(assessment.instants[1].date.timeIntervalSince(honestStart), 2 * hour, accuracy: 0.001)
    }

    func testTheDeviceClockIsAcceptedAfterADayOfDisagreement() {
        let clock = FakeClock()
        var ledger = TimeLedger()
        _ = observe(clock, &ledger)

        clock.tamper(by: 10 * hour)
        XCTAssertTrue(observe(clock, &ledger).clockSuspicious)

        clock.advance(23 * hour)
        XCTAssertTrue(observe(clock, &ledger).clockSuspicious)

        clock.advance(2 * hour)
        let accepted = observe(clock, &ledger)
        XCTAssertFalse(accepted.clockSuspicious)
        XCTAssertEqual(accepted.instants.count, 1)

        // And it stays accepted.
        clock.advance(hour)
        XCTAssertFalse(observe(clock, &ledger).clockSuspicious)
    }

    func testPuttingTheClockBackClearsTheSuspicion() {
        let clock = FakeClock()
        var ledger = TimeLedger()
        _ = observe(clock, &ledger)

        clock.tamper(by: 10 * hour)
        XCTAssertTrue(observe(clock, &ledger).clockSuspicious)
        clock.tamper(by: -10 * hour)
        XCTAssertFalse(observe(clock, &ledger).clockSuspicious)
    }

    // MARK: Restarts

    func testAfterARestartOnlyUptimeIsCredited() {
        let clock = FakeClock(monotonic: 50_000)
        var ledger = TimeLedger()
        _ = observe(clock, &ledger, pending: ["a"])

        // Off for eight hours, then up for ten minutes.
        clock.reboot(offSeconds: 8 * hour, uptime: 600)
        let assessment = observe(clock, &ledger, pending: ["a"])

        XCTAssertTrue(assessment.rebootDetected)
        XCTAssertEqual(assessment.creditedSeconds, 600, accuracy: 0.001)
        XCTAssertEqual(ledger.pendingCredits["a"] ?? -1, 600, accuracy: 0.001)
        XCTAssertEqual(ledger.rebootCount, 1)
        // A clock that moved forward across a restart cannot be contradicted.
        XCTAssertFalse(assessment.clockSuspicious)
    }

    func testAClockMovedForwardAcrossARestartStillCreditsOnlyUptime() {
        let clock = FakeClock(monotonic: 50_000)
        var ledger = TimeLedger()
        _ = observe(clock, &ledger, pending: ["a"])

        clock.reboot(offSeconds: 0, uptime: 120)
        clock.tamper(by: 48 * hour)
        _ = observe(clock, &ledger, pending: ["a"])

        XCTAssertEqual(ledger.pendingCredits["a"] ?? -1, 120, accuracy: 0.001)
    }

    func testAClockMovedBackwardsAcrossARestartIsFlagged() {
        let clock = FakeClock(monotonic: 50_000)
        var ledger = TimeLedger()
        _ = observe(clock, &ledger)
        let before = clock.wall

        clock.reboot(offSeconds: 0, uptime: 300)
        clock.tamper(by: -5 * hour)
        let assessment = observe(clock, &ledger)

        XCTAssertTrue(assessment.clockSuspicious)
        // Real time is at least the last trusted time plus the uptime.
        XCTAssertEqual(assessment.instants[1].date.timeIntervalSince(before), 300, accuracy: 0.001)
    }

    // MARK: Time zones

    func testChangingTheTimeZoneKeepsTheOldZoneInForceForADay() {
        let clock = FakeClock(timeZone: Fixtures.london)
        var ledger = TimeLedger()
        _ = observe(clock, &ledger)

        clock.timeZone = Fixtures.kolkata
        let changed = observe(clock, &ledger)

        XCTAssertTrue(changed.inTimeZoneGrace)
        XCTAssertFalse(changed.clockSuspicious)
        XCTAssertEqual(changed.instants.map(\.timeZone), [Fixtures.kolkata, Fixtures.london])

        clock.advance(23 * hour)
        XCTAssertTrue(observe(clock, &ledger).inTimeZoneGrace)

        clock.advance(2 * hour)
        let expired = observe(clock, &ledger)
        XCTAssertFalse(expired.inTimeZoneGrace)
        XCTAssertEqual(expired.instants.count, 1)
    }

    func testTheGraceIsCountedInMonotonicTime() {
        let clock = FakeClock(timeZone: Fixtures.london)
        var ledger = TimeLedger()
        _ = observe(clock, &ledger)
        clock.timeZone = Fixtures.newYork
        _ = observe(clock, &ledger)

        // Jumping the wall clock a week ahead does not use up the grace.
        clock.tamper(by: 7 * day)
        let assessment = observe(clock, &ledger)

        XCTAssertTrue(assessment.inTimeZoneGrace)
        XCTAssertEqual(ledger.zoneGraceRemaining, ConservativeClock.timeZoneGraceSeconds, accuracy: 0.001)
        // Device time and trusted time, each in the new and the old zone.
        XCTAssertEqual(assessment.instants.count, 4)
    }

    func testReturningToTheOriginalZoneEndsTheGrace() {
        let clock = FakeClock(timeZone: Fixtures.london)
        var ledger = TimeLedger()
        _ = observe(clock, &ledger)
        clock.timeZone = Fixtures.kolkata
        _ = observe(clock, &ledger)

        clock.timeZone = Fixtures.london
        let back = observe(clock, &ledger)

        XCTAssertFalse(back.inTimeZoneGrace)
        XCTAssertNil(ledger.previousTimeZoneID)
    }

    func testHoppingThroughZonesKeepsHonouringTheOriginalOne() {
        let clock = FakeClock(timeZone: Fixtures.london)
        var ledger = TimeLedger()
        _ = observe(clock, &ledger)
        clock.timeZone = Fixtures.kolkata
        _ = observe(clock, &ledger)
        clock.advance(hour)

        clock.timeZone = Fixtures.newYork
        let assessment = observe(clock, &ledger)

        XCTAssertEqual(ledger.previousTimeZoneID, Fixtures.london.identifier)
        XCTAssertEqual(assessment.instants.map(\.timeZone), [Fixtures.newYork, Fixtures.london])
    }

    // MARK: The day vow decisions are made on

    private func decisionDay(_ clock: FakeClock, _ ledger: TimeLedger) -> Int {
        ConservativeClock.decisionDay(clock.read(), ledger: ledger)
    }

    func testTheDecisionDayIsTheDeviceDayWhenTheClockIsBelieved() {
        let clock = FakeClock()
        var ledger = TimeLedger()
        XCTAssertEqual(decisionDay(clock, ledger), Fixtures.today)

        _ = observe(clock, &ledger)
        clock.advance(2 * day)
        XCTAssertEqual(decisionDay(clock, ledger), Fixtures.today + 2)
    }

    func testMovingTheDateForwardDoesNotMoveTheDecisionDay() {
        let clock = FakeClock()
        var ledger = TimeLedger()
        _ = observe(clock, &ledger)

        // Seen before and after the next observation: the ledger is only read.
        clock.tamper(by: 30 * day)
        XCTAssertEqual(decisionDay(clock, ledger), Fixtures.today)
        _ = observe(clock, &ledger)
        let before = ledger
        XCTAssertEqual(decisionDay(clock, ledger), Fixtures.today)
        XCTAssertEqual(ledger, before)

        // Real time still counts.
        clock.advance(hour * 13)
        XCTAssertEqual(decisionDay(clock, ledger), Fixtures.today + 1)
    }

    func testAForwardDateIsBelievedForDecisionsAfterADay() {
        let clock = FakeClock()
        var ledger = TimeLedger()
        _ = observe(clock, &ledger)
        clock.tamper(by: 30 * day)
        _ = observe(clock, &ledger)

        clock.advance(day)
        XCTAssertEqual(decisionDay(clock, ledger), Fixtures.today + 31)
    }

    func testMovingTheDateBackMovesTheDecisionDayBack() {
        let clock = FakeClock()
        var ledger = TimeLedger()
        _ = observe(clock, &ledger)

        clock.tamper(by: -3 * day)
        XCTAssertEqual(decisionDay(clock, ledger), Fixtures.today - 3)
    }

    func testAZoneWhereItIsAlreadyTomorrowDoesNotMoveTheDecisionDay() {
        // 23:00 in London is already the next day in Kolkata.
        let clock = FakeClock(
            wall: Fixtures.referenceDate.addingTimeInterval(11 * hour),
            timeZone: Fixtures.london
        )
        var ledger = TimeLedger()
        _ = observe(clock, &ledger)
        XCTAssertEqual(decisionDay(clock, ledger), Fixtures.today)

        clock.timeZone = Fixtures.kolkata
        XCTAssertEqual(decisionDay(clock, ledger), Fixtures.today)
        _ = observe(clock, &ledger)
        XCTAssertEqual(decisionDay(clock, ledger), Fixtures.today)

        clock.advance(day)
        XCTAssertEqual(decisionDay(clock, ledger), Fixtures.today + 2)
    }

    // MARK: Persistence

    func testLedgerSurvivesEncodingAndToleratesMissingFields() throws {
        var ledger = TimeLedger()
        let clock = FakeClock()
        _ = observe(clock, &ledger, pending: ["a"])

        let data = try SVCoding.encoder().encode(ledger)
        XCTAssertEqual(try SVCoding.decoder().decode(TimeLedger.self, from: data), ledger)

        let sparse = try SVCoding.decoder().decode(TimeLedger.self, from: Data("{}".utf8))
        XCTAssertEqual(sparse, TimeLedger())
    }
}
