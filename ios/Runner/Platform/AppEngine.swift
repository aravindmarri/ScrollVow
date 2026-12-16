import FamilyControls
import Foundation
import UIKit
import WidgetKit

// MARK: - Result types

/// Times and counts behind the integrity report, for display.
struct StatusEvidence {
    var lastShieldSeenAt: Date?
    var shieldsSeenCount: Int
    var protectedSince: Date?
    var lastExtensionReconcileAt: Date?
    var missedBoundaries: Int
}

struct EngineStatus {
    enum State {
        case active
        case scheduled
        case inactive
        case authorizationRequired
        case degraded
        case configurationError
    }

    var state: State
    var activeKinds: [ScheduleKind]
    var activeScheduleNames: [String]
    var releaseAt: Date?
    var isContinuous: Bool
    var nextStartAt: Date?
    var nextScheduleName: String?
    var nextKind: ScheduleKind?
    var issues: [String]
    var conservativeHold: Bool
    /// The app's own stores and registrations read back as the plan intends.
    /// This is not evidence that iOS is shielding anything.
    var shieldsVerified: Bool
    var policyVersion: Int
    var strictMode: Bool
    var selection: SelectionCounts
    var pendingChangeCount: Int
    var evaluatedAt: Date
    var integrity: IntegrityReport
    var evidence: StatusEvidence
    /// Lists shielded today because their daily budget was reached.
    var budgetSlots: [Int] = []
}

/// The policy as the UI should see it, together with how it was loaded.
struct PolicyView {
    var policy: PolicyDocument
    var isReadable: Bool
    var loadIssue: String?
    /// Monotonic seconds credited to each pending change.
    var credits: [String: Double]
    var now: Date
    /// The calendar day vow decisions are made on. Usually the day `now`
    /// falls on; earlier while the clock looks tampered with. See
    /// `ConservativeClock.decisionDay`.
    var today: Int
}

enum ChangeOutcome {
    case applied
    case scheduled(PendingChange)
    case rejected(code: String, message: String)
    case pinRequired
    case pinInvalid(attemptsBeforeLockout: Int)
    case pinLockedOut(seconds: Double)
    case unauthorized(message: String)
    /// A VowKey must be shown before this change.
    case vowKeyRequired
}

struct ChangeResult {
    var outcome: ChangeOutcome
    var assessment: ChangeAssessment?
    var policy: PolicyView
    var monitoring: MonitoringReport?
}

// MARK: - Engine

/// The app-side owner of the protection engine.
///
/// Everything the Flutter UI can ask for arrives here through
/// `ProtectionBridge`. This class is the only writer of the policy document,
/// and every write goes through `StrictModeEngine`; there is no method that
/// simply clears shields or overwrites the policy.
///
/// Writing rule: a method that changes the policy does all of its waiting
/// first (authorization, the PIN check, Apple's picker) and only then reads
/// the policy, decides and saves, with nothing awaited in between. Everything
/// here runs on the main actor, so a read-decide-save with no suspension
/// point cannot be interleaved with another one, and no change can be built
/// on a copy of the policy that somebody else has replaced in the meantime.
@MainActor
final class AppEngine {
    static let shared = AppEngine()

    let context: EnforcementContext?
    let authorization = AuthorizationService()
    let monitoring = MonitoringScheduler()
    let notifications = NotificationService()
    let pinVault: PinVault
    let vowKeys: VowKeyService
    let picker = ActivityPickerPresenter()
    private(set) lazy var ai = AIService(isEnabledByUser: { [weak self] in
        self?.settings.aiEnabled ?? false
    })

    private init() {
        context = EnforcementContext.make(process: "app")
        let bundleIdentifier = Bundle.main.bundleIdentifier ?? "scrollvow"
        pinVault = PinVault(
            store: KeychainStore(service: bundleIdentifier + ".accountability"),
            clock: DeviceClock()
        )
        vowKeys = VowKeyService(store: KeychainStore(service: bundleIdentifier + ".vowkey"))

        if let context {
            // Keychain items outlive an uninstall. A fresh install must not
            // inherit a PIN from a previous one.
            let marker = context.directory.root.appendingPathComponent("installed.marker")
            if !FileManager.default.fileExists(atPath: marker.path) {
                pinVault.removePin()
                vowKeys.forgetAll()
                try? Data().write(to: marker, options: StateDirectory.writeOptions)
            }
        }
    }

