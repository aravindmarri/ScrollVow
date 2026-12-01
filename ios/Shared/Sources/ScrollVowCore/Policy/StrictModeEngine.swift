import Foundation

/// The verdict on a requested change.
struct ChangeAssessment: Equatable, Sendable {
    /// Empty when the change keeps or increases protection.
    var reasons: [ReductionReason]
    /// Protected minutes the change would remove in a week. With vows, the
    /// minutes removed in the coming seven days; a change can weaken a vow
    /// beyond them and still be a reduction, which its reasons say.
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
/// 7. A change waits for the longest cooldown among the owners whose
///    protection it weakens: the policy's own rules (strict mode and its
///    delay) for schedules outside any vow, and each vow's own mode and
///    cooldown for that vow. A vow in Vow mode stays strict when strict mode
///    is off, and nothing can move protection out of a vow into something
///    gentler without waiting for that vow's cooldown.
///
/// Nothing in this type reads a clock, a file or a system service: the
/// caller says which calendar day it is. No AI component is ever given a
/// reference to it.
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
        case .upsertVow, .commitVow, .endVow, .deleteVow:
            return "vow:" + (operation.targetVowId ?? "")
        case .upsertBudget, .deleteBudget:
            return "budget:" + (operation.budgetSlot.map { String($0) } ?? "")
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
    /// version, timestamp and pending list are left untouched. `today` is the
    /// calendar day (a `LocalDay` number) the change is made on; only the vow
    /// operations read it.
    static func applying(_ operation: PolicyOperation, to policy: PolicyDocument, today: Int) throws -> PolicyDocument {
        var next = policy
        switch operation.kind {
        case .upsertSchedule:
            guard var schedule = operation.schedule else { throw PolicyValidationError.missingPayload }
            schedule.name = schedule.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if schedule.selectionSlot == SelectionList.mainSlot {
                // The main list is written as "no slot".
                schedule.selectionSlot = nil
            }
            if schedule.vowId?.isEmpty == true {
                schedule.vowId = nil
            }
            try PolicyValidator.validate(schedule)
            if let vowId = schedule.vowId, let owner = next.vow(withId: vowId), owner.isFinished(today: today) {
                throw PolicyValidationError.vowFinished
            }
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
            // A paused schedule counts: it could be switched back on. So does
            // a daily budget.
            guard !next.schedules.contains(where: { $0.listSlot == slot }), next.budget(forSlot: slot) == nil else {
                throw PolicyValidationError.listInUse
            }
            next.selectionLists.removeAll { $0.slot == slot }
        case .upsertVow:
            guard var vow = operation.vow else { throw PolicyValidationError.missingPayload }
            vow.name = vow.name.trimmingCharacters(in: .whitespacesAndNewlines)
            vow.motivation = vow.motivation.trimmingCharacters(in: .whitespacesAndNewlines)
            if let index = next.vows.firstIndex(where: { $0.id == vow.id }) {
                let existing = next.vows[index]
                guard !existing.isFinished(today: today) else { throw PolicyValidationError.vowFinished }
                if existing.committedOn != nil {
                    if vow.startDay != existing.startDay && vow.startDay < today {
                        throw PolicyValidationError.vowStartInPast
                    }
                    if vow.startDay != existing.startDay && vow.startDay > today + PolicyLimits.maxVowLeadDays {
                        throw PolicyValidationError.vowStartTooFar(limit: PolicyLimits.maxVowLeadDays)
                    }
                    if let lastDay = vow.lastDay, lastDay != existing.lastDay, lastDay < today {
                        throw PolicyValidationError.vowEndInPast
                    }
                }
                // Only what the user chooses is taken from the request. Being
                // made, ending early and settling have operations of their own.
                var updated = existing
                updated.name = vow.name
                updated.motivation = vow.motivation
                updated.mode = vow.mode
                updated.startDay = vow.startDay
                updated.lastDay = vow.lastDay
                updated.cooldownMinutes = vow.cooldownMinutes
                next.vows[index] = updated
            } else {
                // A new vow is always a draft.
                vow.committedOn = nil
                vow.endedEarlyOn = nil
                vow.archivedSchedules = []
                next.vows.append(vow)
            }
        case .commitVow:
            let index = try vowIndex(for: operation, in: next)
            let vow = next.vows[index]
            guard vow.committedOn == nil else { throw PolicyValidationError.vowNotDraft }
            guard next.schedules.contains(where: { $0.isEnabled && $0.vowId == vow.id }) else {
                throw PolicyValidationError.vowHasNoSchedules
            }
            guard vow.startDay >= today else { throw PolicyValidationError.vowStartInPast }
            guard vow.startDay <= today + PolicyLimits.maxVowLeadDays else {
                throw PolicyValidationError.vowStartTooFar(limit: PolicyLimits.maxVowLeadDays)
            }
            next.vows[index].committedOn = today
        case .endVow:
            let index = try vowIndex(for: operation, in: next)
            let vow = next.vows[index]
            guard vow.committedOn != nil else { throw PolicyValidationError.vowNotCommitted }
            guard !vow.isFinished(today: today) else { throw PolicyValidationError.vowFinished }
            next.vows[index].endedEarlyOn = today
        case .deleteVow:
            let index = try vowIndex(for: operation, in: next)
            let vow = next.vows[index]
            if vow.committedOn != nil && !vow.isFinished(today: today) {
                throw PolicyValidationError.vowInForce
            }
            next.vows.remove(at: index)
            next.schedules.removeAll { $0.vowId == vow.id }
        case .upsertBudget:
            guard let budget = operation.budget else { throw PolicyValidationError.missingPayload }
            if let index = next.budgets.firstIndex(where: { $0.slot == budget.slot }) {
                next.budgets[index].minutesPerDay = budget.minutesPerDay
            } else {
                next.budgets.append(budget)
            }
        case .deleteBudget:
            guard let slot = operation.intValue else { throw PolicyValidationError.missingPayload }
            guard next.budget(forSlot: slot) != nil else { throw PolicyValidationError.budgetNotFound }
            next.budgets.removeAll { $0.slot == slot }
        }
        try PolicyValidator.validate(next)
        return next
    }

