import XCTest
@testable import ScrollVowCore

final class ProtectionReconcilerTests: XCTestCase {
    private var directory: StateDirectory!
    private var store: PolicyStore!
    private var clock: FakeClock!
    private var shields: FakeShields!
    private var journal: EventJournal!
    private var reconciler: ProtectionReconciler!

    private let main = SelectionList.mainSlot
    private let otherSlots = Set(1...PolicyLimits.maxCustomLists)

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

    private var runtime: RuntimeState {
        StateFiles.load(RuntimeState.self, from: directory.runtimeURL) ?? RuntimeState()
    }

    // MARK: Basic behaviour

    func testShieldsTheActiveSourceAndVisitsEveryStore() throws {
        try store.save(Fixtures.policy([Fixtures.office, Fixtures.sleep]))

        let outcome = reconciler.reconcile(trigger: .appForeground)

        XCTAssertEqual(outcome.appliedKinds, [.office])
        XCTAssertEqual(outcome.appliedSlots, [main])
        XCTAssertEqual(shields.applyCalls, [main])
        // Every other store is cleared on every run, so none can be forgotten.
        XCTAssertEqual(Set(shields.clearCalls), otherSlots)
        XCTAssertEqual(shields.legacyClearCount, 1)
        XCTAssertTrue(shields.isShieldApplied(forSlot: main))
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
        let evening = reconciler.reconcile(trigger: .appForeground)
        XCTAssertEqual(eventTypes, [.sessionStarted, .sessionEnded])
        XCTAssertTrue(evening.appliedKinds.isEmpty)
        XCTAssertFalse(shields.isShieldApplied(forSlot: main))

        setTime(2, 23, 30)
        let night = reconciler.reconcile(trigger: .appForeground)
        XCTAssertEqual(eventTypes, [.sessionStarted, .sessionEnded, .sessionStarted])
        XCTAssertEqual(night.appliedKinds, [.sleep])
        XCTAssertTrue(shields.isShieldApplied(forSlot: main))
    }

    // MARK: Blocked lists

    func testEachListIsShieldedInItsOwnStore() throws {
        // Office hours shield the main list; deep work, 10:00 to 12:00,
        // shields the list in slot 1.
        try store.save(Fixtures.policy([Fixtures.office, Fixtures.deepWork], lists: [Fixtures.social]))

        let outcome = reconciler.reconcile(trigger: .appForeground) // 10:00

        XCTAssertEqual(outcome.intendedSlots, [main, 1])
        XCTAssertEqual(outcome.appliedSlots, [main, 1])
        XCTAssertEqual(outcome.appliedKinds, [.office, .study])
        XCTAssertEqual(runtime.activeSlots, [main, 1])
    }

    func testOneListEndingDoesNotClearAnother() throws {
        try store.save(Fixtures.policy([Fixtures.office, Fixtures.deepWork], lists: [Fixtures.social]))
        reconciler.reconcile(trigger: .appForeground)

        setTime(2, 12) // deep work ends; office hours run until 17:00
        let outcome = reconciler.reconcile(trigger: .intervalEnd("sv.w.0600.0720"))

        XCTAssertEqual(outcome.appliedSlots, [main])
        XCTAssertTrue(shields.isShieldApplied(forSlot: main))
        XCTAssertFalse(shields.isShieldApplied(forSlot: 1))
        XCTAssertEqual(eventTypes, [.sessionStarted, .sessionStarted, .sessionEnded])
    }

    func testAnEmptyCustomListIsReportedAndTheOthersStillShield() throws {
        try store.save(Fixtures.policy([Fixtures.office, Fixtures.deepWork], lists: [Fixtures.social]))
        shields.emptySlots = [1]

        let outcome = reconciler.reconcile(trigger: .appForeground)

        XCTAssertEqual(outcome.intendedSlots, [main, 1])
        XCTAssertEqual(outcome.appliedSlots, [main])
        XCTAssertEqual(outcome.appliedKinds, [.office])
        XCTAssertEqual(outcome.issues, [.selectionEmpty])
    }

