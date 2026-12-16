import XCTest
@testable import ScrollVowCore

final class LiveActivityPlanTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!

    /// Monday 14 December 2026 at the given time, UTC.
    private func monday(_ hour: Int, _ minute: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: hour, minute: minute))!
    }

    private func policy(activated: Bool = true, windows: [ScheduleWindow]? = nil) -> PolicyDocument {
        var policy = PolicyDocument.initial(now: monday(0))
        if activated { policy.activatedAt = monday(0) }
        policy.schedules = [
            FocusSchedule(
                id: "office",
                name: "Acme quarterly crunch",
                kind: .office,
                isEnabled: true,
                windows: windows ?? [ScheduleWindow(weekdayMask: 0b001_1111, startMinute: 9 * 60, endMinute: 17 * 60)]
            ),
        ]
        return policy
    }

    func testShownInsideAWindowByKindWithItsEnd() {
        XCTAssertEqual(
            LiveActivityPlan.make(policy: policy(), at: monday(10), timeZone: utc),
            LiveActivityPlan(kind: "Office hours", until: monday(17))
        )
    }

    func testNotShownOutsideAWindowOrBeforeActivation() {
        XCTAssertNil(LiveActivityPlan.make(policy: policy(), at: monday(18), timeZone: utc))
        XCTAssertNil(LiveActivityPlan.make(policy: policy(activated: false), at: monday(10), timeZone: utc))
        XCTAssertNil(LiveActivityPlan.make(policy: nil, at: monday(10), timeZone: utc))
    }

    func testNotShownWhenTheEndIsBeyondWhatIOSKeepsRunning() {
        // From 08:30, the 08:00 to 17:00 window has eight and a half hours left:
        // the countdown would be cut off, so nothing is shown until 09:00.
        let early = policy(windows: [ScheduleWindow(weekdayMask: 0b001_1111, startMinute: 8 * 60, endMinute: 17 * 60)])
        XCTAssertNil(LiveActivityPlan.make(policy: early, at: monday(8, 30), timeZone: utc))
        XCTAssertNotNil(LiveActivityPlan.make(policy: early, at: monday(9), timeZone: utc))
    }

    func testNoScheduleNameReachesTheLockScreen() {
        let plan = LiveActivityPlan.make(policy: policy(), at: monday(10), timeZone: utc)
        XCTAssertFalse(String(describing: plan).contains("Acme"))
    }
}