    private static func vowIndex(for operation: PolicyOperation, in policy: PolicyDocument) throws -> Int {
        guard let identifier = operation.vowId else { throw PolicyValidationError.missingPayload }
        guard let index = policy.vows.firstIndex(where: { $0.id == identifier }) else {
            throw PolicyValidationError.vowNotFound
        }
        return index
    }

    // MARK: Owners

    /// Minutes a change must wait if it weakens what `owner` protects: the
    /// policy's own schedules (owner "") or a vow.
    static func cooldownMinutes(of owner: String, in policy: PolicyDocument) -> Int {
        guard !owner.isEmpty else {
            return policy.strictMode ? policy.cooldownMinutes : 0
        }
        guard let vow = policy.vow(withId: owner), vow.committedOn != nil, vow.mode != .mindful else { return 0 }
        return vow.cooldownMinutes
    }

    /// Vows that are made and have days still to come.
    static func liveVows(in policy: PolicyDocument, today: Int) -> [Vow] {
        policy.vows.filter { $0.committedOn != nil && !$0.isFinished(today: today) }
    }

    /// Cooldowns that a change to something every vow relies on must honour:
    /// the removal guard and the accountability PIN.
    static func sharedCooldowns(in policy: PolicyDocument, today: Int) -> [Int] {
        [cooldownMinutes(of: "", in: policy)] + liveVows(in: policy, today: today).map {
            cooldownMinutes(of: $0.id, in: policy)
        }
    }

    /// The vow's days from today on, as (first, last); last `nil` is open-ended.
    private static func remainingPeriod(of vow: Vow, today: Int) -> (first: Int, last: Int?) {
        var last = vow.lastDay
        if let endedEarlyOn = vow.endedEarlyOn {
            last = min(last ?? Int.max, endedEarlyOn - 1)
        }
        return (max(vow.startDay, today), last)
    }

    /// Whether a day the vow covered, today or later, is no longer covered.
    static func periodShortened(from before: Vow, to after: Vow, today: Int) -> Bool {
        let was = remainingPeriod(of: before, today: today)
        if let last = was.last, last < was.first {
            return false
        }
        let now = remainingPeriod(of: after, today: today)
        if now.first > was.first {
            return true
        }
        guard let newLast = now.last else { return false }
        guard let oldLast = was.last else { return true }
        return newLast < oldLast
    }

    // MARK: Assessing