    func testAVoidedListIsNotAppliedAndIsReported() throws {
        try store.save(Fixtures.policy([Fixtures.office]))
        var state = RuntimeState()
        state.voidedSlots = [main]
        StateFiles.save(state, to: directory.runtimeURL)

        let outcome = reconciler.reconcile(trigger: .appForeground)

        XCTAssertTrue(outcome.appliedSlots.isEmpty)
        XCTAssertTrue(shields.applyCalls.isEmpty)
        XCTAssertEqual(outcome.issues, [.selectionVoided])
        XCTAssertTrue(eventTypes.isEmpty)
    }

    func testAStoreNobodyIntendsIsCleared() throws {
        // A store that is shielding although no schedule points at it, for
        // instance one that belonged to a list since deleted.
        try store.save(Fixtures.policy([Fixtures.office]))
        shields.plantShield(inSlot: 5)

        reconciler.reconcile(trigger: .appForeground)

        XCTAssertFalse(shields.isShieldApplied(forSlot: 5))
    }

    func testLegacyStoresAreClearedOnlyAfterTheNewOnesAreInPlace() throws {
        try store.save(Fixtures.policy([Fixtures.office]))
        shields.legacyShield = true

        reconciler.reconcile(trigger: .appForeground)

        XCTAssertTrue(shields.isShieldApplied(forSlot: main))
        XCTAssertFalse(shields.isLegacyShieldApplied())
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
        XCTAssertTrue(shields.isShieldApplied(forSlot: main))

        setTime(2, 16, 59, second: 30) // thirty seconds before 17:00
        let outcome = reconciler.reconcile(trigger: .intervalEnd("sv.w.0540.1020"))

        XCTAssertTrue(outcome.appliedKinds.isEmpty)
        XCTAssertFalse(shields.isShieldApplied(forSlot: main))
    }

    func testAStartCallbackOnADayWithoutThatWindowDoesNothing() throws {
        try store.save(Fixtures.policy([Fixtures.office]))
        setTime(7, 9) // Saturday 09:00: the daily activity still fires

        let outcome = reconciler.reconcile(trigger: .intervalStart("sv.w.0540.1020"))

        XCTAssertTrue(outcome.appliedKinds.isEmpty)
        XCTAssertTrue(shields.applyCalls.isEmpty)
    }

    func testOneSourceEndingDoesNotClearAnother() throws {
        // Night shift (office kind) and sleep overlap from 23:00 to 06:00, and
        // both shield the main list.
        try store.save(Fixtures.policy([nightShift, Fixtures.sleep]))
        setTime(3, 2) // Tuesday 02:00
        let both = reconciler.reconcile(trigger: .appForeground)
        XCTAssertEqual(both.appliedKinds, [.office, .sleep])

        setTime(3, 6) // the night shift ends; sleep runs until 07:00
        let outcome = reconciler.reconcile(trigger: .intervalEnd("sv.w.1320.0360"))

        XCTAssertEqual(outcome.appliedKinds, [.sleep])
        XCTAssertTrue(shields.isShieldApplied(forSlot: main))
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
        XCTAssertEqual(outcome.appliedSlots, [main])
        XCTAssertTrue(shields.isShieldApplied(forSlot: main))
        XCTAssertTrue(shields.clearCalls.isEmpty)
        XCTAssertEqual(eventTypes, [.sessionStarted, .configurationError])
        XCTAssertNotNil(runtime.lastExtensionErrorAt)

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
        XCTAssertTrue(shields.isShieldApplied(forSlot: main))
    }

    func testLosingTheRuntimeRecordAsWellStillFailsClosed() throws {
        // The policy, its backup and the record of what is shielded are all
        // gone, but a store is shielding. That is not a fresh install.
        try store.save(Fixtures.policy([Fixtures.office]))
        reconciler.reconcile(trigger: .appForeground)
        try FileManager.default.removeItem(at: directory.policyURL)
        try? FileManager.default.removeItem(at: directory.policyBackupURL)
        try FileManager.default.removeItem(at: directory.runtimeURL)
        shields.resetCallLog()

        let outcome = reconciler.reconcile(trigger: .appLaunch)

        XCTAssertTrue(outcome.failedClosed)
        XCTAssertEqual(outcome.issues, [.policyMissing])
        XCTAssertTrue(shields.isShieldApplied(forSlot: main))
        XCTAssertTrue(shields.clearCalls.isEmpty)
    }

