import Foundation

/// The seam between deterministic policy logic and ManagedSettings.
///
/// The real implementation (`ManagedSettingsShieldApplier`) writes to named
/// ManagedSettings stores, one per blocked list. Tests use a recording fake,
/// which is what allows the whole reconciliation algorithm to be verified
/// without a device.
///
/// Stores are addressed by slot, and the set of slots is fixed
/// (`SelectionList.allSlots`). iOS offers no way to list an app's stores
/// before iOS 26.5, so a store that could not be named in advance could be
/// left shielding for ever. With a fixed set, every store is visited on every
/// reconciliation and none can be forgotten.
protocol ShieldApplying: AnyObject {
    /// Shields the selection filed under `slot`, in that slot's own store.
    /// Returns `false` when the slot has nothing to shield.
    func applyShield(forSlot slot: Int) -> Bool
    func clearShield(forSlot slot: Int)
    func isShieldApplied(forSlot slot: Int) -> Bool
    /// Clears the stores written by versions of the app that kept one store
    /// per kind of schedule.
    func clearLegacyShields()
    func isLegacyShieldApplied() -> Bool
    /// Opt-in hardening: ask iOS to refuse app removal.
    func setRemovalGuard(_ enabled: Bool)
}

extension ShieldApplying {
    /// True when any store this app owns is shielding something.
    func isAnyShieldApplied() -> Bool {
        isLegacyShieldApplied() || SelectionList.allSlots.contains { isShieldApplied(forSlot: $0) }
    }
}

/// What caused a reconciliation.
enum ReconcileTrigger: Equatable, Sendable {
    case appLaunch
    case appForeground
    case policyChanged
    case manual
    case intervalStart(String)
    case intervalEnd(String)
    /// iOS reported the daily budget of the list in this slot as reached.
    case budgetReached(Int)

    var label: String {
        switch self {
        case .appLaunch: return "app_launch"
        case .appForeground: return "app_foreground"
        case .policyChanged: return "policy_changed"
        case .manual: return "manual"
        case .intervalStart: return "interval_start"
        case .intervalEnd: return "interval_end"
        case .budgetReached: return "budget_reached"
        }
    }

    /// True for the callbacks iOS delivers to the monitor extension.
    var isBoundaryCallback: Bool {
        switch self {
        case .intervalStart, .intervalEnd, .budgetReached: return true
        default: return false
        }
    }

    /// Whether a reached budget is judged at the present instant. It is,
    /// except at the start of the daily budget activity: that callback may
    /// arrive a moment before midnight, and judging the present would carry
    /// yesterday's reached budget into the new day with no callback to lift
    /// it. At its end (23:59) the present is judged, so a budget is never
    /// lifted before its day is over.
    var judgesBudgetsAtPresent: Bool {
        self != .intervalStart(ActivityPlanner.budgetActivityName)
    }

    /// DeviceActivity callbacks can arrive a moment before the wall clock
    /// actually reaches the boundary they announce. Evaluating slightly ahead
    /// makes sure a start callback finds its window open and an end callback
    /// finds it closed. Windows are at least fifteen minutes long, so ninety
    /// seconds can never skip one.
    var lookaheadSeconds: TimeInterval {
        switch self {
        case .intervalStart, .intervalEnd: return 90
        default: return 0
        }
    }

    /// An end callback must not look at the present instant: if it arrived a
    /// second early the window would still appear open and, with no further
    /// callback coming, the shield would be left up.
    var evaluatesPresentInstant: Bool {
        if case .intervalEnd = self { return false }
        return true
    }
}

enum ProtectionIssue: String, Codable, Sendable {
    case policyMissing = "policy_missing"
    case policyCorrupt = "policy_corrupt"
    case policyRecoveredFromBackup = "policy_recovered_from_backup"
    case selectionEmpty = "selection_empty"
    case selectionVoided = "selection_voided"
    case clockSuspicious = "clock_suspicious"
    case timeZoneGrace = "time_zone_grace"
}

struct ReconcileOutcome: Equatable {
    /// The policy that was evaluated, when one could be read.
    var policy: PolicyDocument?
    /// Kinds that should be shielded.
    var intendedKinds: Set<ScheduleKind>
    /// Kinds whose shield was actually applied.
    var appliedKinds: Set<ScheduleKind>
    /// Blocked lists that should be shielded.
    var intendedSlots: Set<Int>
    /// Blocked lists whose store was asked to shield, and accepted.
    var appliedSlots: Set<Int>
    /// Lists shielded today because their daily budget was reached.
    var budgetSlots: Set<Int> = []
    /// The device clock's own view, used for user-facing times.
    var primaryEvaluation: ProtectionEvaluation
    /// Shields are up for a reason other than the device clock's view.
    var conservativeHold: Bool
    var issues: [ProtectionIssue]
    var assessment: ClockAssessment?
    /// Configuration could not be read, so existing shields were left as-is.
    var failedClosed: Bool
    var evaluatedAt: Date
}

