import FamilyControls
import Foundation

// MARK: - Selection results

enum SelectionOutcome {
    case unchanged
    case applied
    case reductionScheduled
    case pinRequired
    case cancelled
    /// A VowKey must be shown before items can be taken off this list.
    case vowKeyRequired
    case limitExceeded
    case unauthorized
    case failed
}

struct SelectionSummary {
    var slot: Int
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

    /// Whether a VowKey must be shown for this change.
    func requiresVowKey(assessment: ChangeAssessment, policy: PolicyDocument) -> Bool {
        VowKeyGate.isRequired(
            ringIsEmpty: !vowKeys.hasKeys,
            isActivated: policy.isActivated,
            isReduction: assessment.isReduction
        )
    }

    /// PBKDF2 is deliberately slow, so it runs off the main thread. Every
    /// answer except "no PIN" goes into the partner's approval history.
    func verifyPin(_ pin: String, for kind: PolicyOperation.Kind? = nil) async -> PinVerification {
        let vault = pinVault
        let method = vault.status().method
        let verification = await Task.detached(priority: .userInitiated) {
            vault.verify(pin)
        }.value
        if let result = PartnerApprovalLog.result(of: verification) {
            recordApproval(PartnerApproval(at: Date(), result: result, method: method, kind: kind))
        }
        return verification
    }

    func recordApproval(_ entry: PartnerApproval) {
        guard let context else { return }
        let saved = context.lock.withLock {
            var log = StateFiles.load(PartnerApprovalLog.self, from: context.directory.partnerApprovalsURL)
                ?? PartnerApprovalLog()
            log.append(entry)
            return StateFiles.save(log, to: context.directory.partnerApprovalsURL)
        }
        if !saved {
            log(.error, "accountability", "could not save the approval history")
        }
    }

    func partnerApprovals() -> [PartnerApproval] {
        guard let context else { return [] }
        return (StateFiles.load(PartnerApprovalLog.self, from: context.directory.partnerApprovalsURL)
            ?? PartnerApprovalLog()).newestFirst
    }

    /// Switches the partner to authenticator codes once the native setup
    /// sheet has seen the partner's app produce a matching code.
    /// The caller has verified the current credential, if any, already.
    func storePartnerSecret(_ secret: Data, confirmationCode: String) async -> PinSetResult {
        let vault = pinVault
        let result = await Task.detached(priority: .userInitiated) {
            vault.storePartnerSecret(secret, confirmationCode: confirmationCode)
        }.value
        if result == .success {
            log(.notice, "accountability", "partner codes set")
        }
        return result
    }

    /// Classifies a change without applying it.
    func preview(_ operation: PolicyOperation, selectionReduces: Bool = false) -> (assessment: ChangeAssessment?, requiresPin: Bool, requiresVowKey: Bool, error: PolicyValidationError?) {
        let view = policyView()
        do {
            let assessment = try StrictModeEngine.assess(
                operation,
                in: view.policy,
                today: view.today,
                selectionReduces: selectionReduces,
                relations: listRelations(for: view.policy)
            )
            return (
                assessment,
                requiresPin(for: operation, assessment: assessment, policy: view.policy),
                requiresVowKey(assessment: assessment, policy: view.policy),
                nil
            )
        } catch let error as PolicyValidationError {
            return (nil, false, false, error)
        } catch {
            return (nil, false, false, .missingPayload)
        }
    }

