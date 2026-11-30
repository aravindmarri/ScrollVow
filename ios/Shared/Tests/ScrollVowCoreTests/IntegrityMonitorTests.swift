import XCTest
@testable import ScrollVowCore

/// The integrity rules themselves are replayed from the shared vectors. These
/// tests cover the step before: turning what a reconciliation found into the
/// facts the rules are given.
final class IntegrityMonitorTests: XCTestCase {
    private var directory: StateDirectory!
    private var store: PolicyStore!
    private var clock: FakeClock!
    private var shields: FakeShields!
    private var reconciler: ProtectionReconciler!

    private let officeActivity = "sv.w.0540.1020"

    override func setUpWithError() throws {
        directory = Fixtures.temporaryDirectory()
        try directory.prepare()
        store = PolicyStore(directory: directory)
        // Monday 2 March 2026, 10:00 UTC: inside office hours.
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

    /// Reconciles and gathers, the way the app does.
    private func facts(
        authorization: AuthorizationFact = .approved,
        registered: Set<String>? = nil,
        storedItems: @escaping (Int) -> Int = { _ in 4 },
        pendingDue: Int = 0,
        enforcementAvailable: Bool = true
    ) -> IntegrityFacts {
        let outcome = reconciler.reconcile(trigger: .appForeground, enforcementAvailable: enforcementAvailable)
        var runtime = StateFiles.load(RuntimeState.self, from: directory.runtimeURL) ?? RuntimeState()
        // The app registers monitoring after reconciling.
        runtime.registeredPolicyVersion = outcome.policy?.version
        return IntegrityFacts.gather(
            outcome: outcome,
            runtime: runtime,
            evidence: StateFiles.load(ShieldEvidence.self, from: directory.evidenceURL),
            shields: shields,
            storedItems: storedItems,
            authorization: authorization,
            isSimulator: false,
            registeredActivities: registered ?? [officeActivity],
            pendingDue: pendingDue,
            now: clock.wall
        )
    }

    // MARK: Healthy

    func testAHealthyActiveSetup() throws {
        try store.save(Fixtures.policy([Fixtures.office]))

        let gathered = facts()
        let report = IntegrityMonitor.assess(gathered)

        XCTAssertEqual(gathered.intendedSlots, [0])
        XCTAssertEqual(gathered.slots, [SlotFact(slot: 0, referenced: true, items: 4, voided: false, shieldApplied: true)])
        XCTAssertEqual(gathered.monitoringPlanned, [officeActivity])
        XCTAssertEqual(gathered.secondsSinceWindowStart, 0)
        XCTAssertEqual(report.state, .active)
        XCTAssertTrue(report.intended)
        XCTAssertEqual(report.observed, .match)
        // Nobody has opened a blocked app, so no shield has been seen. That
        // is reported as it is, and it is not a fault.
        XCTAssertEqual(report.evidence, .never)
        XCTAssertTrue(report.findings.isEmpty)
    }

    func testAShieldSeenDuringTheWindowIsEvidence() throws {
        try store.save(Fixtures.policy([Fixtures.office]))
        _ = facts() // the window opens at 10:00
        clock.advance(600)
        ShieldEvidence.recordShown(in: directory, at: clock.wall.addingTimeInterval(-120))

        let gathered = facts()

        XCTAssertEqual(gathered.secondsSinceWindowStart, 600)
        XCTAssertEqual(gathered.secondsSinceShieldSeen, 120)
        XCTAssertEqual(IntegrityMonitor.assess(gathered).evidence, .seenThisWindow)
    }

    func testAShieldSeenBeforeTheWindowIsOlderEvidence() throws {
        try store.save(Fixtures.policy([Fixtures.office]))
        ShieldEvidence.recordShown(in: directory, at: clock.wall.addingTimeInterval(-86_400))

        let report = IntegrityMonitor.assess(facts())

        XCTAssertEqual(report.evidence, .seenEarlier)
    }

    func testEvidenceCountsEveryRequest() {
        let first = Fixtures.referenceDate
        ShieldEvidence.recordShown(in: directory, at: first)
        ShieldEvidence.recordShown(in: directory, at: first.addingTimeInterval(30))

        let evidence = StateFiles.load(ShieldEvidence.self, from: directory.evidenceURL)

        XCTAssertEqual(evidence?.shownCount, 2)
        XCTAssertEqual(evidence?.lastShownAt, first.addingTimeInterval(30))
    }

    func testOutsideEveryWindowTheStateIsScheduled() throws {
        try store.save(Fixtures.policy([Fixtures.office]))
        clock.advance(9 * 3600) // 19:00

        let gathered = facts()
        let report = IntegrityMonitor.assess(gathered)

        XCTAssertTrue(gathered.nextStartKnown)
        XCTAssertNil(gathered.secondsSinceWindowStart)
        XCTAssertEqual(report.state, .scheduled)
        XCTAssertEqual(report.evidence, .notApplicable)
    }

    func testBeforeActivationNothingIsJudged() throws {
        try store.save(Fixtures.policy([Fixtures.office], activated: false))

        let report = IntegrityMonitor.assess(facts(registered: []))

        XCTAssertEqual(report.state, .notConfigured)
        XCTAssertEqual(report.observed, .unknown)
        XCTAssertTrue(report.findings.isEmpty)
    }

    // MARK: Problems

    func testAnEmptyListInUseIsCritical() throws {
        try store.save(Fixtures.policy([Fixtures.office, Fixtures.deepWork], lists: [Fixtures.social]))
        shields.emptySlots = [1]

        let report = IntegrityMonitor.assess(
            facts(registered: [officeActivity, "sv.w.0600.0720"], storedItems: { $0 == 1 ? 0 : 4 })
        )

        XCTAssertEqual(report.state, .degraded)
        XCTAssertEqual(
            report.findings,
            [IntegrityFinding(code: .selectionEmpty, severity: .critical, action: .chooseApps, slot: 1)]
        )
    }

    func testAStoreNoListOwnsIsReported() throws {
        try store.save(Fixtures.policy([Fixtures.office]))
        _ = facts()
        // Something outside the reconciler left slot 4 shielding.
        shields.plantShield(inSlot: 4)

        let outcome = reconciler.reconcile(trigger: .appForeground, enforcementAvailable: false)
        var runtime = StateFiles.load(RuntimeState.self, from: directory.runtimeURL) ?? RuntimeState()
        runtime.registeredPolicyVersion = outcome.policy?.version
        let gathered = IntegrityFacts.gather(
            outcome: outcome,
            runtime: runtime,
            evidence: nil,
            shields: shields,
            storedItems: { _ in 4 },
            authorization: .approved,
            isSimulator: false,
            registeredActivities: [officeActivity],
            pendingDue: 0,
            now: clock.wall
        )

        XCTAssertTrue(gathered.slots.contains(SlotFact(slot: 4, referenced: false, items: 4, voided: false, shieldApplied: true)))
        XCTAssertTrue(
            IntegrityMonitor.assess(gathered).findings.contains(
                IntegrityFinding(code: .shieldUnexpected, severity: .warning, action: .reconcile, slot: 4)
            )
        )
    }

    func testMissingRegistrationsAreCritical() throws {
        try store.save(Fixtures.policy([Fixtures.office]))

        let report = IntegrityMonitor.assess(facts(registered: []))

        XCTAssertEqual(report.state, .degraded)
        XCTAssertEqual(report.observed, .mismatch)
        XCTAssertEqual(report.findings.map(\.code), [.monitoringMissing])
        XCTAssertEqual(report.findings.first?.action, .reregister)
    }

    func testRevokedAccessIsNotCalledActive() throws {
        try store.save(Fixtures.policy([Fixtures.office]))

        let report = IntegrityMonitor.assess(facts(authorization: .revoked, enforcementAvailable: false))

        XCTAssertEqual(report.state, .awaitingAuthorization)
        XCTAssertFalse(report.intended)
        XCTAssertEqual(report.observed, .unknown)
        XCTAssertEqual(report.findings.map(\.code), [.authorizationRevoked])
    }

    func testACorruptPolicyNeedsRecovery() throws {
        try store.save(Fixtures.policy([Fixtures.office]))
        _ = facts()
        try Data("garbage".utf8).write(to: directory.policyURL)

        let gathered = facts()
        let report = IntegrityMonitor.assess(gathered)

        XCTAssertEqual(gathered.policy, .corrupt)
        XCTAssertEqual(report.state, .recoveryRequired)
        XCTAssertEqual(report.findings.first?.action, .restore)
    }

    func testAnExtensionErrorIsReportedForADay() throws {
        try store.save(Fixtures.policy([Fixtures.office]))
        var runtime = RuntimeState()
        runtime.lastExtensionErrorAt = clock.wall.addingTimeInterval(-3600)
        StateFiles.save(runtime, to: directory.runtimeURL)

        XCTAssertEqual(facts().recentExtensionErrors, 1)

        clock.advance(25 * 3600)
        XCTAssertEqual(facts().recentExtensionErrors, 0)
    }

    func testWithoutSharedStorageNothingCanBeEnforced() {
        let report = IntegrityMonitor.assess(.withoutSharedStorage(authorization: .approved, isSimulator: false))

        XCTAssertEqual(report.state, .unavailable)
        XCTAssertEqual(report.findings.map(\.code), [.appGroupUnavailable])
    }
}
