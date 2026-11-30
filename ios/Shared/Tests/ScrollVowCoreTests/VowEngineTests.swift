import XCTest
@testable import ScrollVowCore

/// Vows in the parts of the engine the shared vectors do not reach: the
/// reconciler that raises and lowers shields, the cooldown on an early end,
/// settling, the calendar facts the simulator is given, and persistence.
final class VowEngineTests: XCTestCase {
    private var directory: StateDirectory!
    private var store: PolicyStore!
    private var clock: FakeClock!
    private var shields: FakeShields!
    private var reconciler: ProtectionReconciler!

    /// Monday 2 March 2026 as a day number.
    private let monday = Fixtures.today

    override func setUpWithError() throws {
        directory = Fixtures.temporaryDirectory()
        try directory.prepare()
        store = PolicyStore(directory: directory)
        clock = FakeClock(wall: Fixtures.date(2026, 3, 2, 10, 0, in: Fixtures.utc))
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

    private func setTime(_ day: Int, _ hour: Int, _ minute: Int = 0) {
        let target = Fixtures.date(2026, 3, day, hour, minute, in: Fixtures.utc)
        clock.advance(target.timeIntervalSince(clock.wall))
    }

    /// Evenings, 19:00 to 22:00 every day, on the list in `slot`.
    private func evening(vow: String?, slot: Int? = nil) -> FocusSchedule {
        FocusSchedule(
            id: "evening",
            name: "Evening",
            kind: .custom,
            isEnabled: true,
            windows: [ScheduleWindow(weekdayMask: Fixtures.allDays, startMinute: 19 * 60, endMinute: 22 * 60)],
            selectionSlot: slot,
            vowId: vow
        )
    }

    private func night(vow: String) -> FocusSchedule {
        FocusSchedule(
            id: "night",
            name: "Lights out",
            kind: .sleep,
            isEnabled: true,
            windows: [ScheduleWindow(weekdayMask: Fixtures.allDays, startMinute: 23 * 60, endMinute: 7 * 60)],
            vowId: vow
        )
    }

    private func vow(
        _ id: String = "evenings",
        mode: VowMode = .vow,
        start: Int,
        last: Int?,
        cooldown: Int = 1440,
        committed: Int? = Fixtures.today
    ) -> Vow {
        Vow(
            id: id,
            name: "Reclaim my evenings",
            motivation: "More time with the family",
            mode: mode,
            startDay: start,
            lastDay: last,
            cooldownMinutes: cooldown,
            committedOn: committed
        )
    }

    // MARK: Calendar days

    func testDayNumbersMatchTheCalendar() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Fixtures.utc
        let epoch = Date(timeIntervalSince1970: 0)
        var date = Fixtures.date(1999, 12, 25, 12, in: Fixtures.utc)
        for _ in 0..<2000 {
            let components = calendar.dateComponents([.year, .month, .day], from: date)
            let expected = calendar.dateComponents([.day], from: epoch, to: calendar.startOfDay(for: date)).day!
            XCTAssertEqual(LocalDay.number(year: components.year!, month: components.month!, day: components.day!), expected)
            date = calendar.date(byAdding: .day, value: 11, to: date)!
        }
        XCTAssertEqual(LocalDay.number(year: 2026, month: 3, day: 2), monday)
        XCTAssertEqual(LocalDay.weekday(monday), 0)
        XCTAssertEqual(LocalDay.weekday(monday + 6), 6)
        XCTAssertEqual(LocalDay.weekday(0), 3, "1 January 1970 was a Thursday")
    }

    func testTheDayOfAnInstantIsReadInItsTimeZone() {
        // 23:30 on Sunday in New York is already Monday in UTC.
        let instant = Fixtures.date(2026, 3, 1, 23, 30, in: Fixtures.newYork)
        XCTAssertEqual(LocalDay.of(EvaluationInstant(date: instant, timeZone: Fixtures.newYork)), monday - 1)
        XCTAssertEqual(LocalDay.of(EvaluationInstant(date: instant, timeZone: Fixtures.utc)), monday)
    }