/// Brings the ManagedSettings stores in line with the policy.
///
/// This is the single enforcement algorithm. The main app runs it on launch,
/// on returning to the foreground and after every change; the DeviceActivity
/// monitor extension runs it on every schedule boundary. Because it always
/// re-evaluates the *whole* policy and visits *every* store, one schedule
/// ending can never clear the shields another schedule still needs, and no
/// store can be left behind.
///
/// Failure policy: when the configuration cannot be read, nothing is cleared.
final class ProtectionReconciler {
    private let directory: StateDirectory
    private let policyStore: PolicyStore
    private let clock: SystemClock
    private let shields: ShieldApplying
    private let journal: EventJournal
    private let log: DiagnosticsLog
    private let lock: FileLock

    init(
        directory: StateDirectory,
        policyStore: PolicyStore,
        clock: SystemClock,
        shields: ShieldApplying,
        journal: EventJournal,
        log: DiagnosticsLog
    ) {
        self.directory = directory
        self.policyStore = policyStore
        self.clock = clock
        self.shields = shields
        self.journal = journal
        self.log = log
        self.lock = FileLock(url: directory.lockURL)
    }

    /// Records that iOS reported the daily budget of the list in `slot` as
    /// reached. Called by the monitor extension before it reconciles.
    func recordBudgetReached(slot: Int) {
        try? directory.prepare()
        lock.withLock {
            let reading = clock.read()
            let day = LocalDay.of(EvaluationInstant(date: reading.wall, timeZone: reading.timeZone))
            var runtime = StateFiles.load(RuntimeState.self, from: directory.runtimeURL) ?? RuntimeState()
            runtime.budgetsReached = BudgetEvaluator.recording(runtime.budgetsReached, slot: slot, day: day)
            StateFiles.save(runtime, to: directory.runtimeURL)
        }
    }

    /// - Parameter enforcementAvailable: pass `false` when the caller knows
    ///   Screen Time access is not approved. No store is touched in that case
    ///   and no protection session is recorded, because nothing is actually
    ///   being enforced. Extensions cannot read the authorization status
    ///   reliably and always pass `true`.
    @discardableResult
    func reconcile(trigger: ReconcileTrigger, enforcementAvailable: Bool = true) -> ReconcileOutcome {
        try? directory.prepare()
        return lock.withLock {
            reconcileLocked(trigger: trigger, enforcementAvailable: enforcementAvailable)
        }
    }

