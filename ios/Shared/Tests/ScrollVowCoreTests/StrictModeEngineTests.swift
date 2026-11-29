import XCTest
@testable import ScrollVowCore

final class StrictModeEngineTests: XCTestCase {
    private let now = Fixtures.referenceDate
    private let day: TimeInterval = 24 * 60 * 60

    private var base: PolicyDocument {
        Fixtures.policy([Fixtures.office, Fixtures.sleep])
    }

    private var shorterOffice: FocusSchedule {
        var schedule = Fixtures.office
        schedule.windows = [ScheduleWindow(weekdayMask: Fixtures.weekdays, startMinute: 10 * 60, endMinute: 17 * 60)]
        return schedule
    }

    private var longerOffice: FocusSchedule {
        var schedule = Fixtures.office
        schedule.windows = [ScheduleWindow(weekdayMask: Fixtures.weekdays, startMinute: 8 * 60, endMinute: 18 * 60)]
        return schedule
    }

    // MARK: Submitting

    func testIncreasingProtectionAppliesImmediately() throws {
        let result = try StrictModeEngine.submit(.upsertSchedule(longerOffice), to: base, now: now)

        XCTAssertEqual(result.outcome, .applied)
        XCTAssertEqual(result.policy.schedule(withId: "office"), longerOffice)
        XCTAssertTrue(result.policy.pendingChanges.isEmpty)
        XCTAssertEqual(result.policy.version, base.version + 1)
        XCTAssertFalse(result.assessment.isReduction)
    }

    func testReducingProtectionIsParkedAndTheOldScheduleStaysInForce() throws {
        let result = try StrictModeEngine.submit(
            .upsertSchedule(shorterOffice),
            to: base,
            now: now,
            makeIdentifier: { "change-1" }
        )

        guard case .scheduled(let change) = result.outcome else {
            return XCTFail("expected the change to be scheduled")
        }
        XCTAssertEqual(change.id, "change-1")
        XCTAssertEqual(change.effectiveAt, now.addingTimeInterval(day))
        XCTAssertEqual(change.requiredElapsedSeconds, day)
        XCTAssertEqual(change.reasons, [.coverageReduced])
        XCTAssertEqual(change.targetKey, "schedule:office")
        // Nothing about the enforced schedule has changed yet.
        XCTAssertEqual(result.policy.schedule(withId: "office"), Fixtures.office)
        XCTAssertEqual(result.policy.pendingChanges, [change])
        XCTAssertEqual(result.assessment.removedMinutesPerWeek, 300)
    }

    func testThereIsNoImmediatePathForAnyReductionUnderStrictMode() throws {
        let reductions: [PolicyOperation] = [
            .upsertSchedule(shorterOffice),
            .deleteSchedule(id: "office"),
            .setStrictMode(false),
            .setCooldownMinutes(60),
            .removeAccountabilityPin(recovery: false),
            .removeAccountabilityPin(recovery: true),
        ]
        for operation in reductions {
            let result = try StrictModeEngine.submit(operation, to: base, now: now)
            guard case .scheduled = result.outcome else {
                return XCTFail("\(operation.kind) applied immediately under strict mode")
            }
            XCTAssertGreaterThanOrEqual(result.assessment.delaySeconds, day)
        }

        let selection = try StrictModeEngine.submit(.replaceSelection, to: base, now: now, selectionReduces: true)
        guard case .scheduled = selection.outcome else {
            return XCTFail("a selection reduction applied immediately under strict mode")
        }
    }

    func testANewRequestForTheSameTargetReplacesTheOldOne() throws {
        let first = try StrictModeEngine.submit(.upsertSchedule(shorterOffice), to: base, now: now, makeIdentifier: { "a" })
        let later = now.addingTimeInterval(3600)
        let second = try StrictModeEngine.submit(.deleteSchedule(id: "office"), to: first.policy, now: later, makeIdentifier: { "b" })

        XCTAssertEqual(second.policy.pendingChanges.map(\.id), ["b"])
        XCTAssertEqual(second.policy.pendingChanges.first?.effectiveAt, later.addingTimeInterval(day))
    }

    func testAnIncreaseForTheSameTargetDropsThePendingReduction() throws {
        let reduced = try StrictModeEngine.submit(.upsertSchedule(shorterOffice), to: base, now: now)
        let increased = try StrictModeEngine.submit(.upsertSchedule(longerOffice), to: reduced.policy, now: now)

        XCTAssertEqual(increased.outcome, .applied)
        XCTAssertTrue(increased.policy.pendingChanges.isEmpty)
        XCTAssertEqual(increased.policy.schedule(withId: "office"), longerOffice)
    }