    /// Classifies a change without applying it.
    ///
    /// - Parameters:
    ///   - today: the calendar day (a `LocalDay` number) the change is made on.
    ///   - selectionReduces: for `.replaceSelection`, whether the new
    ///     selection drops any token the current one contains. Tokens are
    ///     opaque to this module, so the caller answers that question.
    ///   - relations: which blocked lists are known to contain which. Used to
    ///     tell whether moving time from one list to another loses anything.
    static func assess(
        _ operation: PolicyOperation,
        in policy: PolicyDocument,
        today: Int,
        selectionReduces: Bool = false,
        relations: ListRelations = .none
    ) throws -> ChangeAssessment {
        let next = try applying(operation, to: policy, today: today)
        var reasons: [ReductionReason] = []
        var cooldowns: [Int] = []
        var removedMinutes = 0

        switch operation.kind {
        case .upsertSchedule, .deleteSchedule, .upsertVow, .commitVow, .endVow, .deleteVow:
            if policy.vows.isEmpty && next.vows.isEmpty {
                // Without vows protection is the same every week, and this is
                // the comparison the app has always made. Protection is a set
                // of (minute, list) pairs: comparing minutes alone would let a
                // schedule with a short list stand in for one with a long list.
                removedMinutes = WeekCoverage.minutesRemoved(from: policy, to: next, relations: relations)
                if removedMinutes > 0 {
                    reasons.append(.coverageReduced)
                    cooldowns.append(cooldownMinutes(of: "", in: policy))
                }
            } else {
                let removal = WeekCoverage.removedByOwner(
                    from: policy,
                    to: next,
                    relations: relations,
                    today: today,
                    strictness: { document, owner in cooldownMinutes(of: owner, in: document) }
                )
                removedMinutes = removal.minutesThisWeek
                if !removal.owners.isEmpty {
                    reasons.append(.coverageReduced)
                    cooldowns += removal.owners.keys.map { cooldownMinutes(of: $0, in: policy) }
                }
            }
            if operation.kind == .upsertVow || operation.kind == .endVow,
               let identifier = operation.targetVowId,
               let before = policy.vow(withId: identifier), before.committedOn != nil,
               let after = next.vow(withId: identifier) {
                var structural: [ReductionReason] = []
                if periodShortened(from: before, to: after, today: today) {
                    structural.append(.commitmentShortened)
                }
                if after.mode.strictness < before.mode.strictness {
                    structural.append(.modeWeakened)
                }
                if after.cooldownMinutes < before.cooldownMinutes {
                    structural.append(.cooldownShortened)
                }
                if !structural.isEmpty {
                    reasons += structural
                    cooldowns.append(cooldownMinutes(of: identifier, in: policy))
                }
            }
        case .setStrictMode:
            if policy.strictMode && !next.strictMode {
                reasons.append(.strictModeDisabled)
                cooldowns.append(cooldownMinutes(of: "", in: policy))
            }
        case .setCooldownMinutes:
            if next.cooldownMinutes < policy.cooldownMinutes {
                reasons.append(.cooldownShortened)
                cooldowns.append(cooldownMinutes(of: "", in: policy))
            }
        case .setDenyAppRemoval:
            if policy.denyAppRemoval && !next.denyAppRemoval {
                reasons.append(.removalGuardDisabled)
                cooldowns += sharedCooldowns(in: policy, today: today)
            }
        case .replaceSelection:
            // Taking items off a list only weakens anything if a schedule
            // that still has days to come uses the list.
            var users = Set(policy.enabledSchedules.filter { schedule in
                guard schedule.listSlot == operation.listSlot else { return false }
                guard let vowId = schedule.vowId else { return true }
                return policy.vow(withId: vowId).map { !$0.isFinished(today: today) } ?? false
            }.map(\.owner))
            if policy.budget(forSlot: operation.listSlot) != nil {
                // A budget limits everything on its list; taking items off the
                // list frees them from it.
                users.insert("")
            }
            if selectionReduces && !users.isEmpty {
                reasons.append(.selectionReduced)
                cooldowns += users.map { cooldownMinutes(of: $0, in: policy) }
            }
        case .removeAccountabilityPin:
            reasons.append(.accountabilityPinRemoved)
            cooldowns += sharedCooldowns(in: policy, today: today)
        case .upsertSelectionList, .deleteSelectionList:
            // Naming a list shields nothing, and a list can only be deleted
            // when no schedule uses it.
            break
        case .upsertBudget:
            // A new or lower budget only adds shielding.
            if let budget = operation.budget, let before = policy.budget(forSlot: budget.slot),
               budget.minutesPerDay > before.minutesPerDay {
                reasons.append(.budgetLoosened)
                cooldowns.append(cooldownMinutes(of: "", in: policy))
            }
        case .deleteBudget:
            reasons.append(.budgetLoosened)
            cooldowns.append(cooldownMinutes(of: "", in: policy))
        }

        return ChangeAssessment(
            reasons: reasons,
            removedMinutesPerWeek: removedMinutes,
            delaySeconds: delaySeconds(for: operation, reasons: reasons, cooldowns: cooldowns, in: policy, today: today)
        )
    }