    // MARK: Shared state helpers

    var settings: NativeSettings {
        guard let context else { return NativeSettings() }
        return StateFiles.load(NativeSettings.self, from: context.directory.settingsURL) ?? NativeSettings()
    }

    func updateSettings(_ mutate: (inout NativeSettings) -> Void) {
        guard let context else { return }
        var current = settings
        mutate(&current)
        StateFiles.save(current, to: context.directory.settingsURL)
    }

    var runtime: RuntimeState {
        guard let context else { return RuntimeState() }
        return StateFiles.load(RuntimeState.self, from: context.directory.runtimeURL) ?? RuntimeState()
    }

    /// Read-modify-write of the shared runtime state under the cross-process
    /// lock. `mutate` may append to the journal; it must not take the lock.
    func updateRuntime(_ mutate: (inout RuntimeState, EventJournal) -> Void) {
        guard let context else { return }
        context.lock.withLock {
            var current = StateFiles.load(RuntimeState.self, from: context.directory.runtimeURL) ?? RuntimeState()
            mutate(&current, context.journal)
            StateFiles.save(current, to: context.directory.runtimeURL)
        }
    }

    func record(_ type: ProtectionEventType, kind: ScheduleKind? = nil, detail: String? = nil) {
        guard let context else { return }
        context.lock.withLock {
            context.journal.append(ProtectionEvent(type: type, at: Date(), kind: kind, detail: detail))
        }
    }

    func log(_ level: DiagnosticLevel, _ category: String, _ message: String) {
        context?.log.log(level, category, message)
    }

    /// Adds an entry to the local change history.
    func recordChange(_ record: ChangeRecord) {
        guard let context else { return }
        let saved = context.lock.withLock {
            var history = StateFiles.load(ChangeHistory.self, from: context.directory.historyURL) ?? ChangeHistory()
            history.append(record)
            return StateFiles.save(history, to: context.directory.historyURL)
        }
        if !saved {
            log(.error, "history", "could not save the change history")
        }
    }

    /// The change history, newest first.
    func changeHistory() -> [ChangeRecord] {
        guard let context else { return [] }
        return (StateFiles.load(ChangeHistory.self, from: context.directory.historyURL) ?? ChangeHistory()).newestFirst
    }

    // MARK: Policy access

    /// The calendar day vow decisions are made on at `now`: the device's day,
    /// unless the clock looks tampered with or the time zone has just
    /// changed, when it is the earliest day a believable reading gives.
    static func decisionDay(at now: Date, ledger: TimeLedger?) -> Int {
        var reading = DeviceClock().read()
        reading.wall = now
        return ConservativeClock.decisionDay(reading, ledger: ledger ?? TimeLedger())
    }

    func policyView() -> PolicyView {
        let now = Date()
        guard let context else {
            let today = AppEngine.decisionDay(at: now, ledger: nil)
            return PolicyView(
                policy: .initial(now: now),
                isReadable: false,
                loadIssue: "app_group_unavailable",
                credits: [:],
                now: now,
                today: today
            )
        }
        let ledger = StateFiles.load(TimeLedger.self, from: context.directory.ledgerURL)
        let credits = ledger?.pendingCredits ?? [:]
        let today = AppEngine.decisionDay(at: now, ledger: ledger)

        switch context.policyStore.load() {
        case .loaded(let policy, let recoveredFromBackup):
            return PolicyView(
                policy: policy,
                isReadable: true,
                loadIssue: recoveredFromBackup ? ProtectionIssue.policyRecoveredFromBackup.rawValue : nil,
                credits: credits,
                now: now,
                today: today
            )
        case .missing:
            // A missing file is normal on a fresh install, but not while
            // something is shielded.
            let unexpected = !runtime.activeKinds.isEmpty || context.shields.isAnyShieldApplied()
            return PolicyView(
                policy: .initial(now: now),
                isReadable: !unexpected,
                loadIssue: unexpected ? ProtectionIssue.policyMissing.rawValue : nil,
                credits: credits,
                now: now,
                today: today
            )
        case .corrupt(let reason):
            return PolicyView(
                policy: .initial(now: now),
                isReadable: false,
                loadIssue: reason,
                credits: credits,
                now: now,
                today: today
            )
        }
    }

