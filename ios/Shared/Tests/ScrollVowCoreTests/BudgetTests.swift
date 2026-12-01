import XCTest
@testable import ScrollVowCore

/// Daily usage budgets: what a reached budget shields, for how long, and that
/// it never lifts anything a schedule calls for. The rules for changing a
/// budget are in the shared vectors.
final class BudgetTests: XCTestCase {
    private var directory: StateDirectory!
    private var store: PolicyStore!
    private var clock: FakeClock!
    private var shields: FakeShields!
    private var reconciler: ProtectionReconciler!

    private let monday = Fixtures.today

    override func setUpWithError() throws {
        directory = Fixtures.temporaryDirectory()
        try directory.prepare()
        store = PolicyStore(directory: directory)
        // Monday 2 March 2026, 20:00 UTC: outside office hours and sleep.
        clock = FakeClock(wall: Fixtures.date(2026, 3, 2, 20, 0, in: Fixtures.utc))
        shields = FakeShields()
        reconciler = ProtectionReconciler(
            directory: directory,
            policyStore: store,
            clock: clock,
            shields: shields,
            journal: EventJournal(url: directory.journalURL),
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

    /// Office and sleep on the main list, and a list "Social" with a budget.
    private func policyWithBudget(minutes: Int = 30) -> PolicyDocument {
        var policy = Fixtures.policy([Fixtures.office, Fixtures.sleep], lists: [Fixtures.social])
        policy.budgets = [UsageBudget(slot: 1, minutesPerDay: minutes)]
        return policy
    }

    private func instant(_ day: Int, _ hour: Int) -> EvaluationInstant {
        EvaluationInstant(date: Fixtures.date(2026, 3, day, hour, 0, in: Fixtures.utc), timeZone: Fixtures.utc)
    }

    // MARK: The pure rules

    func testAReachedBudgetShieldsItsListForTheRestOfThatDayOnly() {
        let policy = policyWithBudget()
        let reached = [BudgetReach(slot: 1, day: monday)]

        XCTAssertEqual(
            BudgetEvaluator.activeSources(policy, reached: reached, at: instant(2, 20)),
            [ActiveSource(kind: .custom, slot: 1)]
        )
        XCTAssertEqual(BudgetEvaluator.activeSources(policy, reached: reached, at: instant(2, 23)).count, 1)
        XCTAssertTrue(BudgetEvaluator.activeSources(policy, reached: reached, at: instant(3, 0)).isEmpty)
    }

    func testAReachOnlyCountsWhileItsBudgetExistsAndProtectionIsOn() {
        let reached = [BudgetReach(slot: 1, day: monday)]
        var removed = policyWithBudget()
        removed.budgets = []
        XCTAssertTrue(BudgetEvaluator.activeSources(removed, reached: reached, at: instant(2, 20)).isEmpty)

        var inactive = policyWithBudget()
        inactive.activatedAt = nil
        XCTAssertTrue(BudgetEvaluator.activeSources(inactive, reached: reached, at: instant(2, 20)).isEmpty)
    }

    func testRecordingAReachKeepsOnlyRecentDaysAndNoDuplicates() {
        var reached = BudgetEvaluator.recording([], slot: 1, day: monday - 5)
        reached = BudgetEvaluator.recording(reached, slot: 1, day: monday)
        reached = BudgetEvaluator.recording(reached, slot: 1, day: monday)
        reached = BudgetEvaluator.recording(reached, slot: 0, day: monday)

        XCTAssertEqual(reached, [BudgetReach(slot: 0, day: monday), BudgetReach(slot: 1, day: monday)])
    }

    func testTheBudgetActivityIsNamedApartFromTheWindows() {
        let policy = policyWithBudget()
        XCTAssertEqual(ActivityPlanner.activityNames(for: policy).last, ActivityPlanner.budgetActivityName)
        XCTAssertEqual(ActivityPlanner.budgetSlot(fromEvent: ActivityPlanner.budgetEventName(slot: 3)), 3)
        XCTAssertNil(ActivityPlanner.budgetSlot(fromEvent: ActivityPlanner.budgetActivityName))
        XCTAssertNil(ActivityPlanner.budgetSlot(fromEvent: "sv.w.0900.1700"))
        XCTAssertTrue(ActivityPlanner.isOurs(ActivityPlanner.budgetActivityName))
        XCTAssertTrue(ActivityPlanner.isOurs("sv.w.0900.1700"))
        XCTAssertFalse(ActivityPlanner.isOurs("someone.else"))
    }

    // MARK: Reconciliation

    func testIOSReportingTheThresholdRaisesTheListsShield() throws {
        try store.save(policyWithBudget())
        XCTAssertFalse(reconciler.reconcile(trigger: .appForeground).appliedSlots.contains(1))

        reconciler.recordBudgetReached(slot: 1)
        let outcome = reconciler.reconcile(trigger: .budgetReached(1))

        XCTAssertEqual(outcome.appliedSlots, [1])
        XCTAssertEqual(outcome.budgetSlots, [1])
        XCTAssertTrue(shields.isShieldApplied(forSlot: 1))
        XCTAssertFalse(outcome.conservativeHold)
    }

    func testTheShieldHoldsUntilMidnightAndNoLonger() throws {
        try store.save(policyWithBudget())
        reconciler.recordBudgetReached(slot: 1)
        reconciler.reconcile(trigger: .budgetReached(1))

        // The daily activity ends at 23:59. That callback keeps the shield:
        // the day is not over.
        setTime(2, 23, 59)
        let atEnd = reconciler.reconcile(trigger: .intervalEnd(ActivityPlanner.budgetActivityName))
        XCTAssertTrue(atEnd.appliedSlots.contains(1))

        // The next day's start can arrive a moment before midnight. It still
        // lifts yesterday's budget: there is no later callback to do it.
        setTime(2, 23, 59, second: 58)
        let atStart = reconciler.reconcile(trigger: .intervalStart(ActivityPlanner.budgetActivityName))
        XCTAssertFalse(atStart.appliedSlots.contains(1))
        XCTAssertFalse(shields.isShieldApplied(forSlot: 1))
    }

    func testABudgetNeverLiftsWhatAScheduleCallsFor() throws {
        // Social is also blocked by an evening schedule from 19:00.
        var policy = policyWithBudget()
        policy.schedules.append(
            FocusSchedule(
                id: "evening",
                name: "Evening",
                kind: .custom,
                isEnabled: true,
                windows: [ScheduleWindow(weekdayMask: Fixtures.allDays, startMinute: 19 * 60, endMinute: 22 * 60)],
                selectionSlot: 1
            )
        )
        try store.save(policy)

        let outcome = reconciler.reconcile(trigger: .appForeground)
        XCTAssertEqual(outcome.appliedSlots, [1], "the schedule shields the list with no budget reached")
        XCTAssertEqual(outcome.budgetSlots, [])
    }

    func testRemovingTheBudgetLiftsAReachedOne() throws {
        try store.save(policyWithBudget())
        reconciler.recordBudgetReached(slot: 1)
        XCTAssertTrue(reconciler.reconcile(trigger: .budgetReached(1)).appliedSlots.contains(1))

        var without = policyWithBudget()
        without.budgets = []
        try store.save(without)
        XCTAssertFalse(reconciler.reconcile(trigger: .policyChanged).appliedSlots.contains(1))
    }

    // MARK: Persistence

    func testBudgetsAndReachesSurviveEncodingAndOlderFilesReadWithNone() throws {
        let policy = policyWithBudget(minutes: 45)
        let data = try SVCoding.encoder().encode(policy)
        XCTAssertEqual(try SVCoding.decoder().decode(PolicyDocument.self, from: data).budgets, policy.budgets)

        var runtime = RuntimeState()
        runtime.budgetsReached = [BudgetReach(slot: 1, day: monday)]
        runtime.registeredBudgetSignature = "1:45:abcd"
        let runtimeData = try SVCoding.encoder().encode(runtime)
        XCTAssertEqual(try SVCoding.decoder().decode(RuntimeState.self, from: runtimeData), runtime)

        let sparse = try SVCoding.decoder().decode(RuntimeState.self, from: Data("{}".utf8))
        XCTAssertTrue(sparse.budgetsReached.isEmpty)
        XCTAssertNil(sparse.registeredBudgetSignature)
    }
}