    static func delaySeconds(
        for operation: PolicyOperation,
        reasons: [ReductionReason],
        cooldowns: [Int],
        in policy: PolicyDocument,
        today: Int
    ) -> Double {
        guard policy.isActivated else { return 0 }
        if operation.isPinRecovery {
            let vowCooldowns = liveVows(in: policy, today: today).map { cooldownMinutes(of: $0.id, in: policy) }
            let minutes = ([policy.cooldownMinutes, PolicyLimits.pinRecoveryMinimumMinutes] + vowCooldowns).max()!
            return Double(minutes * 60)
        }
        guard !reasons.isEmpty else { return 0 }
        return Double((cooldowns.max() ?? 0) * 60)
    }

    // MARK: Submitting

    /// Applies the change now, or parks it behind the cooldown.
    static func submit(
        _ operation: PolicyOperation,
        to policy: PolicyDocument,
        now: Date,
        today: Int,
        selectionReduces: Bool = false,
        relations: ListRelations = .none,
        makeIdentifier: () -> String = { UUID().uuidString }
    ) throws -> SubmissionResult {
        let assessment = try assess(
            operation,
            in: policy,
            today: today,
            selectionReduces: selectionReduces,
            relations: relations
        )
        let key = targetKey(for: operation)

        var next = policy
        next.pendingChanges.removeAll { $0.targetKey == key }
        if operation.kind == .deleteSelectionList, let slot = operation.intValue {
            // A waiting change that points at the deleted list must not come
            // due against whatever list takes the slot next. Dropping a
            // waiting reduction keeps protection, so it is always safe.
            next.pendingChanges.removeAll { referencedSlot(of: $0.operation) == slot }
        }
        if operation.kind == .deleteVow, let identifier = operation.vowId {
            // The same for a vow and the schedules that went with it.
            let schedules = Set(policy.schedules.filter { $0.vowId == identifier }.map { "schedule:" + $0.id })
            next.pendingChanges.removeAll { schedules.contains($0.targetKey) }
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

        next = try applying(operation, to: next, today: today)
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
        today: Int,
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
                current = try applying(change.operation, to: current, today: today)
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
        vows: [Vow]? = nil,
        budgets: [UsageBudget]? = nil,
        now: Date
    ) throws -> PolicyDocument {
        guard !policy.isActivated else { throw StrictModeError.alreadyActivated }
        guard !schedules.isEmpty else { throw PolicyValidationError.noSchedules }

        var next = policy
        if let budgets {
            // Restoring a configuration brings its daily budgets back too.
            next.budgets = budgets
        }
        if let vows {
            // Restoring a configuration brings its vows back as they were.
            // Nothing is enforced before activation, so this loosens nothing.
            next.vows = vows.map { vow in
                var copy = vow
                copy.name = copy.name.trimmingCharacters(in: .whitespacesAndNewlines)
                copy.motivation = copy.motivation.trimmingCharacters(in: .whitespacesAndNewlines)
                return copy
            }
        }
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
        case .upsertVow:
            let name = operation.vow?.name ?? "vow"
            return "Change the vow \u{201C}\(name)\u{201D}"
        case .commitVow:
            return "Make the vow \u{201C}\(vowName(operation, in: policy))\u{201D}"
        case .endVow:
            return "End the vow \u{201C}\(vowName(operation, in: policy))\u{201D} early"
        case .deleteVow:
            return "Delete the vow \u{201C}\(vowName(operation, in: policy))\u{201D}"
        case .upsertBudget:
            let slot = operation.budgetSlot ?? SelectionList.mainSlot
            let minutes = operation.budget?.minutesPerDay ?? 0
            let verb = policy.budget(forSlot: slot) == nil ? "Limit" : "Change the daily limit of"
            return "\(verb) \u{201C}\(policy.listName(inSlot: slot))\u{201D} to \(minutes) minutes a day"
        case .deleteBudget:
            let slot = operation.budgetSlot ?? SelectionList.mainSlot
            return "Remove the daily limit of \u{201C}\(policy.listName(inSlot: slot))\u{201D}"
        }
    }

    private static func vowName(_ operation: PolicyOperation, in policy: PolicyDocument) -> String {
        operation.targetVowId.flatMap { policy.vow(withId: $0)?.name } ?? "vow"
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