    /// Saves the policy with the counts of every list brought up to date.
    /// Throws when the file cannot be written; nothing is swallowed.
    func save(_ policy: PolicyDocument) throws -> PolicyDocument {
        guard let context else { throw CocoaError(.fileNoSuchFile) }
        var updated = policy
        updated.selectionCounts = context.selectionStore.counts(slot: SelectionList.mainSlot)
        for index in updated.selectionLists.indices {
            let slot = updated.selectionLists[index].slot
            updated.selectionLists[index].counts = context.selectionStore.counts(slot: slot)
        }
        try context.policyStore.save(updated)
        // Widgets read the policy; let them read the new one.
        WidgetCenter.shared.reloadAllTimelines()
        return updated
    }

    /// What is known about which lists contain which. See `ListRelations`.
    func listRelations(for policy: PolicyDocument) -> ListRelations {
        guard let context else { return .none }
        let slots = [SelectionList.mainSlot] + policy.selectionLists.map(\.slot)
        return context.selectionStore.relations(among: slots)
    }

    // MARK: Authorization

    func refreshAuthorization(userInitiated: Bool) async -> AuthorizationService.Status {
        let previouslyApproved = runtime.everAuthorized
        let status = userInitiated
            ? await authorization.request(previouslyApproved: previouslyApproved)
            : await authorization.currentStatus(previouslyApproved: previouslyApproved)
        recordAuthorization(status)
        return status
    }

    private func recordAuthorization(_ status: AuthorizationService.Status) {
        guard let context else { return }
        let storedSlots = context.selectionStore.slotsWithSelection(among: Array(SelectionList.allSlots))
        var changed = false

        updateRuntime { runtime, journal in
            let wasApproved = runtime.authorizationApproved
            if status.isApproved {
                if !wasApproved && runtime.everAuthorized {
                    journal.append(ProtectionEvent(type: .authorizationRestored, at: Date()))
                    changed = true
                }
                runtime.everAuthorized = true
            } else if wasApproved {
                journal.append(ProtectionEvent(type: .authorizationLost, at: Date()))
                // Apple voids every token the picker handed out before access
                // was revoked, so no stored list can shield until it has been
                // chosen again.
                runtime.voidedSlots = Array(Set(runtime.voidedSlots).union(storedSlots)).sorted()
                changed = true
            }
            runtime.authorizationApproved = status.isApproved
        }

        if changed {
            log(.notice, "authorization", status.isApproved ? "access restored" : "access lost")
        }
    }

    // MARK: Reconciliation

    /// Applies due changes, re-evaluates the policy, brings shields and
    /// monitoring in line with it and reports what is actually true.
    func reconcile(_ trigger: ReconcileTrigger) async -> EngineStatus {
        let status = await refreshAuthorization(userInitiated: false)
        return await reconcile(trigger, authorization: status)
    }

    func reconcile(
        _ trigger: ReconcileTrigger,
        authorization status: AuthorizationService.Status
    ) async -> EngineStatus {
        guard let context else {
            return unavailableStatus(authorization: status)
        }

        // Nothing is awaited from here until the due changes are saved.
        var outcome = context.reconciler.reconcile(trigger: trigger, enforcementAvailable: status.isApproved)
        if let policy = outcome.policy {
            var changed = false
            if !policy.pendingChanges.isEmpty {
                changed = applyDueChanges(in: policy, now: outcome.evaluatedAt)
            }
            if settleFinishedVows() {
                changed = true
            }
            if changed {
                outcome = context.reconciler.reconcile(trigger: .policyChanged, enforcementAvailable: status.isApproved)
            }
        }

        if let policy = outcome.policy, status.isApproved {
            ensureMonitoring(for: policy, force: false)
        }
        let result = makeStatus(outcome: outcome, authorization: status)
        if let policy = outcome.policy {
            await notifications.syncPendingChangeNotifications(for: policy, now: Date())
        }
        await LiveActivityController.sync(policy: status.isApproved ? outcome.policy : nil)
        return result
    }

