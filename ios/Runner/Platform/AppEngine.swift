import FamilyControls
import Foundation
import UIKit

// MARK: - Result types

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
    var shieldsVerified: Bool
    var policyVersion: Int
    var strictMode: Bool
    var selection: SelectionCounts
    var pendingChangeCount: Int
    var evaluatedAt: Date
}

/// The policy as the UI should see it, together with how it was loaded.
struct PolicyView {
    var policy: PolicyDocument
    var isReadable: Bool
    var loadIssue: String?
    /// Monotonic seconds credited to each pending change.
    var credits: [String: Double]
    var now: Date
}

enum ChangeOutcome {
    case applied
    case scheduled(PendingChange)
    case rejected(code: String, message: String)
    case pinRequired
    case pinInvalid(attemptsBeforeLockout: Int)
    case pinLockedOut(seconds: Double)
    case unauthorized(message: String)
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
@MainActor
final class AppEngine {
    static let shared = AppEngine()

    let context: EnforcementContext?
    let authorization = AuthorizationService()
    let monitoring = MonitoringScheduler()
    let notifications = NotificationService()
    let pinVault: PinVault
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

        if let context {
            // Keychain items outlive an uninstall. A fresh install must not
            // inherit a PIN from a previous one.
            let marker = context.directory.root.appendingPathComponent("installed.marker")
            if !FileManager.default.fileExists(atPath: marker.path) {
                pinVault.removePin()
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

    // MARK: Policy access

    func policyView() -> PolicyView {
        let now = Date()
        guard let context else {
            return PolicyView(
                policy: .initial(now: now),
                isReadable: false,
                loadIssue: "app_group_unavailable",
                credits: [:],
                now: now
            )
        }
        let credits = StateFiles.load(TimeLedger.self, from: context.directory.ledgerURL)?.pendingCredits ?? [:]

        switch context.policyStore.load() {
        case .loaded(let policy, let recoveredFromBackup):
            return PolicyView(
                policy: policy,
                isReadable: true,
                loadIssue: recoveredFromBackup ? ProtectionIssue.policyRecoveredFromBackup.rawValue : nil,
                credits: credits,
                now: now
            )
        case .missing:
            // A missing file is normal on a fresh install, but not while
            // shields are up.
            let unexpected = !runtime.activeKinds.isEmpty
            return PolicyView(
                policy: .initial(now: now),
                isReadable: !unexpected,
                loadIssue: unexpected ? ProtectionIssue.policyMissing.rawValue : nil,
                credits: credits,
                now: now
            )
        case .corrupt(let reason):
            return PolicyView(policy: .initial(now: now), isReadable: false, loadIssue: reason, credits: credits, now: now)
        }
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
        let hasSelection = context.selectionStore.exists(.current)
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
                // was revoked, so the stored selection can no longer shield.
                if hasSelection {
                    runtime.selectionVoided = true
                }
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
            return unavailableStatus(issue: "app_group_unavailable")
        }

        let canEnforce = status.isApproved && !runtime.selectionVoided
        var outcome = context.reconciler.reconcile(trigger: trigger, enforcementAvailable: canEnforce)

        if let policy = outcome.policy, !policy.pendingChanges.isEmpty {
            if applyDueChanges(in: policy, now: outcome.evaluatedAt) {
                outcome = context.reconciler.reconcile(trigger: .policyChanged, enforcementAvailable: canEnforce)
            }
        }

        var report = runtime.monitoring
        if let policy = outcome.policy, status.isApproved {
            report = ensureMonitoring(for: policy, force: false)
        }
        if let policy = outcome.policy {
            await notifications.syncPendingChangeNotifications(for: policy, now: Date())
        }
        return makeStatus(outcome: outcome, authorization: status, monitoring: report)
    }

    /// Returns true when the policy changed.
    private func applyDueChanges(in policy: PolicyDocument, now: Date) -> Bool {
        guard let context else { return false }
        let credits = StateFiles.load(TimeLedger.self, from: context.directory.ledgerURL)?.pendingCredits ?? [:]
        let due = StrictModeEngine.applyDueChanges(in: policy, now: now, credits: credits)
        guard !due.applied.isEmpty || !due.dropped.isEmpty else { return false }

        // Side effects are idempotent, so they are safe to repeat if the save
        // below fails and the change is found due again next time.
        for change in due.applied {
            performSideEffects(of: change.operation)
        }
        var updated = due.policy
        updated.selectionCounts = context.selectionStore.currentCounts()

        do {
            try context.policyStore.save(updated)
        } catch {
            log(.error, "policy", "could not save after applying due changes")
            return false
        }
        for change in due.applied {
            record(.pendingApplied, detail: change.targetKey.components(separatedBy: ":").first)
        }
        log(.notice, "policy", "applied \(due.applied.count) due changes, dropped \(due.dropped.count)")
        return true
    }

    /// Effects of an operation that live outside the policy document.
    func performSideEffects(of operation: PolicyOperation) {
        guard let context else { return }
        switch operation.kind {
        case .replaceSelection:
            context.selectionStore.promote(.pending)
        case .removeAccountabilityPin:
            pinVault.removePin()
        case .upsertSchedule, .deleteSchedule, .setStrictMode, .setCooldownMinutes, .setDenyAppRemoval:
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
        let current = runtime
        let upToDate = current.registeredPolicyVersion == policy.version
            && current.monitoring?.isHealthy == true
            && monitoring.registeredActivityNames() == Set(plan.map(\.activityName))
        if upToDate && !force {
            return current.monitoring
        }

        let report = monitoring.register(plan, now: Date())
        updateRuntime { runtime, journal in
            runtime.monitoring = report
            runtime.registeredPolicyVersion = policy.version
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

    // MARK: Status

    func unavailableStatus(issue: String) -> EngineStatus {
        EngineStatus(
            state: .configurationError,
            activeKinds: [],
            activeScheduleNames: [],
            releaseAt: nil,
            isContinuous: false,
            nextStartAt: nil,
            nextScheduleName: nil,
            nextKind: nil,
            issues: [issue],
            conservativeHold: false,
            shieldsVerified: false,
            policyVersion: 0,
            strictMode: false,
            selection: .empty,
            pendingChangeCount: 0,
            evaluatedAt: Date()
        )
    }

    /// Builds the status the dashboard shows. "Active" is only ever reported
    /// when access is approved, something is selected, monitoring is healthy
    /// and the ManagedSettings stores read back as expected.
    private func makeStatus(
        outcome: ReconcileOutcome,
        authorization status: AuthorizationService.Status,
        monitoring report: MonitoringReport?
    ) -> EngineStatus {
        guard let context else { return unavailableStatus(issue: "app_group_unavailable") }

        var issues = outcome.issues.map(\.rawValue)
        let selection = context.selectionStore.currentCounts()
        let current = runtime
        var state: EngineStatus.State
        var verified = false

        if outcome.failedClosed || outcome.policy == nil {
            state = .configurationError
        } else if let policy = outcome.policy, !policy.isActivated {
            state = .inactive
        } else if !status.isApproved {
            state = .authorizationRequired
            issues.append("authorization_required")
        } else {
            var degraded = false
            if current.selectionVoided {
                issues.append("selection_voided")
                degraded = true
            } else if selection.isEmpty {
                if !issues.contains(ProtectionIssue.selectionEmpty.rawValue) {
                    issues.append(ProtectionIssue.selectionEmpty.rawValue)
                }
                degraded = true
            }

            let needsMonitoring = outcome.policy.map { !ActivityPlanner.plan(for: $0).isEmpty } ?? false
            if let report {
                if !report.isHealthy {
                    issues.append("monitoring_failed")
                    degraded = true
                }
            } else if needsMonitoring {
                issues.append("monitoring_not_registered")
                degraded = true
            }

            if AuthorizationService.isSimulator {
                issues.append("environment_simulator")
                degraded = true
            }

            verified = ScheduleKind.allCases.allSatisfy { kind in
                context.shields.isShieldApplied(for: kind) == outcome.appliedKinds.contains(kind)
            }
            if !verified && !current.selectionVoided {
                issues.append("shield_not_verified")
                degraded = true
            }

            if degraded {
                state = .degraded
            } else if !outcome.appliedKinds.isEmpty {
                state = .active
            } else if outcome.primaryEvaluation.nextStartAt != nil {
                state = .scheduled
            } else {
                state = .inactive
            }
        }

        let evaluation = outcome.primaryEvaluation
        return EngineStatus(
            state: state,
            activeKinds: ScheduleKind.allCases.filter { outcome.appliedKinds.contains($0) },
            activeScheduleNames: evaluation.activeScheduleNames,
            releaseAt: evaluation.releaseAt,
            isContinuous: evaluation.isContinuous,
            nextStartAt: evaluation.nextStartAt,
            nextScheduleName: evaluation.nextScheduleName,
            nextKind: evaluation.nextKind,
            issues: issues,
            conservativeHold: outcome.conservativeHold,
            shieldsVerified: verified,
            policyVersion: outcome.policy?.version ?? 0,
            strictMode: outcome.policy?.strictMode ?? false,
            selection: selection,
            pendingChangeCount: outcome.policy?.pendingChanges.count ?? 0,
            evaluatedAt: outcome.evaluatedAt
        )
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
}
