import FamilyControls
import Foundation

// MARK: - Selection results

enum SelectionOutcome {
    case unchanged
    case applied
    case reductionScheduled
    case pinRequired
    case cancelled
    case limitExceeded
    case unauthorized
    case failed
}

struct SelectionSummary {
    var counts: SelectionCounts
    var hasPendingReduction: Bool
    var pendingEffectiveAt: Date?
    var hasDraft: Bool
    var voidedByRevocation: Bool
    var outcome: SelectionOutcome
    var message: String?
}

// MARK: - Policy changes

extension AppEngine {
    private func rejected(_ code: String, _ message: String, assessment: ChangeAssessment? = nil) -> ChangeResult {
        ChangeResult(outcome: .rejected(code: code, message: message), assessment: assessment, policy: policyView(), monitoring: nil)
    }

    private func rejected(_ error: Error) -> ChangeResult {
        if let validation = error as? PolicyValidationError {
            return rejected(validation.code, validation.message)
        }
        if let strict = error as? StrictModeError {
            return rejected(strict.code, strict.message)
        }
        return rejected("storage_failed", "The change could not be saved. Nothing was changed.")
    }

    /// Whether the accountability PIN must be supplied for this change.
    func requiresPin(for operation: PolicyOperation, assessment: ChangeAssessment, policy: PolicyDocument) -> Bool {
        guard pinVault.isPinSet else { return false }
        if operation.kind == .removeAccountabilityPin {
            // Removing the PIN always needs the PIN; recovery never does
            // (it waits instead).
            return !operation.isPinRecovery
        }
        return policy.isActivated && assessment.isReduction
    }

    /// PBKDF2 is deliberately slow, so it runs off the main thread.
    func verifyPin(_ pin: String) async -> PinVerification {
        let vault = pinVault
        return await Task.detached(priority: .userInitiated) {
            vault.verify(pin)
        }.value
    }

    /// Classifies a change without applying it.
    func preview(_ operation: PolicyOperation, selectionReduces: Bool = false) -> (assessment: ChangeAssessment?, requiresPin: Bool, error: PolicyValidationError?) {
        let view = policyView()
        do {
            let assessment = try StrictModeEngine.assess(operation, in: view.policy, selectionReduces: selectionReduces)
            return (assessment, requiresPin(for: operation, assessment: assessment, policy: view.policy), nil)
        } catch let error as PolicyValidationError {
            return (nil, false, error)
        } catch {
            return (nil, false, .missingPayload)
        }
    }

    /// The one entry point for changing the policy after activation.
    func submit(_ operation: PolicyOperation, pin: String?, selectionReduces: Bool = false) async -> ChangeResult {
        guard let context else {
            return rejected("app_group_unavailable", "Shared storage is unavailable in this build.")
        }
        let view = policyView()
        guard view.isReadable else {
            return rejected("configuration_error", "The saved configuration could not be read. Restore it from Settings first.")
        }
        if operation.kind == .removeAccountabilityPin && !pinVault.isPinSet {
            return rejected("pin_not_set", "There is no accountability PIN to remove.")
        }

        // Bring the clock ledger up to date first, so a change created now
        // starts with zero credited time.
        let status = await refreshAuthorization(userInitiated: false)
        context.reconciler.reconcile(trigger: .manual, enforcementAvailable: status.isApproved && !runtime.selectionVoided)

        let policy = view.policy
        let assessment: ChangeAssessment
        do {
            assessment = try StrictModeEngine.assess(operation, in: policy, selectionReduces: selectionReduces)
        } catch {
            return rejected(error)
        }

        if requiresPin(for: operation, assessment: assessment, policy: policy) {
            guard let pin, !pin.isEmpty else {
                return ChangeResult(outcome: .pinRequired, assessment: assessment, policy: view, monitoring: nil)
            }
            switch await verifyPin(pin) {
            case .success, .notSet:
                break
            case .incorrect(let attemptsBeforeLockout):
                return ChangeResult(
                    outcome: .pinInvalid(attemptsBeforeLockout: attemptsBeforeLockout),
                    assessment: assessment,
                    policy: view,
                    monitoring: nil
                )
            case .lockedOut(let seconds):
                return ChangeResult(outcome: .pinLockedOut(seconds: seconds), assessment: assessment, policy: view, monitoring: nil)
            case .storageFailure:
                return rejected("storage_failed", "The PIN could not be checked. Nothing was changed.", assessment: assessment)
            }
        }

        do {
            let result = try StrictModeEngine.submit(operation, to: policy, now: Date(), selectionReduces: selectionReduces)
            if case .applied = result.outcome {
                performSideEffects(of: operation)
            }
            var updated = result.policy
            updated.selectionCounts = context.selectionStore.currentCounts()
            try context.policyStore.save(updated)
            record(.policyChanged, detail: operation.kind.rawValue)
            log(.notice, "policy", "\(operation.kind.rawValue): \(result.assessment.willBeDelayed ? "scheduled" : "applied")")

            var report: MonitoringReport?
            if status.isApproved {
                report = ensureMonitoring(for: updated, force: false)
            }
            _ = await reconcile(.policyChanged, authorization: status)
            await notifications.rescheduleReminders(for: updated, minutesBefore: settings.reminderMinutes)

            let outcome: ChangeOutcome
            switch result.outcome {
            case .applied:
                outcome = .applied
            case .scheduled(let change):
                outcome = .scheduled(change)
            }
            return ChangeResult(outcome: outcome, assessment: result.assessment, policy: policyView(), monitoring: report)
        } catch {
            return rejected(error)
        }
    }