    /// The one entry point for changing the policy after activation.
    ///
    /// - Parameter pinAlreadyVerified: set by callers that have checked the
    ///   PIN themselves (the selection flow, which asks for it before the
    ///   change is built).
    func submit(
        _ operation: PolicyOperation,
        pin: String?,
        selectionReduces: Bool = false,
        pinAlreadyVerified: Bool = false
    ) async -> ChangeResult {
        guard let context else {
            return rejected("app_group_unavailable", "Shared storage is unavailable in this build.")
        }
        if operation.kind == .removeAccountabilityPin && !pinVault.isPinSet {
            return rejected("pin_not_set", "There is no accountability PIN to remove.")
        }

        // Everything that has to be waited for happens first.
        //
        // Bring the clock ledger up to date, so a change created now starts
        // with zero credited time.
        let status = await refreshAuthorization(userInitiated: false)
        context.reconciler.reconcile(trigger: .manual, enforcementAvailable: status.isApproved)

        // Is the PIN needed? This first look only decides whether to check
        // it; the decision that counts is taken again below.
        var pinVerified = pinAlreadyVerified
        do {
            let early = policyView()
            let assessment = try StrictModeEngine.assess(
                operation,
                in: early.policy,
                today: early.today,
                selectionReduces: selectionReduces,
                relations: listRelations(for: early.policy)
            )
            if !pinVerified && requiresPin(for: operation, assessment: assessment, policy: early.policy) {
                guard let pin, !pin.isEmpty else {
                    return ChangeResult(outcome: .pinRequired, assessment: assessment, policy: early, monitoring: nil)
                }
                switch await verifyPin(pin, for: operation.kind) {
                case .success, .notSet:
                    pinVerified = true
                case .incorrect(let attemptsBeforeLockout):
                    return ChangeResult(
                        outcome: .pinInvalid(attemptsBeforeLockout: attemptsBeforeLockout),
                        assessment: assessment,
                        policy: early,
                        monitoring: nil
                    )
                case .lockedOut(let seconds):
                    return ChangeResult(outcome: .pinLockedOut(seconds: seconds), assessment: assessment, policy: early, monitoring: nil)
                case .storageFailure:
                    return rejected("storage_failed", "The PIN could not be checked. Nothing was changed.", assessment: assessment)
                }
            }
        } catch {
            return rejected(error)
        }

        // Read, decide and save. Nothing is awaited between these lines, so
        // no other change can slip in between the read and the save.
        let view = policyView()
        guard view.isReadable else {
            return rejected("configuration_error", "The saved configuration could not be read. Restore it from Settings first.")
        }
        let saved: PolicyDocument
        let result: SubmissionResult
        do {
            result = try StrictModeEngine.submit(
                operation,
                to: view.policy,
                now: view.now,
                today: view.today,
                selectionReduces: selectionReduces,
                relations: listRelations(for: view.policy)
            )
            // The policy may have changed while the PIN was being checked.
            // If this change needs the PIN after all, it is not let through.
            if !pinVerified && requiresPin(for: operation, assessment: result.assessment, policy: view.policy) {
                return ChangeResult(outcome: .pinRequired, assessment: result.assessment, policy: view, monitoring: nil)
            }
            // A VowKey shown for this change is used up here, whatever the
            // outcome, so one showing never counts for two changes.
            if requiresVowKey(assessment: result.assessment, policy: view.policy) && !vowKeys.consumePresentation() {
                return ChangeResult(outcome: .vowKeyRequired, assessment: result.assessment, policy: view, monitoring: nil)
            }
            if case .applied = result.outcome {
                performSideEffects(of: operation)
            }
            saved = try save(result.policy)
        } catch {
            return rejected(error)
        }

        record(.policyChanged, detail: operation.kind.rawValue)
        recordChange(.requested(operation, assessment: result.assessment, in: view.policy, at: view.now))
        log(.notice, "policy", "\(operation.kind.rawValue): \(result.assessment.willBeDelayed ? "scheduled" : "applied")")

        var report: MonitoringReport?
        if status.isApproved {
            report = ensureMonitoring(for: saved, force: false)
        }
        _ = await reconcile(.policyChanged, authorization: status)
        await notifications.rescheduleReminders(for: saved, minutesBefore: settings.reminderMinutes)

        let outcome: ChangeOutcome
        switch result.outcome {
        case .applied:
            outcome = .applied
        case .scheduled(let change):
            outcome = .scheduled(change)
        }
        return ChangeResult(outcome: outcome, assessment: result.assessment, policy: policyView(), monitoring: report)
    }