    /// Returns true when the policy changed.
    private func applyDueChanges(in policy: PolicyDocument, now: Date) -> Bool {
        guard let context else { return false }
        let ledger = StateFiles.load(TimeLedger.self, from: context.directory.ledgerURL)
        let due = StrictModeEngine.applyDueChanges(
            in: policy,
            now: now,
            today: AppEngine.decisionDay(at: now, ledger: ledger),
            credits: ledger?.pendingCredits ?? [:]
        )
        guard !due.applied.isEmpty || !due.dropped.isEmpty else { return false }

        // Side effects are idempotent, so they are safe to repeat if the save
        // below fails and the change is found due again next time.
        for change in due.applied {
            performSideEffects(of: change.operation)
        }
        do {
            _ = try save(due.policy)
        } catch {
            log(.error, "policy", "could not save after applying due changes")
            return false
        }
        for change in due.applied {
            record(.pendingApplied, detail: change.targetKey.components(separatedBy: ":").first)
            recordChange(.resolved(change, as: .appliedAfterWait, at: now))
        }
        for change in due.dropped {
            recordChange(.resolved(change, as: .dropped, at: now))
        }
        log(.notice, "policy", "applied \(due.applied.count) due changes, dropped \(due.dropped.count)")
        return true
    }

    /// Files away the schedules of vows that can no longer shield anything.
    /// Returns true when the policy changed. Nothing that is enforced changes:
    /// see `VowEngine.settling`.
    private func settleFinishedVows() -> Bool {
        // Read again: due changes may have just been saved.
        let view = policyView()
        guard view.isReadable, let settled = VowEngine.settling(view.policy, today: view.today) else { return false }
        do {
            _ = try save(StrictModeEngine.stamped(settled, now: view.now))
        } catch {
            log(.error, "policy", "could not save after settling finished vows")
            return false
        }
        log(.notice, "policy", "settled finished vows")
        return true
    }

    /// Effects of an operation that live outside the policy document.
    func performSideEffects(of operation: PolicyOperation) {
        guard let context else { return }
        switch operation.kind {
        case .replaceSelection:
            context.selectionStore.promote(slot: operation.listSlot, .pending)
        case .removeAccountabilityPin:
            pinVault.removePin()
        case .deleteSelectionList:
            if let slot = operation.intValue {
                // The tokens go with the list. Its shield store is cleared by
                // the next reconciliation, which visits every store.
                context.selectionStore.removeAll(slot: slot)
                updateRuntime { runtime, _ in runtime.voidedSlots.removeAll { $0 == slot } }
            }
        case .upsertSchedule, .deleteSchedule, .setStrictMode, .setCooldownMinutes, .setDenyAppRemoval,
             .upsertSelectionList, .upsertVow, .commitVow, .endVow, .deleteVow, .upsertBudget, .deleteBudget:
            break
        }
    }

    // MARK: Monitoring

    /// Makes sure DeviceActivity is monitoring exactly what the policy needs.
    @discardableResult
    func ensureMonitoring(for policy: PolicyDocument, force: Bool) -> MonitoringReport? {
        guard policy.isActivated else {
            monitoring.stopAll()
            return nil
        }

        let plan = ActivityPlanner.plan(for: policy)
        let budgets = budgetRegistrations(for: policy)
        let signature = MonitoringScheduler.signature(of: budgets)
        let current = runtime
        let upToDate = current.registeredPolicyVersion == policy.version
            && current.monitoring?.isHealthy == true
            && monitoring.registeredActivityNames() == Set(ActivityPlanner.activityNames(for: policy))
            && (budgets.isEmpty || current.registeredBudgetSignature == signature)
        if upToDate && !force {
            return current.monitoring
        }

        let report = monitoring.register(
            plan,
            budgets: budgets,
            registeredBudgetSignature: current.registeredBudgetSignature,
            now: Date()
        )
        let budgetFailed = report.failures.contains { $0.activityName == ActivityPlanner.budgetActivityName }
        updateRuntime { runtime, journal in
            runtime.monitoring = report
            runtime.registeredPolicyVersion = policy.version
            runtime.registeredBudgetSignature = budgets.isEmpty || budgetFailed ? nil : signature
            if !report.isHealthy {
                journal.append(
                    ProtectionEvent(type: .monitoringFailed, at: Date(), detail: report.failures.first?.code)
                )
            }
        }
        if report.isHealthy {
            log(.info, "monitoring", "registered \(report.registered) activities")
        } else {
            log(.error, "monitoring", "registered \(report.registered) of \(report.requested) activities")
        }
        return report
    }