    /// Turns the onboarding draft into an enforced policy. Also the recovery
    /// path when the stored policy can no longer be read.
    func activate(
        schedules: [FocusSchedule],
        strictMode: Bool,
        cooldownMinutes: Int,
        denyAppRemoval: Bool
    ) async -> ChangeResult {
        guard let context else {
            return rejected("app_group_unavailable", "Shared storage is unavailable in this build.")
        }
        let status = await refreshAuthorization(userInitiated: false)
        guard status.isApproved else {
            return ChangeResult(
                outcome: .unauthorized(message: status.detail ?? "Allow Screen Time access before activating protection."),
                assessment: nil,
                policy: policyView(),
                monitoring: nil
            )
        }
        let counts = context.selectionStore.currentCounts()
        guard !counts.isEmpty, !runtime.selectionVoided else {
            return rejected("selection_empty", "Choose at least one app, category or website to block.")
        }

        let view = policyView()
        let base = view.isReadable ? view.policy : PolicyDocument.initial(now: Date())
        do {
            var policy = try StrictModeEngine.activating(
                base,
                schedules: schedules,
                strictMode: strictMode,
                cooldownMinutes: cooldownMinutes,
                denyAppRemoval: denyAppRemoval,
                now: Date()
            )
            policy.selectionCounts = counts
            try context.policyStore.save(policy)
            record(.policyChanged, detail: "activated")
            log(.notice, "policy", "protection activated")

            let report = ensureMonitoring(for: policy, force: true)
            _ = await reconcile(.policyChanged, authorization: status)
            await notifications.rescheduleReminders(for: policy, minutesBefore: settings.reminderMinutes)
            return ChangeResult(outcome: .applied, assessment: nil, policy: policyView(), monitoring: report)
        } catch {
            return rejected(error)
        }
    }

    func cancelPendingChange(id: String) async -> PolicyView {
        guard let context else { return policyView() }
        let view = policyView()
        guard view.isReadable,
              let change = view.policy.pendingChanges.first(where: { $0.id == id }),
              let updated = StrictModeEngine.cancelling(changeId: id, in: view.policy, now: Date()) else {
            return view
        }
        do {
            try context.policyStore.save(updated)
        } catch {
            return view
        }
        if change.operation.kind == .replaceSelection {
            context.selectionStore.remove(.pending)
        }
        record(.policyChanged, detail: "pending_cancelled")
        await notifications.syncPendingChangeNotifications(for: updated, now: Date())
        return policyView()
    }

    /// Re-registers monitoring for the current policy. Idempotent.
    func registerSchedules() async -> MonitoringReport {
        let status = await refreshAuthorization(userInitiated: false)
        let view = policyView()
        guard status.isApproved else {
            return MonitoringReport(
                requested: ActivityPlanner.plan(for: view.policy).count,
                registered: 0,
                failures: [
                    MonitoringFailure(
                        activityName: "",
                        code: "unauthorized",
                        message: "Screen Time access is required before schedules can be monitored."
                    ),
                ],
                at: Date()
            )
        }
        guard view.isReadable, let report = ensureMonitoring(for: view.policy, force: true) else {
            return MonitoringReport(requested: 0, registered: 0, failures: [], at: Date())
        }
        return report
    }
}

// MARK: - Selection