    private func reconcileLocked(trigger: ReconcileTrigger, enforcementAvailable: Bool) -> ReconcileOutcome {
        let reading = clock.read()
        var ledger = StateFiles.load(TimeLedger.self, from: directory.ledgerURL) ?? TimeLedger()
        var runtime = StateFiles.load(RuntimeState.self, from: directory.runtimeURL) ?? RuntimeState()

        var issues: [ProtectionIssue] = []
        let policy: PolicyDocument

        switch policyStore.load() {
        case .loaded(let loaded, let recoveredFromBackup):
            policy = loaded
            if recoveredFromBackup {
                issues.append(.policyRecoveredFromBackup)
            }
        case .missing where runtime.activeKinds.isEmpty && runtime.activeSlots.isEmpty && !shields.isAnyShieldApplied():
            // A fresh install: nothing has been configured and nothing is
            // shielded. The stores themselves are consulted, not only our own
            // record of them, so losing the record cannot lower a shield.
            policy = PolicyDocument.initial(now: reading.wall)
        case .missing:
            return failClosed(.policyMissing, reading: reading, ledger: &ledger, runtime: &runtime, trigger: trigger)
        case .corrupt:
            return failClosed(.policyCorrupt, reading: reading, ledger: &ledger, runtime: &runtime, trigger: trigger)
        }

        let assessment = ConservativeClock.observe(
            reading,
            ledger: &ledger,
            pendingChangeIds: policy.pendingChanges.map(\.id)
        )
        if assessment.clockSuspicious {
            issues.append(.clockSuspicious)
        }
        if assessment.inTimeZoneGrace {
            issues.append(.timeZoneGrace)
        }

        // Did the monitor extension keep up? Judged before this run overwrites
        // the record of the previous one.
        if trigger.isBoundaryCallback {
            runtime.missedBoundaries = 0
            runtime.lastExtensionReconcileAt = reading.wall
        } else if BoundaryAudit.boundaryWasMissed(
            policy: policy,
            lastReconcileAt: runtime.lastReconcileAt,
            now: assessment.primary
        ) {
            runtime.missedBoundaries += 1
        }

        // Evaluate against every instant the clock assessment asks for.
        let lookahead = trigger.lookaheadSeconds
        var intendedSources = Set<ActiveSource>()
        let reached = runtime.budgetsReached
        for instant in assessment.instants {
            if trigger.evaluatesPresentInstant {
                intendedSources.formUnion(ScheduleEvaluator.activeSources(policy, at: instant))
            }
            if trigger.judgesBudgetsAtPresent {
                intendedSources.formUnion(BudgetEvaluator.activeSources(policy, reached: reached, at: instant))
            }
            if lookahead > 0 {
                let ahead = EvaluationInstant(date: instant.date.addingTimeInterval(lookahead), timeZone: instant.timeZone)
                intendedSources.formUnion(ScheduleEvaluator.activeSources(policy, at: ahead))
                intendedSources.formUnion(BudgetEvaluator.activeSources(policy, reached: reached, at: ahead))
            }
        }
        let intendedKinds = Set(intendedSources.map(\.kind))
        let intendedSlots = Set(intendedSources.map(\.slot))

        let primaryInstant: EvaluationInstant
        if trigger.evaluatesPresentInstant {
            primaryInstant = assessment.primary
        } else {
            primaryInstant = EvaluationInstant(
                date: assessment.primary.date.addingTimeInterval(lookahead),
                timeZone: assessment.primary.timeZone
            )
        }
        let primaryEvaluation = ScheduleEvaluator.evaluate(policy, at: primaryInstant)
        let budgetInstant = trigger.judgesBudgetsAtPresent ? assessment.primary : primaryInstant
        let budgetSources = BudgetEvaluator.activeSources(policy, reached: reached, at: budgetInstant)
        let conservativeHold = !intendedSources.isSubset(
            of: ScheduleEvaluator.activeSources(policy, at: primaryInstant).union(budgetSources)
        )

        // Apply. Each blocked list owns its own store, and this loop, which
        // visits every one of them, is the only place a shield is ever raised
        // or lowered.
        var appliedSlots = Set<Int>()
        if enforcementAvailable {
            let voided = Set(runtime.voidedSlots)
            var selectionMissing = false
            var selectionVoided = false
            for slot in SelectionList.allSlots {
                guard intendedSlots.contains(slot) else {
                    shields.clearShield(forSlot: slot)
                    continue
                }
                if voided.contains(slot) {
                    // iOS voided these tokens when access was revoked.
                    // Applying them would shield nothing and claim otherwise.
                    selectionVoided = true
                    shields.clearShield(forSlot: slot)
                } else if shields.applyShield(forSlot: slot) {
                    appliedSlots.insert(slot)
                } else {
                    selectionMissing = true
                }
            }
            // Only once the stores above are in place, so that someone
            // upgrading from one-store-per-kind is never left without a shield.
            shields.clearLegacyShields()
            if selectionMissing {
                issues.append(.selectionEmpty)
            }
            if selectionVoided {
                issues.append(.selectionVoided)
            }
            shields.setRemovalGuard(policy.denyAppRemoval && !appliedSlots.isEmpty)
        }
        let appliedKinds = Set(intendedSources.filter { appliedSlots.contains($0.slot) }.map(\.kind))

        // Record what was observed.
        let previous = Set(runtime.activeKinds)
        for kind in ScheduleKind.allCases {
            if appliedKinds.contains(kind) && !previous.contains(kind) {
                journal.append(ProtectionEvent(type: .sessionStarted, at: reading.wall, kind: kind, detail: trigger.label))
            } else if !appliedKinds.contains(kind) && previous.contains(kind) {
                journal.append(ProtectionEvent(type: .sessionEnded, at: reading.wall, kind: kind, detail: trigger.label))
            }
        }
        if assessment.becameSuspicious {
            journal.append(ProtectionEvent(type: .clockSuspicious, at: reading.wall))
            log.log(.warning, "clock", "device clock disagrees with monotonic time; holding conservatively")
        }
        if assessment.rebootDetected {
            log.log(.info, "clock", "restart detected since last observation")
        }
        if appliedKinds != previous {
            log.log(.notice, "reconcile", "\(trigger.label): \(previous.count) -> \(appliedKinds.count) active sources")
        }

        if appliedSlots.isEmpty {
            runtime.protectedSince = nil
        } else if runtime.protectedSince == nil {
            runtime.protectedSince = reading.wall
        }
        runtime.activeKinds = ScheduleKind.allCases.filter { appliedKinds.contains($0) }
        runtime.activeSlots = appliedSlots.sorted()
        runtime.lastReconcileAt = reading.wall
        runtime.lastTrigger = trigger.label
        runtime.conservativeHold = conservativeHold
        runtime.lastIssueCodes = issues.map(\.rawValue)
        StateFiles.save(runtime, to: directory.runtimeURL)
        StateFiles.save(ledger, to: directory.ledgerURL)

        return ReconcileOutcome(
            policy: policy,
            intendedKinds: intendedKinds,
            appliedKinds: appliedKinds,
            intendedSlots: intendedSlots,
            appliedSlots: appliedSlots,
            budgetSlots: Set(budgetSources.map(\.slot)),
            primaryEvaluation: primaryEvaluation,
            conservativeHold: conservativeHold,
            issues: issues,
            assessment: assessment,
            failedClosed: false,
            evaluatedAt: reading.wall
        )
    }