    /// Turns the onboarding draft into an enforced policy. Also the recovery
    /// path when the stored policy can no longer be read.
    ///
    /// - Parameters:
    ///   - selectionLists: the blocked lists of a configuration that is being
    ///     restored. Their tokens are still in the token store; only the names
    ///     come from the caller.
    ///   - vows: the vows of a configuration that is being restored, as they
    ///     were recorded.
    ///   - budgets: the daily budgets of a configuration that is being
    ///     restored.
    func activate(
        schedules: [FocusSchedule],
        strictMode: Bool,
        cooldownMinutes: Int,
        denyAppRemoval: Bool,
        selectionLists: [SelectionList]?,
        vows: [Vow]? = nil,
        budgets: [UsageBudget]? = nil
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
        let counts = context.selectionStore.counts(slot: SelectionList.mainSlot)
        let usesMainList = schedules.contains { $0.listSlot == SelectionList.mainSlot }
        if usesMainList && (counts.isEmpty || runtime.voidedSlots.contains(SelectionList.mainSlot)) {
            return rejected("selection_empty", "Choose at least one app, category or website to block.")
        }

        // Read, decide and save, with nothing awaited in between.
        let view = policyView()
        let base = view.isReadable ? view.policy : PolicyDocument.initial(now: Date())
        let policy: PolicyDocument
        do {
            let activated = try StrictModeEngine.activating(
                base,
                schedules: schedules,
                strictMode: strictMode,
                cooldownMinutes: cooldownMinutes,
                denyAppRemoval: denyAppRemoval,
                selectionLists: selectionLists,
                vows: vows,
                budgets: budgets,
                now: Date()
            )
            policy = try save(activated)
        } catch {
            return rejected(error)
        }
        record(.policyChanged, detail: "activated")
        recordChange(
            ChangeRecord(
                id: UUID().uuidString,
                at: Date(),
                event: .activated,
                kind: nil,
                isPinRecovery: false,
                summary: view.isReadable ? "Protection activated" : "Configuration restored",
                reasons: [],
                delaySeconds: 0,
                targetKey: nil
            )
        )
        log(.notice, "policy", "protection activated")

        let report = ensureMonitoring(for: policy, force: true)
        _ = await reconcile(.policyChanged, authorization: status)
        await notifications.rescheduleReminders(for: policy, minutesBefore: settings.reminderMinutes)
        return ChangeResult(outcome: .applied, assessment: nil, policy: policyView(), monitoring: report)
    }

    func cancelPendingChange(id: String) async -> PolicyView {
        guard let context else { return policyView() }
        let view = policyView()
        guard view.isReadable,
              let change = view.policy.pendingChanges.first(where: { $0.id == id }),
              let updated = StrictModeEngine.cancelling(changeId: id, in: view.policy, now: Date()) else {
            return view
        }
        let saved: PolicyDocument
        do {
            saved = try save(updated)
        } catch {
            log(.error, "policy", "could not save after cancelling a pending change")
            return view
        }
        if change.operation.kind == .replaceSelection {
            context.selectionStore.remove(slot: change.operation.listSlot, .pending)
        }
        record(.policyChanged, detail: "pending_cancelled")
        recordChange(.resolved(change, as: .cancelled, at: Date()))
        await notifications.syncPendingChangeNotifications(for: saved, now: Date())
        return policyView()
    }