    // MARK: Enforcement

    func testAVowShieldsOnlyOnTheDaysOfItsPeriod() throws {
        var policy = Fixtures.policy([evening(vow: "evenings", slot: 1)], lists: [Fixtures.social])
        policy.vows = [vow(start: monday + 1, last: monday + 3)]
        try store.save(policy)

        setTime(2, 20)
        XCTAssertEqual(reconciler.reconcile(trigger: .appForeground).appliedSlots, [], "before its first day")

        setTime(3, 20)
        XCTAssertEqual(reconciler.reconcile(trigger: .intervalStart("sv.w.1140.1320")).appliedSlots, [1])
        XCTAssertTrue(shields.isShieldApplied(forSlot: 1))

        setTime(5, 20)
        XCTAssertEqual(reconciler.reconcile(trigger: .appForeground).appliedSlots, [1], "on its last day")

        setTime(6, 20)
        XCTAssertEqual(reconciler.reconcile(trigger: .intervalStart("sv.w.1140.1320")).appliedSlots, [])
        XCTAssertFalse(shields.isShieldApplied(forSlot: 1), "the day after, its store is cleared")
    }

    func testTheLastNightOfAVowRunsToItsEnd() throws {
        var policy = Fixtures.policy([night(vow: "nights")])
        policy.vows = [vow("nights", start: monday, last: monday + 1)]
        try store.save(policy)

        // Wednesday 03:00: the window started on Tuesday, the vow's last day.
        setTime(4, 3)
        let outcome = reconciler.reconcile(trigger: .appForeground)
        XCTAssertEqual(outcome.appliedSlots, [SelectionList.mainSlot])
        XCTAssertEqual(outcome.primaryEvaluation.releaseAt, Fixtures.date(2026, 3, 4, 7, 0, in: Fixtures.utc))

        // Wednesday 23:30: no window starts on Wednesday any more.
        setTime(4, 23, 30)
        XCTAssertEqual(reconciler.reconcile(trigger: .intervalStart("sv.w.1380.0420")).appliedSlots, [])
    }

    func testADraftShieldsNothingAndIsNotRegistered() throws {
        var policy = Fixtures.policy([Fixtures.office, evening(vow: "evenings")])
        policy.vows = [vow(start: monday, last: monday + 6, committed: nil)]
        try store.save(policy)

        setTime(2, 20)
        XCTAssertEqual(reconciler.reconcile(trigger: .appForeground).appliedSlots, [])
        XCTAssertEqual(ActivityPlanner.plan(for: policy).map(\.activityName), ["sv.w.0540.1020"])
    }

    func testEndingAVowEarlyWaitsForItsCooldownThenStopsItsShields() throws {
        var policy = Fixtures.policy([evening(vow: "evenings")], strictMode: false)
        policy.vows = [vow(start: monday, last: monday + 29, cooldown: 120)]
        let now = Fixtures.date(2026, 3, 2, 20, 0, in: Fixtures.utc)

        // Strict mode is off, and the vow's own cooldown still applies.
        let result = try StrictModeEngine.submit(.endVow(id: "evenings"), to: policy, now: now, today: monday)
        guard case .scheduled(let change) = result.outcome else {
            return XCTFail("an early end must wait")
        }
        XCTAssertEqual(change.targetKey, "vow:evenings")
        XCTAssertEqual(change.requiredElapsedSeconds, 7200)
        XCTAssertEqual(change.summary, "End the vow \u{201C}Reclaim my evenings\u{201D} early")
        XCTAssertEqual(VowEngine.state(of: result.policy.vows[0], in: result.policy, today: monday), .recoveryPending)

        // Not yet: neither the wall clock nor the monotonic time is enough.
        let early = StrictModeEngine.applyDueChanges(
            in: result.policy, now: now.addingTimeInterval(3600), today: monday, credits: [change.id: 3600]
        )
        XCTAssertTrue(early.applied.isEmpty)

        let due = StrictModeEngine.applyDueChanges(
            in: result.policy, now: now.addingTimeInterval(7300), today: monday, credits: [change.id: 7300]
        )
        XCTAssertEqual(due.applied.map(\.id), [change.id])
        XCTAssertEqual(due.policy.vows[0].endedEarlyOn, monday)
        XCTAssertEqual(VowEngine.state(of: due.policy.vows[0], in: due.policy, today: monday), .interrupted)

        try store.save(due.policy)
        setTime(3, 20)
        XCTAssertEqual(reconciler.reconcile(trigger: .appForeground).appliedSlots, [])
    }

