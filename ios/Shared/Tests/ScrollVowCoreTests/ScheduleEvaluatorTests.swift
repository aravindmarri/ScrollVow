import XCTest
@testable import ScrollVowCore

/// Date-level behaviour: weekdays, daylight saving time and time zones.
final class ScheduleEvaluatorTests: XCTestCase {
    private func instant(_ date: Date, _ zone: TimeZone) -> EvaluationInstant {
        EvaluationInstant(date: date, timeZone: zone)
    }

    func testMinuteOfWeekStartsOnMonday() {
        let mondayMidnight = Fixtures.date(2026, 3, 2, 0, 0, in: Fixtures.utc)
        XCTAssertEqual(WeekClock.minuteOfWeek(instant(mondayMidnight, Fixtures.utc)), 0)

        let sundayLastMinute = Fixtures.date(2026, 3, 8, 23, 59, in: Fixtures.utc)
        XCTAssertEqual(WeekClock.minuteOfWeek(instant(sundayLastMinute, Fixtures.utc)), 10079)

        let wednesdayNoon = Fixtures.date(2026, 3, 4, 12, 0, in: Fixtures.utc)
        XCTAssertEqual(WeekClock.minuteOfWeek(instant(wednesdayNoon, Fixtures.utc)), 2 * 1440 + 720)
    }

    func testOfficeHoursOnAWeekday() {
        let policy = Fixtures.policy([Fixtures.office, Fixtures.sleep])
        let mondayTen = Fixtures.date(2026, 3, 2, 10, 0, in: Fixtures.newYork)

        let evaluation = ScheduleEvaluator.evaluate(policy, at: instant(mondayTen, Fixtures.newYork))

        XCTAssertEqual(evaluation.activeKinds, [.office])
        XCTAssertEqual(evaluation.activeScheduleNames, ["Office hours"])
        XCTAssertEqual(evaluation.releaseAt, Fixtures.date(2026, 3, 2, 17, 0, in: Fixtures.newYork))
        XCTAssertFalse(evaluation.isContinuous)
        XCTAssertNil(evaluation.nextStartAt)
    }

    func testWeekendHasNoOfficeHoursAndPointsAtTheNextStart() {
        let policy = Fixtures.policy([Fixtures.office])
        let saturdayNoon = Fixtures.date(2026, 3, 7, 12, 0, in: Fixtures.london)

        let evaluation = ScheduleEvaluator.evaluate(policy, at: instant(saturdayNoon, Fixtures.london))

        XCTAssertTrue(evaluation.activeKinds.isEmpty)
        XCTAssertEqual(evaluation.nextStartAt, Fixtures.date(2026, 3, 9, 9, 0, in: Fixtures.london))
        XCTAssertEqual(evaluation.nextScheduleName, "Office hours")
        XCTAssertEqual(evaluation.nextKind, .office)
    }

    func testSleepWindowCrossesMidnight() {
        let policy = Fixtures.policy([Fixtures.sleep])
        let justAfterMidnight = Fixtures.date(2026, 3, 3, 0, 30, in: Fixtures.kolkata)

        let evaluation = ScheduleEvaluator.evaluate(policy, at: instant(justAfterMidnight, Fixtures.kolkata))

        XCTAssertEqual(evaluation.activeKinds, [.sleep])
        XCTAssertEqual(evaluation.releaseAt, Fixtures.date(2026, 3, 3, 7, 0, in: Fixtures.kolkata))
    }

    func testOvernightShiftBelongsToTheDayItStartsOn() {
        // Monday 22:00 to Tuesday 06:00 only.
        let shift = FocusSchedule(
            id: "shift",
            name: "Night shift",
            kind: .office,
            isEnabled: true,
            windows: [ScheduleWindow(weekdayMask: 0b000_0001, startMinute: 22 * 60, endMinute: 6 * 60)]
        )
        let policy = Fixtures.policy([shift])

        let tuesdayEarly = Fixtures.date(2026, 3, 3, 5, 0, in: Fixtures.utc)
        XCTAssertEqual(ScheduleEvaluator.activeKinds(policy, at: instant(tuesdayEarly, Fixtures.utc)), [.office])

        let wednesdayEarly = Fixtures.date(2026, 3, 4, 5, 0, in: Fixtures.utc)
        XCTAssertTrue(ScheduleEvaluator.activeKinds(policy, at: instant(wednesdayEarly, Fixtures.utc)).isEmpty)

        let mondayEarly = Fixtures.date(2026, 3, 2, 5, 0, in: Fixtures.utc)
        XCTAssertTrue(ScheduleEvaluator.activeKinds(policy, at: instant(mondayEarly, Fixtures.utc)).isEmpty)
    }

    func testNothingIsActiveBeforeActivation() {
        let policy = Fixtures.policy([Fixtures.office], activated: false)
        let mondayTen = Fixtures.date(2026, 3, 2, 10, 0, in: Fixtures.utc)
        XCTAssertTrue(ScheduleEvaluator.activeKinds(policy, at: instant(mondayTen, Fixtures.utc)).isEmpty)
        XCTAssertEqual(ScheduleEvaluator.evaluate(policy, at: instant(mondayTen, Fixtures.utc)), .inactive)
    }

    // MARK: Daylight saving time