    /// The configuration is unreadable. Leave every shield exactly as it is and
    /// report the problem; the app offers recovery the next time it is opened.
    private func failClosed(
        _ issue: ProtectionIssue,
        reading: ClockReading,
        ledger: inout TimeLedger,
        runtime: inout RuntimeState,
        trigger: ReconcileTrigger
    ) -> ReconcileOutcome {
        // Keep crediting the pending changes we already knew about.
        let knownPendingIds = Array(ledger.pendingCredits.keys)
        let assessment = ConservativeClock.observe(
            reading,
            ledger: &ledger,
            pendingChangeIds: knownPendingIds
        )
        if !runtime.lastIssueCodes.contains(issue.rawValue) {
            journal.append(ProtectionEvent(type: .configurationError, at: reading.wall, detail: issue.rawValue))
            log.log(.error, "reconcile", "configuration unreadable (\(issue.rawValue)); shields left unchanged")
        }
        if trigger.isBoundaryCallback {
            runtime.lastExtensionReconcileAt = reading.wall
            runtime.lastExtensionErrorAt = reading.wall
        }
        runtime.lastReconcileAt = reading.wall
        runtime.lastTrigger = trigger.label
        runtime.lastIssueCodes = [issue.rawValue]
        StateFiles.save(runtime, to: directory.runtimeURL)
        StateFiles.save(ledger, to: directory.ledgerURL)

        let heldKinds = Set(runtime.activeKinds)
        let heldSlots = Set(runtime.activeSlots)
        return ReconcileOutcome(
            policy: nil,
            intendedKinds: heldKinds,
            appliedKinds: heldKinds,
            intendedSlots: heldSlots,
            appliedSlots: heldSlots,
            primaryEvaluation: .inactive,
            conservativeHold: false,
            issues: [issue],
            assessment: assessment,
            failedClosed: true,
            evaluatedAt: reading.wall
        )
    }
}

/// Whether the monitor extension kept up with the schedule.
///
/// DeviceActivity wakes the extension at the start and at the end of every
/// registered window, every day. Each time, the extension reconciles and
/// records when. If the app finds that such a moment has passed and nothing
/// was recorded, the extension did not run - or had not run *yet*, because
/// iOS delivers the callback when the phone is next used, and opening
/// ScrollVow may be that use. One miss therefore means little. Several in a
/// row are worth telling the user about.
enum BoundaryAudit {
    /// A boundary this recent may simply not have been delivered yet.
    static let graceMinutes = 2
    /// The previous reconciliation may have happened slightly before the
    /// boundary and still have handled it (the reconciler looks ahead).
    static let toleranceSeconds: TimeInterval = 120

    /// Minutes of the local day at which a registered activity starts or ends.
    static func boundaryMinutes(for policy: PolicyDocument) -> Set<Int> {
        guard policy.isActivated else { return [] }
        var minutes = Set<Int>()
        for window in ActivityPlanner.plan(for: policy) {
            minutes.insert(window.startMinute)
            minutes.insert(window.endMinute)
        }
        return minutes
    }

    /// Minutes since the most recent boundary, or `nil` when nothing is
    /// monitored. Wall-clock arithmetic: exact except on the two days a year
    /// the clocks change, where it is out by at most the size of the change.
    static func minutesSinceLastBoundary(_ policy: PolicyDocument, at instant: EvaluationInstant) -> Int? {
        let minuteOfDay = WeekClock.minuteOfWeek(instant) % WeekCoverage.minutesPerDay
        return boundaryMinutes(for: policy)
            .map { (minuteOfDay - $0 + WeekCoverage.minutesPerDay) % WeekCoverage.minutesPerDay }
            .min()
    }

    static func boundaryWasMissed(
        policy: PolicyDocument,
        lastReconcileAt: Date?,
        now: EvaluationInstant
    ) -> Bool {
        guard let lastReconcileAt,
              let minutes = minutesSinceLastBoundary(policy, at: now),
              minutes >= graceMinutes else {
            return false
        }
        let boundary = now.date.addingTimeInterval(-TimeInterval(minutes * 60))
        return lastReconcileAt < boundary.addingTimeInterval(-toleranceSeconds)
    }
}
