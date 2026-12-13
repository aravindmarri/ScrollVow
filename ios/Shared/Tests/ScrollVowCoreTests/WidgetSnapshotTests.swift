import XCTest
@testable import ScrollVowCore

final class WidgetSnapshotTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!

    /// Monday 14 December 2026 at the given time, UTC.
    private func monday(_ hour: Int, _ minute: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: hour, minute: minute))!
    }

    private func policy(activated: Bool = true) -> PolicyDocument {
        var policy = PolicyDocument.initial(now: monday(0))
        if activated { policy.activatedAt = monday(0) }
        policy.schedules = [
            FocusSchedule(
                id: "office",
                name: "Acme quarterly crunch",
                kind: .office,
                isEnabled: true,
                windows: [ScheduleWindow(weekdayMask: 0b001_1111, startMinute: 9 * 60, endMinute: 17 * 60)]
            ),
            FocusSchedule(
                id: "sleep",
                name: "Sleep",
                kind: .sleep,
                isEnabled: true,
                windows: [ScheduleWindow(weekdayMask: ScheduleWindow.allWeekdaysMask, startMinute: 23 * 60, endMinute: 7 * 60)]
            ),
        ]
        return policy
    }

    func testNotSetUpBeforeActivationOrWithoutAPolicy() {
        XCTAssertEqual(WidgetSnapshot.make(policy: nil, at: monday(10), timeZone: utc).state, .notSetUp)
        XCTAssertEqual(WidgetSnapshot.make(policy: policy(activated: false), at: monday(10), timeZone: utc).state, .notSetUp)
        XCTAssertEqual(WidgetSnapshot.timeline(policy: nil, from: monday(10), timeZone: utc).count, 1)
    }

    func testInsideAWindowItSaysUntilWhenByKindNotByName() {
        let snapshot = WidgetSnapshot.make(policy: policy(), at: monday(10), timeZone: utc)
        XCTAssertEqual(snapshot.state, .protected(kind: "Office hours", until: monday(17)))
    }

    func testBetweenWindowsItSaysWhatComesNext() {
        let snapshot = WidgetSnapshot.make(policy: policy(), at: monday(18), timeZone: utc)
        XCTAssertEqual(snapshot.state, .free(next: monday(23), kind: "Sleep"))
    }

    func testTheTimelineTurnsOverAtEachBoundary() {
        let entries = WidgetSnapshot.timeline(policy: policy(), from: monday(8), timeZone: utc)
        XCTAssertEqual(
            entries.map(\.date),
            [monday(8), monday(9), monday(17), monday(23), monday(7).addingTimeInterval(24 * 60 * 60)]
        )
        XCTAssertEqual(entries[1].state, .protected(kind: "Office hours", until: monday(17)))
        XCTAssertEqual(entries[2].state, .free(next: monday(23), kind: "Sleep"))
        if case .protected(let kind, _) = entries[3].state {
            XCTAssertEqual(kind, "Sleep")
        } else {
            XCTFail("23:00 should be protected")
        }
    }

    func testNoScheduleNameEverReachesTheWidget() {
        for entry in WidgetSnapshot.timeline(policy: policy(), from: monday(0), timeZone: utc) {
            XCTAssertFalse(String(describing: entry.state).contains("Acme"))
        }
    }

    func testTheTimelineIsBounded() {
        var busy = policy()
        busy.schedules = (0..<10).map { index in
            FocusSchedule(
                id: "s\(index)",
                name: "s\(index)",
                kind: .custom,
                isEnabled: true,
                windows: [ScheduleWindow(weekdayMask: ScheduleWindow.allWeekdaysMask, startMinute: index * 120, endMinute: index * 120 + 30)]
            )
        }
        let entries = WidgetSnapshot.timeline(policy: busy, from: monday(0), timeZone: utc)
        XCTAssertLessThanOrEqual(entries.count, WidgetSnapshot.timelineLimit)
        XCTAssertTrue(entries.allSatisfy { $0.date <= monday(0).addingTimeInterval(WidgetSnapshot.horizon) })
    }
}
