import Foundation

/// The seam between deterministic policy logic and ManagedSettings.
///
/// The real implementation (`ManagedSettingsShieldApplier`) writes to named
/// ManagedSettings stores. Tests use a recording fake, which is what allows
/// the whole reconciliation algorithm to be verified without a device.
protocol ShieldApplying: AnyObject {
    /// Shields the current selection in the store owned by `kind`.
    /// Returns `false` when there is no selection to shield.
    func applyShield(for kind: ScheduleKind) -> Bool
    func clearShield(for kind: ScheduleKind)
    func isShieldApplied(for kind: ScheduleKind) -> Bool
    /// Opt-in hardening: ask iOS to refuse app removal.
    func setRemovalGuard(_ enabled: Bool)
}

/// What caused a reconciliation.
enum ReconcileTrigger: Equatable, Sendable {
    case appLaunch
    case appForeground
    case policyChanged
    case manual
    case intervalStart(String)
    case intervalEnd(String)

    var label: String {
        switch self {
        case .appLaunch: return "app_launch"
        case .appForeground: return "app_foreground"
        case .policyChanged: return "policy_changed"
        case .manual: return "manual"
        case .intervalStart: return "interval_start"
        case .intervalEnd: return "interval_end"
        }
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
/// re-evaluates the *whole* policy, one schedule ending can never clear the
/// shields another schedule still needs.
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
        case .missing where runtime.activeKinds.isEmpty:
            // A fresh install: nothing has been configured yet.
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

        // Evaluate against every instant the clock assessment asks for.
        let lookahead = trigger.lookaheadSeconds
        var intended = Set<ScheduleKind>()
        for instant in assessment.instants {
            if trigger.evaluatesPresentInstant {
                intended.formUnion(ScheduleEvaluator.activeKinds(policy, at: instant))
            }
            if lookahead > 0 {
                let ahead = EvaluationInstant(date: instant.date.addingTimeInterval(lookahead), timeZone: instant.timeZone)
                intended.formUnion(ScheduleEvaluator.activeKinds(policy, at: ahead))
            }
        }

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
        let conservativeHold = !intended.isSubset(of: primaryEvaluation.activeKinds)

        // Apply. Each kind owns its own store, so this loop is the only place
        // a shield is ever raised or lowered.
        var applied = Set<ScheduleKind>()
        if enforcementAvailable {
            var selectionMissing = false
            for kind in ScheduleKind.allCases {
                if intended.contains(kind) {
                    if shields.applyShield(for: kind) {
                        applied.insert(kind)
                    } else {
                        selectionMissing = true
                    }
                } else {
                    shields.clearShield(for: kind)
                }
            }
            if selectionMissing {
                issues.append(.selectionEmpty)
            }
            shields.setRemovalGuard(policy.denyAppRemoval && !applied.isEmpty)
        }

        // Record what was observed.
        let previous = Set(runtime.activeKinds)
        for kind in ScheduleKind.allCases {
            if applied.contains(kind) && !previous.contains(kind) {
                journal.append(ProtectionEvent(type: .sessionStarted, at: reading.wall, kind: kind, detail: trigger.label))
            } else if !applied.contains(kind) && previous.contains(kind) {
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
        if applied != previous {
            log.log(.notice, "reconcile", "\(trigger.label): \(previous.count) -> \(applied.count) active sources")
        }

        runtime.activeKinds = ScheduleKind.allCases.filter { applied.contains($0) }
        runtime.lastReconcileAt = reading.wall
        runtime.lastTrigger = trigger.label
        runtime.conservativeHold = conservativeHold
        runtime.lastIssueCodes = issues.map(\.rawValue)
        StateFiles.save(runtime, to: directory.runtimeURL)
        StateFiles.save(ledger, to: directory.ledgerURL)

        return ReconcileOutcome(
            policy: policy,
            intendedKinds: intended,
            appliedKinds: applied,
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
        runtime.lastReconcileAt = reading.wall
        runtime.lastTrigger = trigger.label
        runtime.lastIssueCodes = [issue.rawValue]
        StateFiles.save(runtime, to: directory.runtimeURL)
        StateFiles.save(ledger, to: directory.ledgerURL)

        let held = Set(runtime.activeKinds)
        return ReconcileOutcome(
            policy: nil,
            intendedKinds: held,
            appliedKinds: held,
            primaryEvaluation: .inactive,
            conservativeHold: false,
            issues: [issue],
            assessment: assessment,
            failedClosed: true,
            evaluatedAt: reading.wall
        )
    }
}