extension AppEngine {
    func selectionSummary(outcome: SelectionOutcome = .unchanged, message: String? = nil) -> SelectionSummary {
        guard let context else {
            return SelectionSummary(
                counts: .empty,
                hasPendingReduction: false,
                pendingEffectiveAt: nil,
                hasDraft: false,
                voidedByRevocation: false,
                outcome: outcome,
                message: message
            )
        }
        let pending = policyView().policy.pendingChanges.first { $0.operation.kind == .replaceSelection }
        return SelectionSummary(
            counts: context.selectionStore.currentCounts(),
            hasPendingReduction: pending != nil,
            pendingEffectiveAt: pending?.effectiveAt,
            hasDraft: context.selectionStore.exists(.draft),
            voidedByRevocation: runtime.selectionVoided,
            outcome: outcome,
            message: message
        )
    }

    /// Shows Apple's picker and applies the result under the strict-mode
    /// rules: additions take effect at once, removals wait.
    func presentPicker() async -> SelectionSummary {
        guard let context else {
            return selectionSummary(outcome: .failed, message: "Shared storage is unavailable in this build.")
        }
        let status = await refreshAuthorization(userInitiated: false)
        guard status.isApproved else {
            return selectionSummary(outcome: .unauthorized, message: status.detail)
        }

        let voided = runtime.selectionVoided
        let store = context.selectionStore
        let current = voided ? FamilyActivitySelection() : (store.load(.current) ?? FamilyActivitySelection())
        // Start from what the user last asked for, if a reduction is waiting.
        let initial = voided ? current : (store.load(.draft) ?? store.load(.pending) ?? current)

        guard let proposed = await picker.present(initial: initial) else {
            return selectionSummary(outcome: .cancelled)
        }
        if SelectionStore.exceedsSystemLimits(proposed) {
            return selectionSummary(
                outcome: .limitExceeded,
                message: "iOS can shield at most \(PolicyLimits.maxTokensPerType) apps, \(PolicyLimits.maxTokensPerType) categories and \(PolicyLimits.maxTokensPerType) websites at once. Choose whole categories instead of many single apps."
            )
        }

        let view = policyView()
        let policy = view.policy
        let reduces = !voided && SelectionStore.isReduction(from: current, to: proposed)
        let unchanged = !voided && SelectionStore.isEqual(current, proposed)

        do {
            if voided || !policy.isActivated || !reduces {
                // Nothing is being taken away: enforce the new selection now.
                if unchanged && !store.exists(.pending) && !store.exists(.draft) {
                    return selectionSummary(outcome: .unchanged)
                }
                try store.save(proposed, to: .current)
                store.remove(.pending)
                store.remove(.draft)
                if voided {
                    updateRuntime { runtime, _ in runtime.selectionVoided = false }
                }
                return await finishSelectionChange(policy: policy, readable: view.isReadable, outcome: .applied)
            }

            // Some tokens are being removed. Additions still apply now.
            let combined = SelectionStore.union(current, proposed)
            if !SelectionStore.exceedsSystemLimits(combined) && !SelectionStore.isEqual(combined, current) {
                try store.save(combined, to: .current)
            }

            let assessment = try StrictModeEngine.assess(.replaceSelection, in: policy, selectionReduces: true)
            if requiresPin(for: .replaceSelection, assessment: assessment, policy: policy) {
                try store.save(proposed, to: .draft)
                _ = await reconcile(.policyChanged, authorization: status)
                return selectionSummary(outcome: .pinRequired)
            }
            return await scheduleSelectionReduction(proposed, pin: nil)
        } catch {
            log(.error, "selection", "could not save the selection")
            return selectionSummary(outcome: .failed, message: "The selection could not be saved.")
        }
    }

    /// Commits the draft parked by `presentPicker` once the PIN is supplied.
    func commitSelectionDraft(pin: String?) async -> ChangeResult {
        guard let context, let draft = context.selectionStore.load(.draft) else {
            return ChangeResult(
                outcome: .rejected(code: "no_draft", message: "There is no selection waiting for a PIN."),
                assessment: nil,
                policy: policyView(),
                monitoring: nil
            )
        }
        let view = policyView()
        guard let pin, !pin.isEmpty else {
            return ChangeResult(outcome: .pinRequired, assessment: nil, policy: view, monitoring: nil)
        }
        switch await verifyPin(pin) {
        case .success, .notSet:
            break
        case .incorrect(let attemptsBeforeLockout):
            return ChangeResult(outcome: .pinInvalid(attemptsBeforeLockout: attemptsBeforeLockout), assessment: nil, policy: view, monitoring: nil)
        case .lockedOut(let seconds):
            return ChangeResult(outcome: .pinLockedOut(seconds: seconds), assessment: nil, policy: view, monitoring: nil)
        case .storageFailure:
            return ChangeResult(
                outcome: .rejected(code: "storage_failed", message: "The PIN could not be checked. Nothing was changed."),
                assessment: nil,
                policy: view,
                monitoring: nil
            )
        }

        _ = await scheduleSelectionReduction(draft, pin: pin)
        context.selectionStore.remove(.draft)
        let updated = policyView()
        if let change = updated.policy.pendingChanges.first(where: { $0.operation.kind == .replaceSelection }) {
            return ChangeResult(outcome: .scheduled(change), assessment: nil, policy: updated, monitoring: nil)
        }
        return ChangeResult(outcome: .applied, assessment: nil, policy: updated, monitoring: nil)
    }

