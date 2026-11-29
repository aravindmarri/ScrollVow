import XCTest
@testable import ScrollVowCore

final class ProtectionReconcilerTests: XCTestCase {
    private var directory: StateDirectory!
    private var store: PolicyStore!
    private var clock: FakeClock!
    private var shields: FakeShields!
    private var journal: EventJournal!
    private var reconciler: ProtectionReconciler!

    private var nightShift: FocusSchedule {
        FocusSchedule(
            id: "shift",
            name: "Night shift",
            kind: .office,
            isEnabled: true,
            windows: [ScheduleWindow(weekdayMask: 0b000_0111, startMinute: 22 * 60, endMinute: 6 * 60)]
        )
    }

    override func setUpWithError() throws {
        directory = Fixtures.temporaryDirectory()
        try directory.prepare()
        store = PolicyStore(directory: directory)
        // Monday 2 March 2026, 10:00 UTC: inside office hours.
        clock = FakeClock(wall: Fixtures.date(2026, 3, 2, 10, 0, in: Fixtures.utc))
        shields = FakeShields()
        journal = EventJournal(url: directory.journalURL)
        reconciler = ProtectionReconciler(
            directory: directory,
            policyStore: store,
            clock: clock,
            shields: shields,
            journal: journal,
            log: DiagnosticsLog(directory: directory, process: "test")
        )
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory.root)
    }

    private func setTime(_ day: Int, _ hour: Int, _ minute: Int = 0, second: Double = 0) {
        let target = Fixtures.date(2026, 3, day, hour, minute, in: Fixtures.utc).addingTimeInterval(second)
        clock.advance(target.timeIntervalSince(clock.wall))
    }

    private var eventTypes: [ProtectionEventType] { journal.readAll().map(\.type) }

    // MARK: Basic behaviour

    func testShieldsTheActiveSourceAndNothingElse() throws {
        try store.save(Fixtures.policy([Fixtures.office, Fixtures.sleep]))

        let outcome = reconciler.reconcile(trigger: .appForeground)

        XCTAssertEqual(outcome.appliedKinds, [.office])
        XCTAssertEqual(shields.applyCalls, [.office])
        XCTAssertEqual(Set(shields.clearCalls), [.sleep, .study, .gym, .custom])
        XCTAssertTrue(shields.isShieldApplied(for: .office))
        XCTAssertFalse(outcome.failedClosed)
        XCTAssertFalse(outcome.conservativeHold)
        XCTAssertEqual(outcome.primaryEvaluation.releaseAt, Fixtures.date(2026, 3, 2, 17, 0, in: Fixtures.utc))
        XCTAssertEqual(eventTypes, [.sessionStarted])
        XCTAssertEqual(journal.readAll().first?.kind, .office)
    }

    func testAFreshInstallIsNotAnError() {
        let outcome = reconciler.reconcile(trigger: .appLaunch)
        XCTAssertFalse(outcome.failedClosed)
        XCTAssertTrue(outcome.appliedKinds.isEmpty)
        XCTAssertTrue(outcome.issues.isEmpty)
        XCTAssertTrue(eventTypes.isEmpty)
    }

    func testNothingIsShieldedBeforeActivation() throws {
        try store.save(Fixtures.policy([Fixtures.office], activated: false))
        XCTAssertTrue(reconciler.reconcile(trigger: .appForeground).appliedKinds.isEmpty)
        XCTAssertTrue(shields.applyCalls.isEmpty)
    }

    func testSessionsAreRecordedOncePerTransition() throws {
        try store.save(Fixtures.policy([Fixtures.office, Fixtures.sleep]))

        reconciler.reconcile(trigger: .appForeground)
        reconciler.reconcile(trigger: .appForeground)
        XCTAssertEqual(eventTypes, [.sessionStarted])

        setTime(2, 18)
        reconciler.reconcile(trigger: .appForeground)
        XCTAssertEqual(eventTypes, [.sessionStarted, .sessionEnded])
        XCTAssertFalse(shields.isShieldApplied(for: .office))

        setTime(2, 23, 30)
        reconciler.reconcile(trigger: .appForeground)
        XCTAssertEqual(eventTypes, [.sessionStarted, .sessionEnded, .sessionStarted])
        XCTAssertTrue(shields.isShieldApplied(for: .sleep))
    }

    // MARK: DeviceActivity callbacks

    func testAStartCallbackThatArrivesEarlyStillRaisesTheShield() throws {
        try store.save(Fixtures.policy([Fixtures.office]))
        setTime(3, 8, 59, second: 30) // Tuesday, thirty seconds before 09:00

        let outcome = reconciler.reconcile(trigger: .intervalStart("sv.w.0540.1020"))

        XCTAssertEqual(outcome.appliedKinds, [.office])
    }

    func testAnEndCallbackThatArrivesEarlyStillLowersTheShield() throws {
        try store.save(Fixtures.policy([Fixtures.office]))
        reconciler.reconcile(trigger: .appForeground)
        XCTAssertTrue(shields.isShieldApplied(for: .office))

        setTime(2, 16, 59, second: 30) // thirty seconds before 17:00
        let outcome = reconciler.reconcile(trigger: .intervalEnd("sv.w.0540.1020"))

        XCTAssertTrue(outcome.appliedKinds.isEmpty)
        XCTAssertFalse(shields.isShieldApplied(for: .office))
    }

    func testAStartCallbackOnADayWithoutThatWindowDoesNothing() throws {
        try store.save(Fixtures.policy([Fixtures.office]))
        setTime(7, 9) // Saturday 09:00: the daily activity still fires

        let outcome = reconciler.reconcile(trigger: .intervalStart("sv.w.0540.1020"))

        XCTAssertTrue(outcome.appliedKinds.isEmpty)
        XCTAssertTrue(shields.applyCalls.isEmpty)
    }

    func testOneSourceEndingDoesNotClearAnother() throws {
        // Night shift (office kind) and sleep overlap from 23:00 to 06:00.
        try store.save(Fixtures.policy([nightShift, Fixtures.sleep]))
        setTime(3, 2) // Tuesday 02:00
        reconciler.reconcile(trigger: .appForeground)
        XCTAssertTrue(shields.isShieldApplied(for: .office))
        XCTAssertTrue(shields.isShieldApplied(for: .sleep))

        setTime(3, 6) // the night shift ends; sleep runs until 07:00
        let outcome = reconciler.reconcile(trigger: .intervalEnd("sv.w.1320.0360"))

        XCTAssertEqual(outcome.appliedKinds, [.sleep])
        XCTAssertFalse(shields.isShieldApplied(for: .office))
        XCTAssertTrue(shields.isShieldApplied(for: .sleep))
    }

    func testStoppingMonitoringMidWindowDoesNotLowerTheShield() throws {
        // Re-registering schedules makes iOS deliver intervalDidEnd for an
        // ongoing interval. The policy still says "active", so nothing changes.
        try store.save(Fixtures.policy([Fixtures.office]))
        reconciler.reconcile(trigger: .appForeground)

        let outcome = reconciler.reconcile(trigger: .intervalEnd("sv.w.0540.1020"))

        XCTAssertEqual(outcome.appliedKinds, [.office])
        XCTAssertEqual(eventTypes, [.sessionStarted])
    }

    // MARK: Failure handling

    func testACorruptPolicyLeavesShieldsExactlyAsTheyAre() throws {
        try store.save(Fixtures.policy([Fixtures.office]))
        reconciler.reconcile(trigger: .appForeground)
        shields.resetCallLog()

        try Data("garbage".utf8).write(to: directory.policyURL)
        setTime(2, 18) // office hours are over, but we cannot know that
        let outcome = reconciler.reconcile(trigger: .intervalEnd("sv.w.0540.1020"))

        XCTAssertTrue(outcome.failedClosed)
        XCTAssertEqual(outcome.issues, [.policyCorrupt])
        XCTAssertNil(outcome.policy)
        XCTAssertTrue(shields.isShieldApplied(for: .office))
        XCTAssertTrue(shields.clearCalls.isEmpty)
        XCTAssertEqual(eventTypes, [.sessionStarted, .configurationError])

        // The error is journaled once, not on every callback.
        reconciler.reconcile(trigger: .appForeground)
        XCTAssertEqual(eventTypes, [.sessionStarted, .configurationError])
    }

    func testAMissingPolicyWhileShieldsAreUpFailsClosed() throws {
        try store.save(Fixtures.policy([Fixtures.office]))
        reconciler.reconcile(trigger: .appForeground)
        try FileManager.default.removeItem(at: directory.policyURL)

        let outcome = reconciler.reconcile(trigger: .appForeground)

        XCTAssertTrue(outcome.failedClosed)
        XCTAssertEqual(outcome.issues, [.policyMissing])
        XCTAssertTrue(shields.isShieldApplied(for: .office))
    }

    func testRecoveryFromTheBackupIsReportedAndEnforced() throws {
        var first = Fixtures.policy([Fixtures.office])
        first.version = 1
        var second = first
        second.version = 2
        try store.save(first)
        try store.save(second)
        try Data("garbage".utf8).write(to: directory.policyURL)

        let outcome = reconciler.reconcile(trigger: .appForeground)

        XCTAssertFalse(outcome.failedClosed)
        XCTAssertEqual(outcome.issues, [.policyRecoveredFromBackup])
        XCTAssertEqual(outcome.appliedKinds, [.office])
    }

    func testAnEmptySelectionIsReportedAndNoSessionIsClaimed() throws {
        try store.save(Fixtures.policy([Fixtures.office]))
        shields.hasSelection = false

        let outcome = reconciler.reconcile(trigger: .appForeground)

        XCTAssertEqual(outcome.intendedKinds, [.office])
        XCTAssertTrue(outcome.appliedKinds.isEmpty)
        XCTAssertEqual(outcome.issues, [.selectionEmpty])
        XCTAssertTrue(eventTypes.isEmpty)
    }

    func testWithoutAuthorizationNoStoreIsTouchedAndTheSessionEnds() throws {
        try store.save(Fixtures.policy([Fixtures.office]))
        reconciler.reconcile(trigger: .appForeground)
        shields.resetCallLog()

        let outcome = reconciler.reconcile(trigger: .appForeground, enforcementAvailable: false)

        XCTAssertEqual(outcome.intendedKinds, [.office])
        XCTAssertTrue(outcome.appliedKinds.isEmpty)
        XCTAssertTrue(shields.applyCalls.isEmpty)
        XCTAssertTrue(shields.clearCalls.isEmpty)
        XCTAssertEqual(eventTypes, [.sessionStarted, .sessionEnded])
    }

    // MARK: Clock and time-zone caution

    func testMovingTheClockOutOfTheWindowDoesNotLowerTheShield() throws {
        try store.save(Fixtures.policy([Fixtures.office]))
        reconciler.reconcile(trigger: .appForeground)

        clock.tamper(by: 9 * 3600) // 10:00 -> 19:00, outside office hours
        let held = reconciler.reconcile(trigger: .intervalEnd("sv.w.0540.1020"))

        XCTAssertEqual(held.appliedKinds, [.office])
        XCTAssertTrue(held.conservativeHold)
        XCTAssertTrue(held.issues.contains(.clockSuspicious))
        XCTAssertTrue(shields.isShieldApplied(for: .office))
        XCTAssertTrue(eventTypes.contains(.clockSuspicious))

        // Seven real hours later it is genuinely past 17:00.
        clock.advance(7 * 3600 + 120)
        let released = reconciler.reconcile(trigger: .appForeground)
        XCTAssertTrue(released.appliedKinds.isEmpty)
        XCTAssertFalse(shields.isShieldApplied(for: .office))
    }

    func testChangingTheTimeZoneDoesNotLowerTheShield() throws {
        try store.save(Fixtures.policy([Fixtures.office]))
        reconciler.reconcile(trigger: .appForeground) // 10:00 UTC

        clock.timeZone = Fixtures.newYork // 05:00 local: before office hours
        let held = reconciler.reconcile(trigger: .appForeground)

        XCTAssertEqual(held.appliedKinds, [.office])
        XCTAssertTrue(held.conservativeHold)
        XCTAssertTrue(held.issues.contains(.timeZoneGrace))
    }

    // MARK: Hardening and bookkeeping

    func testTheRemovalGuardFollowsActiveProtection() throws {
        var policy = Fixtures.policy([Fixtures.office])
        policy.denyAppRemoval = true
        try store.save(policy)

        reconciler.reconcile(trigger: .appForeground)
        XCTAssertTrue(shields.removalGuard)

        setTime(2, 18)
        reconciler.reconcile(trigger: .appForeground)
        XCTAssertFalse(shields.removalGuard)
    }

    func testTheRemovalGuardStaysOffUnlessOptedIn() throws {
        try store.save(Fixtures.policy([Fixtures.office]))
        reconciler.reconcile(trigger: .appForeground)
        XCTAssertFalse(shields.removalGuard)
    }

    func testPendingChangesAreCreditedAcrossReconciliations() throws {
        let submitted = try StrictModeEngine.submit(
            .setStrictMode(false),
            to: Fixtures.policy([Fixtures.office]),
            now: clock.wall,
            makeIdentifier: { "change" }
        )
        try store.save(submitted.policy)

        reconciler.reconcile(trigger: .policyChanged)
        clock.advance(3 * 3600)
        reconciler.reconcile(trigger: .intervalEnd("sv.w.0540.1020"))
        clock.advance(2 * 3600)
        reconciler.reconcile(trigger: .appForeground)

        let ledger = try XCTUnwrap(StateFiles.load(TimeLedger.self, from: directory.ledgerURL))
        XCTAssertEqual(ledger.pendingCredits["change"] ?? -1, 5 * 3600, accuracy: 0.001)
    }

    func testRuntimeStateRecordsTheLastReconciliation() throws {
        try store.save(Fixtures.policy([Fixtures.office]))
        reconciler.reconcile(trigger: .appLaunch)

        let runtime = try XCTUnwrap(StateFiles.load(RuntimeState.self, from: directory.runtimeURL))
        XCTAssertEqual(runtime.activeKinds, [.office])
        XCTAssertEqual(runtime.lastTrigger, "app_launch")
        XCTAssertEqual(runtime.lastReconcileAt, clock.wall)
        XCTAssertFalse(runtime.conservativeHold)
    }
}
