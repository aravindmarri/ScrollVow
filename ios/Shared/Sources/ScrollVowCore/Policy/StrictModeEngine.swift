import Foundation

/// The verdict on a requested change.
struct ChangeAssessment: Equatable, Sendable {
    /// Empty when the change keeps or increases protection.
    var reasons: [ReductionReason]
    /// Protected minutes per week that the change would remove.
    var removedMinutesPerWeek: Int
    /// Zero means the change applies immediately.
    var delaySeconds: Double

    var isReduction: Bool { !reasons.isEmpty }
    var willBeDelayed: Bool { delaySeconds > 0 }
}

enum SubmissionOutcome: Equatable, Sendable {
    case applied
    case scheduled(PendingChange)
}

struct SubmissionResult: Equatable, Sendable {
    var policy: PolicyDocument
    var outcome: SubmissionOutcome
    var assessment: ChangeAssessment
}

struct DueChangeResult: Equatable, Sendable {
    var policy: PolicyDocument
    var applied: [PendingChange]
    /// Changes that could no longer be applied (for example the schedule they
    /// referred to was deleted in the meantime).
    var dropped: [PendingChange]
}

enum StrictModeError: Error, Equatable, Sendable {
    case alreadyActivated

    var code: String { "already_activated" }
    var message: String { "Protection is already active. Change it from the Schedule and Settings tabs." }
}

/// Strict mode as a deterministic function of (policy, operation, time).
///
/// The rules, in full:
///
/// 1. Before protection is activated there is nothing to protect, so every
///    change applies immediately.
/// 2. A change that keeps or increases protection always applies immediately.
/// 3. With strict mode on, a change that reduces protection is parked as a
///    `PendingChange` and applies no sooner than `cooldownMinutes` later.
///    There is no code path that skips the wait - not a PIN, not the AI
///    features, not a settings reset.
/// 4. Forgotten-PIN recovery is always delayed by at least 72 hours once
///    protection is active, whether or not strict mode is on.
/// 5. At most one change may wait per target. A newer request for the same
///    target replaces the older one.
/// 6. Cancelling a pending change keeps protection, so it is always allowed.
///
/// Nothing in this type reads a clock, a file or a system service, and no AI
/// component is ever given a reference to it.
enum StrictModeEngine {
    /// Monotonic credit may fall this far short of the requirement. It absorbs
    /// the gap between creating a change and the first clock observation.
    static let dueToleranceSeconds: Double = 60

    static func targetKey(for operation: PolicyOperation) -> String {
        switch operation.kind {
        case .upsertSchedule, .deleteSchedule:
            return "schedule:" + (operation.scheduleId ?? operation.schedule?.id ?? "")
        case .setStrictMode:
            return "strictMode"
        case .setCooldownMinutes:
            return "cooldown"
        case .setDenyAppRemoval:
            return "denyAppRemoval"
        case .replaceSelection:
            // The main list keeps the key it had before lists existed.
            let slot = operation.listSlot
            return slot == SelectionList.mainSlot ? "selection" : "selection:\(slot)"
        case .removeAccountabilityPin:
            return "accountabilityPin"
        case .upsertSelectionList, .deleteSelectionList:
            return "list:" + (operation.intValue.map { String($0) } ?? "new")
        }
    }

    /// The blocked list a pending change refers to, if it refers to one.
    static func referencedSlot(of operation: PolicyOperation) -> Int? {
        switch operation.kind {
        case .replaceSelection:
            return operation.listSlot
        case .upsertSchedule:
            return operation.schedule?.listSlot
        default:
            return nil
        }
    }

    // MARK: Applying