    func testChangesToDifferentTargetsWaitIndependently() throws {
        let first = try StrictModeEngine.submit(.upsertSchedule(shorterOffice), to: base, now: now, makeIdentifier: { "a" })
        let second = try StrictModeEngine.submit(.setStrictMode(false), to: first.policy, now: now, makeIdentifier: { "b" })
        XCTAssertEqual(Set(second.policy.pendingChanges.map(\.id)), ["a", "b"])
    }

    func testReductionsApplyImmediatelyWithoutStrictMode() throws {
        let relaxed = Fixtures.policy([Fixtures.office, Fixtures.sleep], strictMode: false)
        let result = try StrictModeEngine.submit(.upsertSchedule(shorterOffice), to: relaxed, now: now)
        XCTAssertEqual(result.outcome, .applied)
        XCTAssertTrue(result.assessment.isReduction)
    }

    func testEverythingAppliesImmediatelyBeforeActivation() throws {
        let draft = Fixtures.policy([Fixtures.office], activated: false)
        let result = try StrictModeEngine.submit(.deleteSchedule(id: "office"), to: draft, now: now)
        XCTAssertEqual(result.outcome, .applied)
        XCTAssertTrue(result.policy.schedules.isEmpty)
    }

    func testInvalidRequestsAreRejectedAndChangeNothing() {
        var tooShort = Fixtures.office
        tooShort.windows = [ScheduleWindow(weekdayMask: 1, startMinute: 600, endMinute: 605)]
        XCTAssertThrowsError(try StrictModeEngine.submit(.upsertSchedule(tooShort), to: base, now: now)) { error in
            XCTAssertEqual(error as? PolicyValidationError, .windowTooShort(minimumMinutes: 15))
        }
        XCTAssertThrowsError(try StrictModeEngine.submit(.deleteSchedule(id: "missing"), to: base, now: now)) { error in
            XCTAssertEqual(error as? PolicyValidationError, .scheduleNotFound)
        }
    }

    // MARK: Due changes

    func testAChangeIsDueOnlyWhenBothClocksAgree() throws {
        let result = try StrictModeEngine.submit(.upsertSchedule(shorterOffice), to: base, now: now)
        guard case .scheduled(let change) = result.outcome else { return XCTFail("expected scheduled") }

        let afterCooldown = now.addingTimeInterval(day + 1)
        // Wall clock says a day passed, but no monotonic time was credited:
        // this is what moving the device clock forward looks like.
        XCTAssertFalse(StrictModeEngine.isDue(change, now: afterCooldown, creditedSeconds: 0))
        XCTAssertFalse(StrictModeEngine.isDue(change, now: afterCooldown, creditedSeconds: day / 2))
        // Monotonic time passed but the wall clock is behind.
        XCTAssertFalse(StrictModeEngine.isDue(change, now: now.addingTimeInterval(3600), creditedSeconds: day))
        // Both conditions hold.
        XCTAssertTrue(StrictModeEngine.isDue(change, now: afterCooldown, creditedSeconds: day))
        // The small tolerance for the first observation.
        XCTAssertTrue(StrictModeEngine.isDue(change, now: afterCooldown, creditedSeconds: day - 30))
        XCTAssertFalse(StrictModeEngine.isDue(change, now: afterCooldown, creditedSeconds: day - 300))
    }

    func testDueChangesAreAppliedAndOthersKeepWaiting() throws {
        let first = try StrictModeEngine.submit(.upsertSchedule(shorterOffice), to: base, now: now, makeIdentifier: { "a" })
        let laterNow = now.addingTimeInterval(day / 2)
        let second = try StrictModeEngine.submit(.setStrictMode(false), to: first.policy, now: laterNow, makeIdentifier: { "b" })

        let checkTime = now.addingTimeInterval(day + 60)
        let outcome = StrictModeEngine.applyDueChanges(
            in: second.policy,
            now: checkTime,
            credits: ["a": day + 60, "b": day / 2 + 60]
        )

        XCTAssertEqual(outcome.applied.map(\.id), ["a"])
        XCTAssertTrue(outcome.dropped.isEmpty)
        XCTAssertEqual(outcome.policy.schedule(withId: "office"), shorterOffice)
        XCTAssertEqual(outcome.policy.pendingChanges.map(\.id), ["b"])
        XCTAssertTrue(outcome.policy.strictMode)
        XCTAssertEqual(outcome.policy.version, second.policy.version + 1)
    }