    /// Parks `proposed` as the pending selection and submits the change. With
    /// strict mode off the engine applies it immediately, which promotes it.
    private func scheduleSelectionReduction(_ proposed: FamilyActivitySelection, pin: String?) async -> SelectionSummary {
        guard let context else { return selectionSummary(outcome: .failed) }
        do {
            try context.selectionStore.save(proposed, to: .pending)
        } catch {
            return selectionSummary(outcome: .failed, message: "The selection could not be saved.")
        }
        // The PIN, when one is needed, has already been verified by the caller,
        // so the selection change is submitted as a plain gated operation.
        let result = await submitVerified(.replaceSelection, selectionReduces: true)
        switch result.outcome {
        case .scheduled:
            return selectionSummary(outcome: .reductionScheduled)
        case .applied:
            return selectionSummary(outcome: .applied)
        default:
            context.selectionStore.remove(.pending)
            return selectionSummary(outcome: .failed, message: "The selection change could not be scheduled.")
        }
    }

    /// Submits an operation whose PIN requirement was already satisfied.
    private func submitVerified(_ operation: PolicyOperation, selectionReduces: Bool) async -> ChangeResult {
        guard let context else {
            return ChangeResult(
                outcome: .rejected(code: "app_group_unavailable", message: "Shared storage is unavailable in this build."),
                assessment: nil,
                policy: policyView(),
                monitoring: nil
            )
        }
        let view = policyView()
        let status = await refreshAuthorization(userInitiated: false)
        context.reconciler.reconcile(trigger: .manual, enforcementAvailable: status.isApproved && !runtime.selectionVoided)
        do {
            let result = try StrictModeEngine.submit(operation, to: view.policy, now: Date(), selectionReduces: selectionReduces)
            if case .applied = result.outcome {
                performSideEffects(of: operation)
            }
            var updated = result.policy
            updated.selectionCounts = context.selectionStore.currentCounts()
            try context.policyStore.save(updated)
            record(.policyChanged, detail: operation.kind.rawValue)
            _ = await reconcile(.policyChanged, authorization: status)

            switch result.outcome {
            case .applied:
                return ChangeResult(outcome: .applied, assessment: result.assessment, policy: policyView(), monitoring: nil)
            case .scheduled(let change):
                return ChangeResult(outcome: .scheduled(change), assessment: result.assessment, policy: policyView(), monitoring: nil)
            }
        } catch {
            return ChangeResult(
                outcome: .rejected(code: "storage_failed", message: "The change could not be saved."),
                assessment: nil,
                policy: view,
                monitoring: nil
            )
        }
    }

    private func finishSelectionChange(policy: PolicyDocument, readable: Bool, outcome: SelectionOutcome) async -> SelectionSummary {
        guard let context else { return selectionSummary(outcome: .failed) }
        if readable && policy.isActivated {
            // Drops any pending reduction for the selection and records the
            // new counts. Not a reduction, so it applies immediately.
            _ = await submitVerified(.replaceSelection, selectionReduces: false)
        } else if readable {
            var updated = policy
            updated.selectionCounts = context.selectionStore.currentCounts()
            updated = StrictModeEngine.stamped(updated, now: Date())
            try? context.policyStore.save(updated)
        }
        return selectionSummary(outcome: outcome)
    }
}

// MARK: - Accountability PIN

extension AppEngine {
    func setPin(_ newPin: String, currentPin: String?) async -> PinSetResult {
        let vault = pinVault
        let result = await Task.detached(priority: .userInitiated) {
            vault.setPin(newPin, currentPin: currentPin)
        }.value
        if result == .success {
            log(.notice, "accountability", "accountability PIN set")
        }
        return result
    }
}