    /// Re-registers monitoring for the current policy. Idempotent.
    func registerSchedules() async -> MonitoringReport {
        let status = await refreshAuthorization(userInitiated: false)
        let view = policyView()
        guard status.isApproved else {
            return MonitoringReport(
                requested: ActivityPlanner.activityNames(for: view.policy).count,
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
        // Registering is what a missed boundary calls for, so the count
        // starts again.
        updateRuntime { runtime, _ in runtime.missedBoundaries = 0 }
        return report
    }
}

// MARK: - Selection

extension AppEngine {
    func selectionSummary(slot: Int, outcome: SelectionOutcome = .unchanged, message: String? = nil) -> SelectionSummary {
        guard let context else {
            return SelectionSummary(
                slot: slot,
                counts: .empty,
                hasPendingReduction: false,
                pendingEffectiveAt: nil,
                hasDraft: false,
                voidedByRevocation: false,
                outcome: outcome,
                message: message
            )
        }
        let key = StrictModeEngine.targetKey(for: .selectionChange(slot: slot))
        let pending = policyView().policy.pendingChanges.first { $0.targetKey == key }
        return SelectionSummary(
            slot: slot,
            counts: context.selectionStore.counts(slot: slot),
            hasPendingReduction: pending != nil,
            pendingEffectiveAt: pending?.effectiveAt,
            hasDraft: context.selectionStore.exists(slot: slot, .draft),
            voidedByRevocation: runtime.voidedSlots.contains(slot),
            outcome: outcome,
            message: message
        )
    }

    /// Shows Apple's picker for one blocked list and applies the result under
    /// the strict-mode rules: additions take effect at once, removals wait.
    func presentPicker(slot: Int) async -> SelectionSummary {
        guard let context else {
            return selectionSummary(slot: slot, outcome: .failed, message: "Shared storage is unavailable in this build.")
        }
        guard policyView().policy.hasList(inSlot: slot) else {
            return selectionSummary(slot: slot, outcome: .failed, message: PolicyValidationError.unknownSelectionList.message)
        }
        let status = await refreshAuthorization(userInitiated: false)
        guard status.isApproved else {
            return selectionSummary(slot: slot, outcome: .unauthorized, message: status.detail)
        }

        let store = context.selectionStore
        let initial: FamilyActivitySelection
        if runtime.voidedSlots.contains(slot) {
            initial = FamilyActivitySelection()
        } else {
            // Start from what the user last asked for, if a reduction is waiting.
            initial = store.load(slot: slot, .draft)
                ?? store.load(slot: slot, .pending)
                ?? store.load(slot: slot)
                ?? FamilyActivitySelection()
        }

        guard let proposed = await picker.present(initial: initial) else {
            return selectionSummary(slot: slot, outcome: .cancelled)
        }
        if SelectionStore.exceedsSystemLimits(proposed) {
            return selectionSummary(
                slot: slot,
                outcome: .limitExceeded,
                message: "iOS can shield at most \(PolicyLimits.maxTokensPerType) apps, \(PolicyLimits.maxTokensPerType) categories and \(PolicyLimits.maxTokensPerType) websites at once. Choose whole categories instead of many single apps."
            )
        }

        // The picker can stay open for a long time. Everything is read again
        // now that it has closed.
        let view = policyView()
        let policy = view.policy
        guard policy.hasList(inSlot: slot) else {
            return selectionSummary(slot: slot, outcome: .failed, message: PolicyValidationError.unknownSelectionList.message)
        }
        let voided = runtime.voidedSlots.contains(slot)
        let current = voided ? FamilyActivitySelection() : (store.load(slot: slot) ?? FamilyActivitySelection())
        let removesItems = !voided && SelectionStore.isReduction(from: current, to: proposed)
        let unchanged = !voided && SelectionStore.isEqual(current, proposed)
        // Removals only have to wait when a schedule that is switched on
        // shields this list, or a daily budget watches it. The strict-mode
        // engine applies the same rule.
        let inUse = policy.slotsInUse.contains(slot) || policy.budget(forSlot: slot) != nil
        let mustWait = removesItems && policy.isActivated && inUse

        do {
            if !mustWait {
                // Nothing is being taken away from anything in force.
                if unchanged && !store.exists(slot: slot, .pending) && !store.exists(slot: slot, .draft) {
                    return selectionSummary(slot: slot, outcome: .unchanged)
                }
                try store.save(proposed, slot: slot)
                store.remove(slot: slot, .pending)
                store.remove(slot: slot, .draft)
                if voided {
                    updateRuntime { runtime, _ in runtime.voidedSlots.removeAll { $0 == slot } }
                }
                return await finishSelectionChange(slot: slot, readable: view.isReadable, activated: policy.isActivated)
            }

            // Some items are being removed. Additions still apply now.
            let combined = SelectionStore.union(current, proposed)
            if !SelectionStore.exceedsSystemLimits(combined) && !SelectionStore.isEqual(combined, current) {
                try store.save(combined, slot: slot)
            }

            let operation = PolicyOperation.selectionChange(slot: slot)
            let assessment = try StrictModeEngine.assess(operation, in: policy, today: view.today, selectionReduces: true)
            if requiresPin(for: operation, assessment: assessment, policy: policy) {
                try store.save(proposed, slot: slot, to: .draft)
                _ = await reconcile(.policyChanged, authorization: status)
                return selectionSummary(slot: slot, outcome: .pinRequired)
            }
            return await scheduleSelectionReduction(proposed, slot: slot)
        } catch {
            log(.error, "selection", "could not save the selection")
            return selectionSummary(slot: slot, outcome: .failed, message: "The selection could not be saved.")
        }
    }

    /// Commits the draft parked by `presentPicker` once the PIN is supplied.
    func commitSelectionDraft(slot: Int, pin: String?) async -> ChangeResult {
        guard let context, let draft = context.selectionStore.load(slot: slot, .draft) else {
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
        switch await verifyPin(pin, for: .replaceSelection) {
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

        let summary = await scheduleSelectionReduction(draft, slot: slot)
        guard summary.outcome != .failed else {
            return ChangeResult(
                outcome: .rejected(code: "storage_failed", message: summary.message ?? "The selection change could not be scheduled."),
                assessment: nil,
                policy: policyView(),
                monitoring: nil
            )
        }
        context.selectionStore.remove(slot: slot, .draft)
        let updated = policyView()
        let key = StrictModeEngine.targetKey(for: .selectionChange(slot: slot))
        if let change = updated.policy.pendingChanges.first(where: { $0.targetKey == key }) {
            return ChangeResult(outcome: .scheduled(change), assessment: nil, policy: updated, monitoring: nil)
        }
        return ChangeResult(outcome: .applied, assessment: nil, policy: updated, monitoring: nil)
    }

    /// Parks `proposed` as the pending selection of a list and submits the
    /// change. With strict mode off the engine applies it immediately, which
    /// promotes it.
    private func scheduleSelectionReduction(_ proposed: FamilyActivitySelection, slot: Int) async -> SelectionSummary {
        guard let context else { return selectionSummary(slot: slot, outcome: .failed) }
        do {
            try context.selectionStore.save(proposed, slot: slot, to: .pending)
        } catch {
            return selectionSummary(slot: slot, outcome: .failed, message: "The selection could not be saved.")
        }
        // The PIN, when one is needed, has already been checked by the caller.
        let result = await submit(.selectionChange(slot: slot), pin: nil, selectionReduces: true, pinAlreadyVerified: true)
        switch result.outcome {
        case .scheduled:
            return selectionSummary(slot: slot, outcome: .reductionScheduled)
        case .applied:
            return selectionSummary(slot: slot, outcome: .applied)
        case .vowKeyRequired:
            // Nothing is parked: the user shows a key and chooses again.
            context.selectionStore.remove(slot: slot, .pending)
            return selectionSummary(slot: slot, outcome: .vowKeyRequired)
        default:
            context.selectionStore.remove(slot: slot, .pending)
            return selectionSummary(slot: slot, outcome: .failed, message: "The selection change could not be scheduled.")
        }
    }

    /// Records a selection change that takes nothing away: the counts are
    /// refreshed and any reduction that was waiting for this list is dropped.
    private func finishSelectionChange(slot: Int, readable: Bool, activated: Bool) async -> SelectionSummary {
        if readable && activated {
            let result = await submit(.selectionChange(slot: slot), pin: nil, selectionReduces: false, pinAlreadyVerified: true)
            if case .rejected(_, let message) = result.outcome {
                return selectionSummary(slot: slot, outcome: .failed, message: message)
            }
        } else if readable {
            // Setup mode: nothing is enforced yet, so the counts are simply
            // recorded.
            do {
                _ = try save(StrictModeEngine.stamped(policyView().policy, now: Date()))
            } catch {
                log(.error, "selection", "could not record the new selection")
                return selectionSummary(slot: slot, outcome: .failed, message: "The selection could not be saved.")
            }
        }
        return selectionSummary(slot: slot, outcome: .applied)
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