    func testNothingChangesWhenNothingIsDue() throws {
        let result = try StrictModeEngine.submit(.upsertSchedule(shorterOffice), to: base, now: now, makeIdentifier: { "a" })
        let outcome = StrictModeEngine.applyDueChanges(in: result.policy, now: now.addingTimeInterval(60), credits: ["a": 60])
        XCTAssertEqual(outcome.policy, result.policy)
        XCTAssertTrue(outcome.applied.isEmpty)
    }

    func testAChangeThatNoLongerMakesSenseIsDropped() throws {
        // Queue a deletion, then remove the schedule's existence from under it.
        let queued = try StrictModeEngine.submit(.deleteSchedule(id: "office"), to: base, now: now, makeIdentifier: { "a" })
        var mutated = queued.policy
        mutated.schedules.removeAll { $0.id == "office" }

        let outcome = StrictModeEngine.applyDueChanges(in: mutated, now: now.addingTimeInterval(day + 1), credits: ["a": day])

        XCTAssertTrue(outcome.applied.isEmpty)
        XCTAssertEqual(outcome.dropped.map(\.id), ["a"])
        XCTAssertTrue(outcome.policy.pendingChanges.isEmpty)
    }

    // MARK: Cancelling

    func testCancellingAPendingChangeIsAlwaysAllowed() throws {
        let result = try StrictModeEngine.submit(.setStrictMode(false), to: base, now: now, makeIdentifier: { "a" })
        let cancelled = StrictModeEngine.cancelling(changeId: "a", in: result.policy, now: now)

        XCTAssertNotNil(cancelled)
        XCTAssertEqual(cancelled?.pendingChanges.isEmpty, true)
        XCTAssertEqual(cancelled?.strictMode, true)
        XCTAssertNil(StrictModeEngine.cancelling(changeId: "unknown", in: result.policy, now: now))
    }

    // MARK: Activation

    func testActivationTurnsADraftIntoAnEnforcedPolicy() throws {
        let draft = PolicyDocument.initial(now: now)
        let activated = try StrictModeEngine.activating(
            draft,
            schedules: [Fixtures.office, Fixtures.sleep],
            strictMode: true,
            cooldownMinutes: 1440,
            denyAppRemoval: false,
            now: now
        )

        XCTAssertEqual(activated.activatedAt, now)
        XCTAssertTrue(activated.isStrictGatingActive)
        XCTAssertEqual(activated.schedules.count, 2)
        XCTAssertEqual(activated.version, 1)
    }

    func testActivationCannotBeRepeatedToResetThePolicy() throws {
        XCTAssertThrowsError(
            try StrictModeEngine.activating(
                base,
                schedules: [Fixtures.sleep],
                strictMode: false,
                cooldownMinutes: 60,
                denyAppRemoval: false,
                now: now
            )
        ) { error in
            XCTAssertEqual(error as? StrictModeError, .alreadyActivated)
        }
    }

    func testActivationNeedsAtLeastOneValidSchedule() {
        let draft = PolicyDocument.initial(now: now)
        XCTAssertThrowsError(
            try StrictModeEngine.activating(draft, schedules: [], strictMode: true, cooldownMinutes: 1440, denyAppRemoval: false, now: now)
        ) { error in
            XCTAssertEqual(error as? PolicyValidationError, .noSchedules)
        }
        XCTAssertThrowsError(
            try StrictModeEngine.activating(draft, schedules: [Fixtures.office], strictMode: true, cooldownMinutes: 5, denyAppRemoval: false, now: now)
        ) { error in
            XCTAssertEqual(error as? PolicyValidationError, .cooldownOutOfRange(minimum: 60, maximum: 10080))
        }
    }

    // MARK: Summaries

    func testSummariesDescribeTheChangeWithoutTimes() throws {
        XCTAssertEqual(StrictModeEngine.summary(for: .deleteSchedule(id: "office"), in: base), "Delete \u{201C}Office hours\u{201D}")
        XCTAssertEqual(StrictModeEngine.summary(for: .setStrictMode(false), in: base), "Turn off strict mode")
        XCTAssertEqual(StrictModeEngine.summary(for: .setCooldownMinutes(240), in: base), "Shorten the change delay to 4 hours")
        XCTAssertEqual(StrictModeEngine.durationText(minutes: 1440), "1 day")
        XCTAssertEqual(StrictModeEngine.durationText(minutes: 4320), "3 days")
        XCTAssertEqual(StrictModeEngine.durationText(minutes: 90), "90 minutes")
    }
}