    func testAMindfulVowEndsAtOnce() throws {
        var policy = Fixtures.policy([evening(vow: "calm")])
        policy.vows = [vow("calm", mode: .mindful, start: monday, last: monday + 6, cooldown: 0)]
        let result = try StrictModeEngine.submit(
            .endVow(id: "calm"), to: policy, now: Fixtures.referenceDate, today: monday
        )
        XCTAssertEqual(result.outcome, .applied)
        XCTAssertEqual(result.policy.vows[0].endedEarlyOn, monday)
    }

    func testDeletingAVowDropsTheChangesWaitingOnItsSchedules() throws {
        var policy = Fixtures.policy([Fixtures.office, evening(vow: "evenings")])
        policy.vows = [vow(start: monday - 10, last: monday - 4)]
        policy.pendingChanges = [
            PendingChange(
                id: "waiting",
                operation: .deleteSchedule(id: "evening"),
                targetKey: "schedule:evening",
                createdAt: Fixtures.referenceDate,
                effectiveAt: Fixtures.referenceDate,
                requiredElapsedSeconds: 86_400,
                reasons: [.coverageReduced],
                summary: "Delete \u{201C}Evening\u{201D}"
            ),
        ]
        let result = try StrictModeEngine.submit(
            .deleteVow(id: "evenings"), to: policy, now: Fixtures.referenceDate, today: monday
        )
        XCTAssertEqual(result.outcome, .applied)
        XCTAssertTrue(result.policy.vows.isEmpty)
        XCTAssertEqual(result.policy.schedules.map(\.id), ["office"])
        XCTAssertTrue(result.policy.pendingChanges.isEmpty)
    }

    // MARK: Settling

    func testSettlingFreesTheRegistrationsOfAFinishedVow() throws {
        var policy = Fixtures.policy([Fixtures.office, evening(vow: "evenings")])
        policy.vows = [vow(start: monday - 10, last: monday - 2)]
        XCTAssertEqual(ActivityPlanner.plan(for: policy).count, 2)

        XCTAssertNil(VowEngine.settling(policy, today: monday - 1), "a window of the last day may still run")
        let settled = try XCTUnwrap(VowEngine.settling(policy, today: monday))
        XCTAssertEqual(settled.schedules.map(\.id), ["office"])
        XCTAssertEqual(settled.vows[0].archivedSchedules.map(\.id), ["evening"])
        XCTAssertEqual(ActivityPlanner.plan(for: settled).map(\.activityName), ["sv.w.0540.1020"])
        XCTAssertNil(VowEngine.settling(settled, today: monday), "settling twice changes nothing")
    }

    func testProgressCountsTheVowsDays() {
        let thirty = vow(start: monday, last: monday + 29)
        XCTAssertNil(VowEngine.dayNumber(of: thirty, today: monday - 1))
        XCTAssertEqual(VowEngine.dayNumber(of: thirty, today: monday), 1)
        XCTAssertEqual(VowEngine.dayNumber(of: thirty, today: monday + 11), 12)
        XCTAssertEqual(VowEngine.dayNumber(of: thirty, today: monday + 90), 30)
        XCTAssertEqual(VowEngine.length(of: thirty), 30)
        XCTAssertNil(VowEngine.length(of: vow(start: monday, last: nil)))
    }

    // MARK: Simulation

