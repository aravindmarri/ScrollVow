import XCTest
@testable import ScrollVowCore

final class ShieldCopywriterTests: XCTestCase {
    private let locale = Locale(identifier: "en_US")

    private func instant(_ day: Int, _ hour: Int, _ minute: Int = 0) -> EvaluationInstant {
        EvaluationInstant(date: Fixtures.date(2026, 3, day, hour, minute, in: Fixtures.utc), timeZone: Fixtures.utc)
    }

    private func compose(
        _ subject: ShieldSubject = .application,
        policy: PolicyDocument?,
        at instant: EvaluationInstant,
        messages: [String] = []
    ) -> ShieldCopy {
        ShieldCopywriter.compose(
            subject: subject,
            policy: policy,
            instant: instant,
            approvedMessages: messages,
            locale: locale
        )
    }

    func testNamesTheScheduleAndItsReleaseTime() {
        let copy = compose(policy: Fixtures.policy([Fixtures.office, Fixtures.sleep]), at: instant(2, 10))

        XCTAssertEqual(copy.title, "You chose to protect this time.")
        XCTAssertEqual(copy.primaryButton, "Go Back")
        XCTAssertTrue(copy.subtitle.hasPrefix("\u{201C}Office hours\u{201D} is on until "))
        XCTAssertTrue(copy.subtitle.contains("5:00"))
        XCTAssertTrue(copy.subtitle.hasSuffix("Return to what matters."))
    }

    func testAReleaseOnAnotherDayIncludesTheWeekday() {
        // Monday 23:30: sleep runs until Tuesday 07:00.
        let copy = compose(policy: Fixtures.policy([Fixtures.sleep]), at: instant(2, 23, 30))
        XCTAssertTrue(copy.subtitle.contains("Tue"))
        XCTAssertTrue(copy.subtitle.contains("7:00"))
    }

    func testOverlappingSchedulesAreDescribedTogether() {
        let late = FocusSchedule(
            id: "late",
            name: "Late work",
            kind: .office,
            isEnabled: true,
            windows: [ScheduleWindow(weekdayMask: Fixtures.allDays, startMinute: 22 * 60, endMinute: 60)]
        )
        let copy = compose(policy: Fixtures.policy([late, Fixtures.sleep]), at: instant(2, 23, 30))
        XCTAssertTrue(copy.subtitle.hasPrefix("Your protected hours are on until "))
    }

    func testContinuousProtectionHasNoReleaseTime() {
        let always = FocusSchedule(
            id: "always",
            name: "Always",
            kind: .custom,
            isEnabled: true,
            windows: [ScheduleWindow(weekdayMask: Fixtures.allDays, startMinute: 0, endMinute: 0)]
        )
        let copy = compose(policy: Fixtures.policy([always]), at: instant(4, 3))
        XCTAssertTrue(copy.subtitle.contains("around the clock"))
    }

    func testFallsBackWhenThePolicyIsUnreadableOrNotActiveByTheDeviceClock() {
        let unreadable = compose(.application, policy: nil, at: instant(2, 10))
        XCTAssertEqual(
            unreadable.subtitle,
            "This app is unavailable during your protected hours. Return to what matters."
        )

        // A shield held conservatively after a clock change: no time is claimed.
        let held = compose(.website, policy: Fixtures.policy([Fixtures.office]), at: instant(2, 19))
        XCTAssertEqual(
            held.subtitle,
            "This site is unavailable during your protected hours. Return to what matters."
        )
    }

    func testAnApprovedMessageReplacesTheClosingLine() {
        let messages = ["You are building the life you want.", "One quiet hour at a time."]
        let copy = compose(policy: Fixtures.policy([Fixtures.office]), at: instant(2, 10), messages: messages)

        XCTAssertFalse(copy.subtitle.contains("Return to what matters."))
        XCTAssertTrue(messages.contains { copy.subtitle.hasSuffix($0) })

        // The choice is stable for the whole day.
        let later = compose(policy: Fixtures.policy([Fixtures.office]), at: instant(2, 15), messages: messages)
        XCTAssertEqual(copy.subtitle.suffix(20), later.subtitle.suffix(20))
    }

    func testUnusableMessagesAreIgnored() {
        let messages = ["   ", String(repeating: "x", count: 200)]
        let copy = compose(policy: Fixtures.policy([Fixtures.office]), at: instant(2, 10), messages: messages)
        XCTAssertTrue(copy.subtitle.hasSuffix("Return to what matters."))
    }

    func testTheShieldNeverOffersAWayAround() {
        let policies: [PolicyDocument?] = [nil, Fixtures.policy([Fixtures.office, Fixtures.sleep])]
        for policy in policies {
            for subject in [ShieldSubject.application, .website] {
                let copy = compose(subject, policy: policy, at: instant(2, 10))
                let text = (copy.title + " " + copy.subtitle + " " + copy.primaryButton).lowercased()
                for forbidden in ["ignore", "snooze", "unlock", "one more minute", "remind me", "minutes left"] {
                    XCTAssertFalse(text.contains(forbidden), "shield copy contains \"\(forbidden)\"")
                }
            }
        }
    }
}