    /// Returns the policy that results from `operation`, validated. The
    /// version, timestamp and pending list are left untouched.
    static func applying(_ operation: PolicyOperation, to policy: PolicyDocument) throws -> PolicyDocument {
        var next = policy
        switch operation.kind {
        case .upsertSchedule:
            guard var schedule = operation.schedule else { throw PolicyValidationError.missingPayload }
            schedule.name = schedule.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if schedule.selectionSlot == SelectionList.mainSlot {
                // The main list is written as "no slot".
                schedule.selectionSlot = nil
            }
            try PolicyValidator.validate(schedule)
            if let index = next.schedules.firstIndex(where: { $0.id == schedule.id }) {
                next.schedules[index] = schedule
            } else {
                next.schedules.append(schedule)
            }
        case .deleteSchedule:
            guard let identifier = operation.scheduleId else { throw PolicyValidationError.missingPayload }
            guard next.schedules.contains(where: { $0.id == identifier }) else {
                throw PolicyValidationError.scheduleNotFound
            }
            next.schedules.removeAll { $0.id == identifier }
        case .setStrictMode:
            guard let enabled = operation.boolValue else { throw PolicyValidationError.missingPayload }
            next.strictMode = enabled
        case .setCooldownMinutes:
            guard let minutes = operation.intValue else { throw PolicyValidationError.missingPayload }
            try PolicyValidator.validateCooldown(minutes)
            next.cooldownMinutes = minutes
        case .setDenyAppRemoval:
            guard let enabled = operation.boolValue else { throw PolicyValidationError.missingPayload }
            next.denyAppRemoval = enabled
        case .replaceSelection:
            // The effect lives in the token store. The caller performs it
            // when the change is applied; here only the list must exist.
            guard next.hasList(inSlot: operation.listSlot) else {
                throw PolicyValidationError.unknownSelectionList
            }
        case .removeAccountabilityPin:
            // The effect lives in the Keychain.
            break
        case .upsertSelectionList:
            guard let rawName = operation.stringValue else { throw PolicyValidationError.missingPayload }
            let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            if let slot = operation.intValue {
                guard let index = next.selectionLists.firstIndex(where: { $0.slot == slot }) else {
                    throw PolicyValidationError.unknownSelectionList
                }
                next.selectionLists[index].name = name
            } else {
                // A new list takes the lowest free slot.
                let used = Set(next.selectionLists.map(\.slot))
                guard let free = (1...PolicyLimits.maxCustomLists).first(where: { !used.contains($0) }) else {
                    throw PolicyValidationError.tooManyLists(limit: PolicyLimits.maxCustomLists)
                }
                next.selectionLists.append(SelectionList(slot: free, name: name, counts: .empty))
            }
        case .deleteSelectionList:
            guard let slot = operation.intValue else { throw PolicyValidationError.missingPayload }
            guard next.selectionLists.contains(where: { $0.slot == slot }) else {
                throw PolicyValidationError.unknownSelectionList
            }
            // A paused schedule counts: it could be switched back on.
            guard !next.schedules.contains(where: { $0.listSlot == slot }) else {
                throw PolicyValidationError.listInUse
            }
            next.selectionLists.removeAll { $0.slot == slot }
        }
        try PolicyValidator.validate(next)
        return next
    }

    // MARK: Assessing

    /// Classifies a change without applying it.
    ///
    /// - Parameters:
    ///   - selectionReduces: for `.replaceSelection`, whether the new
    ///     selection drops any token the current one contains. Tokens are
    ///     opaque to this module, so the caller answers that question.
    ///   - relations: which blocked lists are known to contain which. Used to
    ///     tell whether moving time from one list to another loses anything.
    static func assess(
        _ operation: PolicyOperation,
        in policy: PolicyDocument,
        selectionReduces: Bool = false,
        relations: ListRelations = .none
    ) throws -> ChangeAssessment {
        let next = try applying(operation, to: policy)
        var reasons: [ReductionReason] = []
        var removedMinutes = 0

        switch operation.kind {
        case .upsertSchedule, .deleteSchedule:
            // Protection is a set of (minute, list) pairs. Comparing minutes
            // alone would let a schedule with a short list stand in for one
            // with a long list.
            removedMinutes = WeekCoverage.minutesRemoved(from: policy, to: next, relations: relations)
            if removedMinutes > 0 {
                reasons.append(.coverageReduced)
            }
        case .setStrictMode:
            if policy.strictMode && !next.strictMode {
                reasons.append(.strictModeDisabled)
            }
        case .setCooldownMinutes:
            if next.cooldownMinutes < policy.cooldownMinutes {
                reasons.append(.cooldownShortened)
            }
        case .setDenyAppRemoval:
            if policy.denyAppRemoval && !next.denyAppRemoval {
                reasons.append(.removalGuardDisabled)
            }
        case .replaceSelection:
            // Taking items off a list only weakens anything if a schedule
            // that is switched on uses the list.
            if selectionReduces && policy.slotsInUse.contains(operation.listSlot) {
                reasons.append(.selectionReduced)
            }
        case .removeAccountabilityPin:
            reasons.append(.accountabilityPinRemoved)
        case .upsertSelectionList, .deleteSelectionList:
            // Naming a list shields nothing, and a list can only be deleted
            // when no schedule uses it.
            break
        }

        return ChangeAssessment(
            reasons: reasons,
            removedMinutesPerWeek: removedMinutes,
            delaySeconds: delaySeconds(for: operation, reasons: reasons, in: policy)
        )
    }