    /// The budgets with what iOS needs to watch them. A list that has been
    /// voided or emptied keeps its budget but gets no event.
    private func budgetRegistrations(for policy: PolicyDocument) -> [BudgetRegistration] {
        guard let context else { return [] }
        let voided = Set(runtime.voidedSlots)
        return policy.budgets.map { budget in
            let selection = voided.contains(budget.slot) ? nil : context.selectionStore.load(slot: budget.slot)
            let usable = selection.flatMap { SelectionStore.isEmpty($0) ? nil : $0 }
            return BudgetRegistration(
                slot: budget.slot,
                minutesPerDay: budget.minutesPerDay,
                selection: usable,
                fingerprint: usable == nil ? nil : context.selectionStore.fingerprint(slot: budget.slot)
            )
        }
    }

    // MARK: Status

    private static func fact(for status: AuthorizationService.Status) -> AuthorizationFact {
        switch status.state {
        case .approved: return .approved
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .revoked: return .revoked
        case .restricted: return .restricted
        case .unavailable: return .unavailable
        case .missingEntitlement: return .missingEntitlement
        case .unsupportedEnvironment: return .unsupportedEnvironment
        }
    }

    private static func state(for report: IntegrityReport) -> EngineStatus.State {
        switch report.state {
        case .active: return .active
        case .scheduled: return .scheduled
        case .idle, .notConfigured: return .inactive
        case .awaitingAuthorization: return .authorizationRequired
        case .degraded, .unavailable: return .degraded
        case .recoveryRequired: return .configurationError
        }
    }

    /// The status when the App Group container cannot be reached at all.
    func unavailableStatus(authorization status: AuthorizationService.Status) -> EngineStatus {
        let report = IntegrityMonitor.assess(
            .withoutSharedStorage(
                authorization: AppEngine.fact(for: status),
                isSimulator: AuthorizationService.isSimulator
            )
        )
        return EngineStatus(
            state: .configurationError,
            activeKinds: [],
            activeScheduleNames: [],
            releaseAt: nil,
            isContinuous: false,
            nextStartAt: nil,
            nextScheduleName: nil,
            nextKind: nil,
            issues: report.findings.map(\.code.rawValue),
            conservativeHold: false,
            shieldsVerified: false,
            policyVersion: 0,
            strictMode: false,
            selection: .empty,
            pendingChangeCount: 0,
            evaluatedAt: Date(),
            integrity: report,
            evidence: StatusEvidence(
                lastShieldSeenAt: nil,
                shieldsSeenCount: 0,
                protectedSince: nil,
                lastExtensionReconcileAt: nil,
                missedBoundaries: 0
            )
        )
    }