    func testSimulatedDaysCarryTheirDates() {
        let start = Fixtures.date(2026, 3, 2, 15, 0, in: Fixtures.london)
        let days = PolicySimulator.days(startingAt: start, in: Fixtures.london, count: 7)
        XCTAssertEqual(days.compactMap(\.day), Array(monday..<(monday + 7)))
        XCTAssertEqual(days.map(\.weekday), [0, 1, 2, 3, 4, 5, 6])
    }

    func testThePreviewShowsAVowStartingAndEnding() {
        var policy = Fixtures.policy([evening(vow: "evenings")])
        policy.vows = [vow(start: monday + 2, last: monday + 4)]
        let days = (0..<7).map { SimulationDay(weekday: $0, day: monday + $0) }
        let simulation = PolicySimulator.simulate(policy, days: days, changes: [])
        XCTAssertEqual(simulation.days.map(\.protectedMinutes), [0, 0, 180, 180, 180, 0, 0])
        XCTAssertEqual(simulation.notes.filter { $0.code == .vowStarts }.map(\.dayIndex), [2])
        XCTAssertEqual(simulation.notes.filter { $0.code == .vowEnds }.map(\.dayIndex), [4])
    }

    // MARK: Persistence

    func testAVowIsStoredAndReadBack() throws {
        var policy = Fixtures.policy([evening(vow: "evenings")])
        policy.vows = [vow(start: monday, last: nil)]
        try store.save(policy)
        guard case .loaded(let loaded, _) = store.load() else {
            return XCTFail("the policy should load")
        }
        XCTAssertEqual(loaded.vows, policy.vows)
        XCTAssertEqual(loaded.schedules[0].vowId, "evenings")
        XCTAssertNil(loaded.vows[0].lastDay)
    }

    func testADocumentFromBeforeVowsReadsWithNone() throws {
        let older = """
        {"schemaVersion":2,"version":4,"updatedAt":0,"activatedAt":0,"strictMode":true,"cooldownMinutes":1440,
         "denyAppRemoval":false,"schedules":[{"id":"office","name":"Office hours","kind":"office","isEnabled":true,
         "windows":[{"weekdayMask":31,"startMinute":540,"endMinute":1020}]}],"pendingChanges":[],
         "selectionCounts":{"applications":3,"categories":1,"webDomains":0},"selectionLists":[]}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let policy = try decoder.decode(PolicyDocument.self, from: Data(older.utf8))
        XCTAssertTrue(policy.vows.isEmpty)
        XCTAssertNil(policy.schedules[0].vowId)
        XCTAssertEqual(policy.enabledSchedules.map(\.id), ["office"])
    }

    // MARK: Restoring a configuration

    func testRestoringAConfigurationBringsItsVowsBackAsTheyWere() throws {
        var made = vow(start: monday, last: monday + 29)
        made.name = " Reclaim my evenings "
        let restored = try StrictModeEngine.activating(
            PolicyDocument.initial(now: Fixtures.referenceDate),
            schedules: [evening(vow: "evenings")],
            strictMode: true,
            cooldownMinutes: 1440,
            denyAppRemoval: false,
            vows: [made],
            now: Fixtures.referenceDate
        )

        XCTAssertEqual(restored.vows.count, 1)
        XCTAssertEqual(restored.vows[0].name, "Reclaim my evenings")
        XCTAssertEqual(restored.vows[0].committedOn, Fixtures.today)
        XCTAssertEqual(VowEngine.state(of: restored.vows[0], in: restored, today: monday), .active)
    }

    func testActivationRefusesAScheduleWhoseVowIsMissing() {
        XCTAssertThrowsError(
            try StrictModeEngine.activating(
                PolicyDocument.initial(now: Fixtures.referenceDate),
                schedules: [evening(vow: "evenings")],
                strictMode: true,
                cooldownMinutes: 1440,
                denyAppRemoval: false,
                now: Fixtures.referenceDate
            )
        ) { error in
            XCTAssertEqual(error as? PolicyValidationError, .unknownVow)
        }
    }
}