    static func delaySeconds(
        for operation: PolicyOperation,
        reasons: [ReductionReason],
        in policy: PolicyDocument
    ) -> Double {
        guard policy.isActivated else { return 0 }
        if operation.isPinRecovery {
            let minutes = max(policy.cooldownMinutes, PolicyLimits.pinRecoveryMinimumMinutes)
            return Double(minutes * 60)
        }
        guard !reasons.isEmpty, policy.strictMode else { return 0 }
        return Double(policy.cooldownMinutes * 60)
    }

    // MARK: Submitting

    /// Applies the change now, or parks it behind the cooldown.
    static func submit(
        _ operation: PolicyOperation,
        to policy: PolicyDocument,
        now: Date,
        selectionReduces: Bool = false,
        relations: ListRelations = .none,
        makeIdentifier: () -> String = { UUID().uuidString }
    ) throws -> SubmissionResult {
        let assessment = try assess(operation, in: policy, selectionReduces: selectionReduces, relations: relations)
        let key = targetKey(for: operation)

        var next = policy
        next.pendingChanges.removeAll { $0.targetKey == key }
        if operation.kind == .deleteSelectionList, let slot = operation.intValue {
            // A waiting change that points at the deleted list must not come
            // due against whatever list takes the slot next. Dropping a
            // waiting reduction keeps protection, so it is always safe.
            next.pendingChanges.removeAll { referencedSlot(of: $0.operation) == slot }
        }

        if assessment.willBeDelayed {
            let change = PendingChange(
                id: makeIdentifier(),
                operation: operation,
                targetKey: key,
                createdAt: now,
                effectiveAt: now.addingTimeInterval(assessment.delaySeconds),
                requiredElapsedSeconds: assessment.delaySeconds,
                reasons: assessment.reasons,
                summary: summary(for: operation, in: policy)
            )
            next.pendingChanges.append(change)
            return SubmissionResult(policy: stamped(next, now: now), outcome: .scheduled(change), assessment: assessment)
        }

        next = try applying(operation, to: next)
        return SubmissionResult(policy: stamped(next, now: now), outcome: .applied, assessment: assessment)
    }

    // MARK: Pending changes

    /// A change is due only when BOTH the wall clock has reached its effective
    /// time AND enough monotonic time has been credited. Moving the device
    /// clock forward satisfies the first condition but never the second.
    static func isDue(_ change: PendingChange, now: Date, creditedSeconds: Double) -> Bool {
        now >= change.effectiveAt
            && creditedSeconds + dueToleranceSeconds >= change.requiredElapsedSeconds
    }

    static func applyDueChanges(
        in policy: PolicyDocument,
        now: Date,
        credits: [String: Double]
    ) -> DueChangeResult {
        var current = policy
        var applied: [PendingChange] = []
        var dropped: [PendingChange] = []

        let ordered = policy.pendingChanges.sorted { $0.effectiveAt < $1.effectiveAt }
        for change in ordered {
            guard isDue(change, now: now, creditedSeconds: credits[change.id] ?? 0) else { continue }
            current.pendingChanges.removeAll { $0.id == change.id }
            do {
                current = try applying(change.operation, to: current)
                applied.append(change)
            } catch {
                dropped.append(change)
            }
        }

        if !applied.isEmpty || !dropped.isEmpty {
            current = stamped(current, now: now)
        }
        return DueChangeResult(policy: current, applied: applied, dropped: dropped)
    }