    /// Builds the status the interface shows.
    ///
    /// Every judgement comes from `IntegrityMonitor`, which is a pure function
    /// with its own tests. This method only collects the facts it is given:
    /// what the reconciliation found, what the stores and DeviceActivity read
    /// back, and what the shield extension has recorded.
    private func makeStatus(
        outcome: ReconcileOutcome,
        authorization status: AuthorizationService.Status
    ) -> EngineStatus {
        guard let context else { return unavailableStatus(authorization: status) }

        let current = runtime
        let shieldEvidence = StateFiles.load(ShieldEvidence.self, from: context.directory.evidenceURL)

        var pendingDue = 0
        if let policy = outcome.policy {
            let credits = StateFiles.load(TimeLedger.self, from: context.directory.ledgerURL)?.pendingCredits ?? [:]
            pendingDue = policy.pendingChanges.filter {
                StrictModeEngine.isDue($0, now: outcome.evaluatedAt, creditedSeconds: credits[$0.id] ?? 0)
            }.count
        }

        let facts = IntegrityFacts.gather(
            outcome: outcome,
            runtime: current,
            evidence: shieldEvidence,
            shields: context.shields,
            storedItems: { context.selectionStore.counts(slot: $0).total },
            authorization: AppEngine.fact(for: status),
            isSimulator: AuthorizationService.isSimulator,
            registeredActivities: monitoring.registeredActivityNames(),
            pendingDue: pendingDue,
            now: outcome.evaluatedAt
        )
        let report = IntegrityMonitor.assess(facts)

        let evaluation = outcome.primaryEvaluation
        return EngineStatus(
            state: AppEngine.state(for: report),
            activeKinds: ScheduleKind.allCases.filter { outcome.appliedKinds.contains($0) },
            activeScheduleNames: evaluation.activeScheduleNames,
            releaseAt: evaluation.releaseAt,
            isContinuous: evaluation.isContinuous,
            nextStartAt: evaluation.nextStartAt,
            nextScheduleName: evaluation.nextScheduleName,
            nextKind: evaluation.nextKind,
            issues: report.findings.map(\.code.rawValue),
            conservativeHold: outcome.conservativeHold,
            shieldsVerified: report.observed == .match,
            policyVersion: outcome.policy?.version ?? 0,
            strictMode: outcome.policy?.strictMode ?? false,
            selection: context.selectionStore.counts(slot: SelectionList.mainSlot),
            pendingChangeCount: outcome.policy?.pendingChanges.count ?? 0,
            evaluatedAt: outcome.evaluatedAt,
            integrity: report,
            evidence: StatusEvidence(
                lastShieldSeenAt: shieldEvidence?.lastShownAt,
                shieldsSeenCount: shieldEvidence?.shownCount ?? 0,
                protectedSince: outcome.appliedSlots.isEmpty ? nil : current.protectedSince,
                lastExtensionReconcileAt: current.lastExtensionReconcileAt,
                missedBoundaries: current.missedBoundaries
            ),
            budgetSlots: outcome.budgetSlots.intersection(outcome.appliedSlots).sorted()
        )
    }

    // MARK: Simulation

    /// What the policy is expected to do over the coming days. A preview of
    /// the rules, not a report of what the device is doing.
    ///
    /// - Parameter draftSchedules: when given, simulated in place of the
    ///   schedules in force and without the pending changes, for previewing
    ///   an edit before it is submitted.
    func simulate(draftSchedules: [FocusSchedule]?, dayCount: Int) -> (simulation: Simulation, start: Date, summaries: [String: String]) {
        let view = policyView()
        let timeZone = TimeZone.current
        let count = min(max(dayCount, 1), 14)
        let days = PolicySimulator.days(startingAt: view.now, in: timeZone, count: count)
        let start = WeekClock.calendar(in: timeZone).startOfDay(for: view.now)

        var policy = view.policy
        var changes: [SimulationChange] = []
        var summaries: [String: String] = [:]
        if let draftSchedules {
            policy.schedules = draftSchedules
        } else {
            for change in policy.pendingChanges {
                guard let position = PolicySimulator.position(
                    of: change.effectiveAt,
                    startingAt: view.now,
                    in: timeZone,
                    dayCount: days.count
                ) else { continue }
                let touchesPolicy = change.operation.kind != .replaceSelection
                    && change.operation.kind != .removeAccountabilityPin
                changes.append(
                    SimulationChange(
                        id: change.id,
                        dayIndex: position.dayIndex,
                        minuteOfDay: position.minuteOfDay,
                        operation: touchesPolicy ? change.operation : nil
                    )
                )
                summaries[change.id] = change.summary
            }
        }
        return (PolicySimulator.simulate(policy, days: days, changes: changes), start, summaries)
    }

    // MARK: Environment

    /// App-private directory for the Flutter database, kept out of backups.
    func protectedDataDirectory() -> String {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        var directory = base.appendingPathComponent("ScrollVow", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directory.setResourceValues(values)
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: directory.path
        )
        return directory.path
    }

    func environmentDescription() -> [String: String] {
        let info = Bundle.main.infoDictionary ?? [:]
        return [
            "app version": info["CFBundleShortVersionString"] as? String ?? "unknown",
            "build": info["CFBundleVersion"] as? String ?? "unknown",
            "iOS": UIDevice.current.systemVersion,
            "device class": UIDevice.current.model,
            "simulator": String(AuthorizationService.isSimulator),
            "app group": context == nil ? "unavailable" : "available",
        ]
    }

    /// Opens ScrollVow's page in the Settings app, where Screen Time access
    /// and notifications are managed.
    func openSystemSettings() async -> Bool {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return false }
        return await UIApplication.shared.open(url)
    }
}
