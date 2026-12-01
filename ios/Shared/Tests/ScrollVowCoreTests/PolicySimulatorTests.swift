import XCTest
@testable import ScrollVowCore

/// The simulator's rules are replayed from the shared vectors. These tests
/// cover what the vectors cannot: turning a real date and time zone into the
/// days the rules are given.
final class PolicySimulatorTests: XCTestCase {
    private let berlin = TimeZone(identifier: "Europe/Berlin")!

    // MARK: Days and clock changes

    func testOrdinaryDaysStartOnTheRightWeekday() {
        // Monday 2 March 2026.
        let days = PolicySimulator.days(startingAt: Fixtures.referenceDate, in: Fixtures.utc)

        XCTAssertEqual(days.map(\.weekday), [0, 1, 2, 3, 4, 5, 6])
        XCTAssertTrue(days.allSatisfy { $0.skipped == nil && $0.repeated == nil })
    }

    func testTheSpringChangeInBerlinSkipsAnHour() {
        // Clocks go from 02:00 to 03:00 on Sunday 29 March 2026.
        let saturday = Fixtures.date(2026, 3, 28, 12, 0, in: berlin)

        let days = PolicySimulator.days(startingAt: saturday, in: berlin, count: 3)

        XCTAssertEqual(days.map(\.weekday), [5, 6, 0])
        XCTAssertNil(days[0].skipped)
        XCTAssertEqual(days[1].skipped, [120, 180])
        XCTAssertNil(days[1].repeated)
        XCTAssertNil(days[2].skipped)
    }

    func testTheAutumnChangeInNewYorkRepeatsAnHour() {
        // Clocks go from 02:00 back to 01:00 on Sunday 1 November 2026.
        let saturday = Fixtures.date(2026, 10, 31, 9, 0, in: Fixtures.newYork)

        let days = PolicySimulator.days(startingAt: saturday, in: Fixtures.newYork, count: 3)

        XCTAssertEqual(days.map(\.weekday), [5, 6, 0])
        XCTAssertEqual(days[1].repeated, [60, 120])
        XCTAssertNil(days[1].skipped)
    }

    func testAZoneWithoutSummerTimeNeverChanges() {
        let start = Fixtures.date(2026, 3, 27, 8, 0, in: Fixtures.kolkata)
        let days = PolicySimulator.days(startingAt: start, in: Fixtures.kolkata, count: 14)
        XCTAssertEqual(days.count, 14)
        XCTAssertTrue(days.allSatisfy { $0.skipped == nil && $0.repeated == nil })
    }

    // MARK: Placing a pending change

    func testAMomentIsPlacedOnItsDayAndMinute() {
        let start = Fixtures.referenceDate // Monday 12:00 UTC
        let tuesdayAfternoon = Fixtures.date(2026, 3, 3, 14, 5, in: Fixtures.utc)

        let position = PolicySimulator.position(of: tuesdayAfternoon, startingAt: start, in: Fixtures.utc, dayCount: 7)

        XCTAssertEqual(position?.dayIndex, 1)
        XCTAssertEqual(position?.minuteOfDay, 14 * 60 + 5)
    }

    func testAMomentThatHasPassedBelongsToTheFirstMinute() {
        let start = Fixtures.referenceDate
        let lastWeek = start.addingTimeInterval(-5 * 86_400)

        let position = PolicySimulator.position(of: lastWeek, startingAt: start, in: Fixtures.utc, dayCount: 7)

        XCTAssertEqual(position?.dayIndex, 0)
        XCTAssertEqual(position?.minuteOfDay, 0)
    }

    func testAMomentBeyondTheLastDayIsLeftOut() {
        let start = Fixtures.referenceDate
        let nextWeek = Fixtures.date(2026, 3, 9, 0, 0, in: Fixtures.utc)
        XCTAssertNil(PolicySimulator.position(of: nextWeek, startingAt: start, in: Fixtures.utc, dayCount: 7))
        let lastMinute = Fixtures.date(2026, 3, 8, 23, 59, in: Fixtures.utc)
        XCTAssertEqual(
            PolicySimulator.position(of: lastMinute, startingAt: start, in: Fixtures.utc, dayCount: 7)?.dayIndex,
            6
        )
    }

    func testAMomentIsPlacedByTheZoneItIsReadIn() {
        // 23:30 in New York on Monday is already Tuesday in UTC.
        let start = Fixtures.date(2026, 3, 2, 8, 0, in: Fixtures.newYork)
        let late = Fixtures.date(2026, 3, 2, 23, 30, in: Fixtures.newYork)

        XCTAssertEqual(
            PolicySimulator.position(of: late, startingAt: start, in: Fixtures.newYork, dayCount: 7)?.dayIndex,
            0
        )
        XCTAssertEqual(PolicySimulator.position(of: late, startingAt: start, in: Fixtures.utc, dayCount: 7)?.dayIndex, 1)
    }

    // MARK: End to end

    func testSleepLosesAnHourOnTheNightTheClocksGoForward() {
        let saturday = Fixtures.date(2026, 3, 28, 12, 0, in: berlin)
        let days = PolicySimulator.days(startingAt: saturday, in: berlin, count: 2)

        let simulation = PolicySimulator.simulate(Fixtures.policy([Fixtures.sleep]), days: days, changes: [])

        // Saturday: 00:00 to 07:00 and 23:00 to midnight. Sunday: the same,
        // less the hour that does not happen.
        XCTAssertEqual(simulation.days.map(\.protectedMinutes), [480, 420])
        XCTAssertEqual(simulation.days.map(\.lengthMinutes), [1440, 1380])
        XCTAssertEqual(simulation.totalMinutes, 2820)
        XCTAssertEqual(simulation.notes.first { $0.code == .clocksSkipAhead }?.minutes, 60)
    }

    func testAPendingChangeIsShownFromTheMomentItMayApply() throws {
        let start = Fixtures.referenceDate
        let days = PolicySimulator.days(startingAt: start, in: Fixtures.utc)
        let effective = Fixtures.date(2026, 3, 4, 12, 0, in: Fixtures.utc)
        let position = try XCTUnwrap(
            PolicySimulator.position(of: effective, startingAt: start, in: Fixtures.utc, dayCount: days.count)
        )
        let change = SimulationChange(
            id: "delete",
            dayIndex: position.dayIndex,
            minuteOfDay: position.minuteOfDay,
            operation: .deleteSchedule(id: "office")
        )

        let simulation = PolicySimulator.simulate(Fixtures.policy([Fixtures.office]), days: days, changes: [change])

        // Monday and Tuesday in full, Wednesday until noon, nothing after.
        XCTAssertEqual(simulation.days.map(\.protectedMinutes), [480, 480, 180, 0, 0, 0, 0])
        XCTAssertEqual(
            simulation.changes,
            [SimulationMarker(changeId: "delete", dayIndex: 2, minuteOfDay: 720, altersTimeline: true)]
        )
    }

    func testSimulatingDoesNotNeedAnActivatedPolicy() {
        let draft = Fixtures.policy([Fixtures.office], activated: false)
        let days = PolicySimulator.days(startingAt: Fixtures.referenceDate, in: Fixtures.utc)

        let simulation = PolicySimulator.simulate(draft, days: days, changes: [])

        XCTAssertEqual(simulation.totalProtectedMinutes, 5 * 480)
    }
}