    func testAShieldFromAnOlderVersionWithNoPolicyFailsClosed() {
        shields.legacyShield = true

        let outcome = reconciler.reconcile(trigger: .appLaunch)

        XCTAssertTrue(outcome.failedClosed)
        XCTAssertTrue(shields.isLegacyShieldApplied())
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
        shields.emptySlots = [main]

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
        XCTAssertTrue(shields.isShieldApplied(forSlot: main))
        XCTAssertTrue(eventTypes.contains(.clockSuspicious))

        // Seven real hours later it is genuinely past 17:00.
        clock.advance(7 * 3600 + 120)
        let released = reconciler.reconcile(trigger: .appForeground)
        XCTAssertTrue(released.appliedKinds.isEmpty)
        XCTAssertFalse(shields.isShieldApplied(forSlot: main))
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

        let state = runtime
        XCTAssertEqual(state.activeKinds, [.office])
        XCTAssertEqual(state.activeSlots, [main])
        XCTAssertEqual(state.lastTrigger, "app_launch")
        XCTAssertEqual(state.lastReconcileAt, clock.wall)
        XCTAssertEqual(state.protectedSince, clock.wall)
        XCTAssertFalse(state.conservativeHold)
    }

    func testTheStartOfAProtectedStretchIsKeptUntilItEnds() throws {
        try store.save(Fixtures.policy([Fixtures.office]))
        reconciler.reconcile(trigger: .appForeground)
        let began = clock.wall

        setTime(2, 13)
        reconciler.reconcile(trigger: .appForeground)
        XCTAssertEqual(runtime.protectedSince, began)

        setTime(2, 18)
        reconciler.reconcile(trigger: .appForeground)
        XCTAssertNil(runtime.protectedSince)
    }

    // MARK: Did the monitor extension keep up?

    func testABoundaryTheExtensionHandledIsNotCountedAsMissed() throws {
        try store.save(Fixtures.policy([Fixtures.office]))
        reconciler.reconcile(trigger: .appForeground) // 10:00

        setTime(2, 17)
        reconciler.reconcile(trigger: .intervalEnd("sv.w.0540.1020"))
        setTime(2, 19)
        reconciler.reconcile(trigger: .appForeground)

        XCTAssertEqual(runtime.missedBoundaries, 0)
        XCTAssertEqual(runtime.lastExtensionReconcileAt, Fixtures.date(2026, 3, 2, 17, 0, in: Fixtures.utc))
    }

    func testABoundaryNobodyHandledIsCountedOnce() throws {
        try store.save(Fixtures.policy([Fixtures.office]))
        reconciler.reconcile(trigger: .appForeground) // 10:00

        setTime(2, 19) // 17:00 passed and the extension never ran
        reconciler.reconcile(trigger: .appForeground)
        XCTAssertEqual(runtime.missedBoundaries, 1)

        // Looking again a minute later does not count the same boundary twice.
        setTime(2, 19, 1)
        reconciler.reconcile(trigger: .appForeground)
        XCTAssertEqual(runtime.missedBoundaries, 1)
    }

    func testABoundaryCallbackResetsTheCount() throws {
        try store.save(Fixtures.policy([Fixtures.office]))
        reconciler.reconcile(trigger: .appForeground)
        setTime(2, 19)
        reconciler.reconcile(trigger: .appForeground)
        XCTAssertEqual(runtime.missedBoundaries, 1)

        setTime(3, 9)
        reconciler.reconcile(trigger: .intervalStart("sv.w.0540.1020"))

        XCTAssertEqual(runtime.missedBoundaries, 0)
    }

    func testABoundaryThatHasOnlyJustPassedIsGivenTime() throws {
        try store.save(Fixtures.policy([Fixtures.office]))
        reconciler.reconcile(trigger: .appForeground) // 10:00

        setTime(2, 17, 1) // one minute after the end of office hours
        reconciler.reconcile(trigger: .appForeground)

        XCTAssertEqual(runtime.missedBoundaries, 0)
    }
}