    func testSpringForwardKeepsTheWallClockReleaseTime() {
        // US clocks jump from 02:00 to 03:00 on Sunday 8 March 2026.
        let policy = Fixtures.policy([Fixtures.sleep])
        let saturdayLate = Fixtures.date(2026, 3, 7, 23, 30, in: Fixtures.newYork)

        let evaluation = ScheduleEvaluator.evaluate(policy, at: instant(saturdayLate, Fixtures.newYork))
        let release = Fixtures.date(2026, 3, 8, 7, 0, in: Fixtures.newYork)

        XCTAssertEqual(evaluation.releaseAt, release)
        // 7.5 wall-clock hours, but only 6.5 real hours because one is skipped.
        XCTAssertEqual(release.timeIntervalSince(saturdayLate), 6.5 * 3600, accuracy: 1)
    }

    func testFallBackKeepsTheWallClockReleaseTime() {
        // US clocks fall from 02:00 back to 01:00 on Sunday 1 November 2026.
        let policy = Fixtures.policy([Fixtures.sleep])
        let saturdayLate = Fixtures.date(2026, 10, 31, 23, 30, in: Fixtures.newYork)

        let evaluation = ScheduleEvaluator.evaluate(policy, at: instant(saturdayLate, Fixtures.newYork))
        let release = Fixtures.date(2026, 11, 1, 7, 0, in: Fixtures.newYork)

        XCTAssertEqual(evaluation.releaseAt, release)
        XCTAssertEqual(release.timeIntervalSince(saturdayLate), 8.5 * 3600, accuracy: 1)
    }

    func testWindowStartingInTheSkippedHourIsActiveOnceTheClockPassesIt() {
        // 02:30 does not exist on the spring-forward night. At 03:05 the wall
        // clock is past the start, so the window is simply active.
        let early = FocusSchedule(
            id: "early",
            name: "Early",
            kind: .custom,
            isEnabled: true,
            windows: [ScheduleWindow(weekdayMask: Fixtures.allDays, startMinute: 2 * 60 + 30, endMinute: 4 * 60)]
        )
        let policy = Fixtures.policy([early])
        let afterJump = Fixtures.date(2026, 3, 8, 3, 5, in: Fixtures.newYork)
        XCTAssertEqual(ScheduleEvaluator.activeKinds(policy, at: instant(afterJump, Fixtures.newYork)), [.custom])
    }

    func testRepeatedHourOnFallBackIsCoveredBothTimes() {
        let window = FocusSchedule(
            id: "night",
            name: "Night",
            kind: .custom,
            isEnabled: true,
            windows: [ScheduleWindow(weekdayMask: Fixtures.allDays, startMinute: 60, endMinute: 120)]
        )
        let policy = Fixtures.policy([window])
        // 01:30 happens twice on 1 November 2026 in New York; 05:30 and 06:30 UTC.
        let first = Fixtures.date(2026, 11, 1, 5, 30, in: Fixtures.utc)
        let second = Fixtures.date(2026, 11, 1, 6, 30, in: Fixtures.utc)
        XCTAssertEqual(ScheduleEvaluator.activeKinds(policy, at: instant(first, Fixtures.newYork)), [.custom])
        XCTAssertEqual(ScheduleEvaluator.activeKinds(policy, at: instant(second, Fixtures.newYork)), [.custom])
    }

    // MARK: Time zones

    func testTheSameMomentIsEvaluatedInLocalTime() {
        let policy = Fixtures.policy([Fixtures.office])
        // 10:00 in London is 15:30 in Kolkata: office hours in both.
        let moment = Fixtures.date(2026, 3, 3, 10, 0, in: Fixtures.london)
        XCTAssertEqual(ScheduleEvaluator.activeKinds(policy, at: instant(moment, Fixtures.london)), [.office])
        XCTAssertEqual(ScheduleEvaluator.activeKinds(policy, at: instant(moment, Fixtures.kolkata)), [.office])
        // 10:00 in London is 05:00 in New York: before office hours there.
        XCTAssertTrue(ScheduleEvaluator.activeKinds(policy, at: instant(moment, Fixtures.newYork)).isEmpty)
    }

    func testAddingWallMinutesAcrossAMonthBoundary() {
        let start = Fixtures.date(2026, 1, 31, 23, 0, in: Fixtures.utc)
        let result = WeekClock.date(byAddingWallMinutes: 120, to: instant(start, Fixtures.utc))
        XCTAssertEqual(result, Fixtures.date(2026, 2, 1, 1, 0, in: Fixtures.utc))
    }

    // MARK: Coverage helpers

    func testFullDayWindowCoversTwentyFourHours() {
        let window = ScheduleWindow(weekdayMask: 0b010_0000, startMinute: 8 * 60, endMinute: 8 * 60)
        XCTAssertEqual(window.durationMinutes, 1440)
        XCTAssertTrue(window.crossesMidnight)
        XCTAssertEqual(WeekCoverage(windows: [window]).totalMinutes, 1440)
    }

    func testSupersetAndMissingMinutes() {
        let wide = WeekCoverage(windows: [ScheduleWindow(weekdayMask: 1, startMinute: 8 * 60, endMinute: 18 * 60)])
        let narrow = WeekCoverage(windows: [ScheduleWindow(weekdayMask: 1, startMinute: 9 * 60, endMinute: 17 * 60)])
        XCTAssertTrue(wide.isSuperset(of: narrow))
        XCTAssertFalse(narrow.isSuperset(of: wide))
        XCTAssertEqual(narrow.minutesMissing(from: wide), 120)
        XCTAssertEqual(wide.minutesMissing(from: narrow), 0)
        XCTAssertTrue(WeekCoverage().isEmpty)
        XCTAssertFalse(wide.isFull)
    }
}