    /// Returns `nil` when no pending change has that identifier.
    static func cancelling(changeId: String, in policy: PolicyDocument, now: Date) -> PolicyDocument? {
        guard policy.pendingChanges.contains(where: { $0.id == changeId }) else { return nil }
        var next = policy
        next.pendingChanges.removeAll { $0.id == changeId }
        return stamped(next, now: now)
    }

    // MARK: Activation

    /// Turns the setup-mode draft into an enforced policy. Only valid once.
    static func activating(
        _ policy: PolicyDocument,
        schedules: [FocusSchedule],
        strictMode: Bool,
        cooldownMinutes: Int,
        denyAppRemoval: Bool,
        selectionLists: [SelectionList]? = nil,
        now: Date
    ) throws -> PolicyDocument {
        guard !policy.isActivated else { throw StrictModeError.alreadyActivated }
        guard !schedules.isEmpty else { throw PolicyValidationError.noSchedules }

        var next = policy
        if let selectionLists {
            // Restoring a configuration brings its lists with it.
            next.selectionLists = selectionLists.map { list in
                var copy = list
                copy.name = copy.name.trimmingCharacters(in: .whitespacesAndNewlines)
                return copy
            }
        }
        next.schedules = schedules.map { schedule in
            var copy = schedule
            copy.name = copy.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if copy.selectionSlot == SelectionList.mainSlot {
                copy.selectionSlot = nil
            }
            return copy
        }
        next.strictMode = strictMode
        next.cooldownMinutes = cooldownMinutes
        next.denyAppRemoval = denyAppRemoval
        next.pendingChanges = []
        try PolicyValidator.validate(next)
        next.activatedAt = now
        return stamped(next, now: now)
    }

    // MARK: Helpers

    static func stamped(_ policy: PolicyDocument, now: Date) -> PolicyDocument {
        var next = policy
        next.version += 1
        next.updatedAt = now
        return next
    }

    static func summary(for operation: PolicyOperation, in policy: PolicyDocument) -> String {
        switch operation.kind {
        case .upsertSchedule:
            let name = operation.schedule?.name ?? "schedule"
            if operation.schedule?.isEnabled == false {
                return "Pause \u{201C}\(name)\u{201D}"
            }
            return "Reduce \u{201C}\(name)\u{201D}"
        case .deleteSchedule:
            let name = operation.scheduleId.flatMap { policy.schedule(withId: $0)?.name } ?? "schedule"
            return "Delete \u{201C}\(name)\u{201D}"
        case .setStrictMode:
            return "Turn off strict mode"
        case .setCooldownMinutes:
            return "Shorten the change delay to \(durationText(minutes: operation.intValue ?? 0))"
        case .setDenyAppRemoval:
            return "Allow app removal during protected hours"
        case .replaceSelection:
            let slot = operation.listSlot
            if slot == SelectionList.mainSlot {
                return "Remove items from the blocked list"
            }
            return "Remove items from \u{201C}\(policy.listName(inSlot: slot))\u{201D}"
        case .removeAccountabilityPin:
            return operation.isPinRecovery ? "Reset the forgotten accountability PIN" : "Remove the accountability PIN"
        case .upsertSelectionList:
            return "Name a blocked list"
        case .deleteSelectionList:
            return "Delete a blocked list"
        }
    }

    static func durationText(minutes: Int) -> String {
        if minutes % (24 * 60) == 0 {
            let days = minutes / (24 * 60)
            return days == 1 ? "1 day" : "\(days) days"
        }
        if minutes % 60 == 0 {
            let hours = minutes / 60
            return hours == 1 ? "1 hour" : "\(hours) hours"
        }
        return "\(minutes) minutes"
    }
}
