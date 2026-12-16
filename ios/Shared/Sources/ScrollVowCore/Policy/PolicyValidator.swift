import Foundation

/// A rule the proposed policy breaks. Each case carries a stable `code` that
/// crosses the bridge, plus a message suitable for showing to the user.
enum PolicyValidationError: Error, Equatable, Sendable {
    case invalidIdentifier
    case emptyName
    case nameTooLong(limit: Int)
    case noWindows
    case tooManyWindows(limit: Int)
    case noWeekdays
    case invalidWeekdayMask
    case invalidTime
    case windowTooShort(minimumMinutes: Int)
    case tooManySchedules(limit: Int)
    case duplicateScheduleId
    case tooManyActivities(required: Int, limit: Int)
    case cooldownOutOfRange(minimum: Int, maximum: Int)
    case scheduleNotFound
    case missingPayload
    case noSchedules
    case tooManyLists(limit: Int)
    case invalidListSlot
    case emptyListName
    case listNameTooLong(limit: Int)
    case duplicateListSlot
    case duplicateListName
    case unknownSelectionList
    case listInUse
    case invalidBudget(minimum: Int, maximum: Int)
    case duplicateBudget
    case budgetNotFound
    case tooManyVows(limit: Int)
    case invalidVowIdentifier
    case emptyVowName
    case vowNameTooLong(limit: Int)
    case motivationTooLong(limit: Int)
    case invalidVowCooldown
    case invalidVowPeriod
    case vowTooLong(limit: Int)
    case duplicateVowId
    case unknownVow
    case vowNotFound
    case vowNotDraft
    case vowNotCommitted
    case vowHasNoSchedules
    case vowStartInPast
    case vowStartTooFar(limit: Int)
    case vowEndInPast
    case vowFinished
    case vowInForce

    var code: String {
        switch self {
        case .invalidIdentifier: return "invalid_identifier"
        case .emptyName: return "empty_name"
        case .nameTooLong: return "name_too_long"
        case .noWindows: return "no_windows"
        case .tooManyWindows: return "too_many_windows"
        case .noWeekdays: return "no_weekdays"
        case .invalidWeekdayMask: return "invalid_weekday_mask"
        case .invalidTime: return "invalid_time"
        case .windowTooShort: return "window_too_short"
        case .tooManySchedules: return "too_many_schedules"
        case .duplicateScheduleId: return "duplicate_schedule_id"
        case .tooManyActivities: return "too_many_activities"
        case .cooldownOutOfRange: return "cooldown_out_of_range"
        case .scheduleNotFound: return "schedule_not_found"
        case .missingPayload: return "missing_payload"
        case .noSchedules: return "no_schedules"
        case .tooManyLists: return "too_many_lists"
        case .invalidListSlot: return "invalid_list_slot"
        case .emptyListName: return "empty_list_name"
        case .listNameTooLong: return "list_name_too_long"
        case .duplicateListSlot: return "duplicate_list_slot"
        case .duplicateListName: return "duplicate_list_name"
        case .unknownSelectionList: return "unknown_selection_list"
        case .listInUse: return "list_in_use"
        case .invalidBudget: return "invalid_budget"
        case .duplicateBudget: return "duplicate_budget"
        case .budgetNotFound: return "budget_not_found"
        case .tooManyVows: return "too_many_vows"
        case .invalidVowIdentifier: return "invalid_vow_identifier"
        case .emptyVowName: return "empty_vow_name"
        case .vowNameTooLong: return "vow_name_too_long"
        case .motivationTooLong: return "motivation_too_long"
        case .invalidVowCooldown: return "invalid_vow_cooldown"
        case .invalidVowPeriod: return "invalid_vow_period"
        case .vowTooLong: return "vow_too_long"
        case .duplicateVowId: return "duplicate_vow_id"
        case .unknownVow: return "unknown_vow"
        case .vowNotFound: return "vow_not_found"
        case .vowNotDraft: return "vow_not_draft"
        case .vowNotCommitted: return "vow_not_committed"
        case .vowHasNoSchedules: return "vow_has_no_schedules"
        case .vowStartInPast: return "vow_start_in_past"
        case .vowStartTooFar: return "vow_start_too_far"
        case .vowEndInPast: return "vow_end_in_past"
        case .vowFinished: return "vow_finished"
        case .vowInForce: return "vow_in_force"
        }
    }

    var message: String {
        switch self {
        case .invalidIdentifier:
            return "The schedule has no valid identifier."
        case .emptyName:
            return "Give the schedule a name."
        case .nameTooLong(let limit):
            return "Schedule names can be at most \(limit) characters."
        case .noWindows:
            return "Add at least one time window."
        case .tooManyWindows(let limit):
            return "A schedule can have at most \(limit) time windows."
        case .noWeekdays:
            return "Choose at least one day for every time window."
        case .invalidWeekdayMask:
            return "A time window refers to a day that does not exist."
        case .invalidTime:
            return "A time window has a start or end outside the day."
        case .windowTooShort(let minimum):
            return "iOS cannot monitor windows shorter than \(minimum) minutes."
        case .tooManySchedules(let limit):
            return "You can have at most \(limit) schedules."
        case .duplicateScheduleId:
            return "Two schedules share the same identifier."
        case .tooManyActivities(let required, let limit):
            return "These schedules need \(required) distinct start/end time pairs, but iOS can monitor at most \(limit). Reuse the same times on more days, or remove a window."
        case .cooldownOutOfRange(let minimum, let maximum):
            return "The change delay must be between \(minimum / 60) hours and \(maximum / 60 / 24) days."
        case .scheduleNotFound:
            return "That schedule no longer exists."
        case .missingPayload:
            return "The request is missing required information."
        case .noSchedules:
            return "Add at least one schedule before activating protection."
        case .tooManyLists(let limit):
            return "You can have at most \(limit) blocked lists besides the main one."
        case .invalidListSlot:
            return "A blocked list has no valid place to be stored."
        case .emptyListName:
            return "Give the list a name."
        case .listNameTooLong(let limit):
            return "List names can be at most \(limit) characters."
        case .duplicateListSlot:
            return "Two blocked lists share the same place."
        case .duplicateListName:
            return "Another list already has that name."
        case .unknownSelectionList:
            return "That blocked list no longer exists."
        case .listInUse:
            return "A schedule or a daily limit still uses this list. Move the schedule, or remove the limit, first."
        case .invalidBudget(let minimum, let maximum):
            return "A daily limit must be between \(minimum) minutes and \(maximum / 60) hours."
        case .duplicateBudget:
            return "A list can have only one daily limit."
        case .budgetNotFound:
            return "That list has no daily limit."
        case .tooManyVows(let limit):
            return "You can have at most \(limit) vows. Delete a finished one first."
        case .invalidVowIdentifier:
            return "The vow has no valid identifier."
        case .emptyVowName:
            return "Give the vow a name."
        case .vowNameTooLong(let limit):
            return "Vow names can be at most \(limit) characters."
        case .motivationTooLong(let limit):
            return "Keep your reason to \(limit) characters."
        case .invalidVowCooldown:
            return "Mindful vows have no delay, Focus vows may have one of 1 hour to 7 days, and Vow mode needs one of 1 hour to 7 days."
        case .invalidVowPeriod:
            return "A vow cannot end before it starts."
        case .vowTooLong(let limit):
            return "A vow can last at most \(limit) days. For longer, make it open-ended."
        case .duplicateVowId:
            return "Two vows share the same identifier."
        case .unknownVow:
            return "A schedule belongs to a vow that does not exist."
        case .vowNotFound:
            return "That vow no longer exists."
        case .vowNotDraft:
            return "This vow has already been made."
        case .vowNotCommitted:
            return "This vow is still a draft. Delete it instead."
        case .vowHasNoSchedules:
            return "Add at least one schedule that is switched on before making the vow."
        case .vowStartInPast:
            return "A vow cannot start on a day that has passed. Choose today or a later day."
        case .vowStartTooFar(let limit):
            return "A vow can start at most \(limit) days from today."
        case .vowEndInPast:
            return "A vow cannot end on a day that has passed. To stop it now, end it early."
        case .vowFinished:
            return "This vow has finished and can no longer be changed."
        case .vowInForce:
            return "This vow is still in force. End it early first; it is deleted once it has finished."
        }
    }
}

enum PolicyValidator {
    static func validate(_ schedule: FocusSchedule) throws {
        guard !schedule.id.isEmpty, schedule.id.count <= 64 else {
            throw PolicyValidationError.invalidIdentifier
        }
        let trimmedName = schedule.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { throw PolicyValidationError.emptyName }
        guard trimmedName.count <= PolicyLimits.maxNameLength else {
            throw PolicyValidationError.nameTooLong(limit: PolicyLimits.maxNameLength)
        }
        guard !schedule.windows.isEmpty else { throw PolicyValidationError.noWindows }
        guard schedule.windows.count <= PolicyLimits.maxWindowsPerSchedule else {
            throw PolicyValidationError.tooManyWindows(limit: PolicyLimits.maxWindowsPerSchedule)
        }
        for window in schedule.windows {
            try validate(window)
        }
    }

    static func validate(_ window: ScheduleWindow) throws {
        guard window.weekdayMask != 0 else { throw PolicyValidationError.noWeekdays }
        guard window.weekdayMask > 0, window.weekdayMask <= ScheduleWindow.allWeekdaysMask else {
            throw PolicyValidationError.invalidWeekdayMask
        }
        let validMinutes = 0..<ScheduleWindow.minutesPerDay
        guard validMinutes.contains(window.startMinute), validMinutes.contains(window.endMinute) else {
            throw PolicyValidationError.invalidTime
        }
        guard window.durationMinutes >= PolicyLimits.minWindowMinutes else {
            throw PolicyValidationError.windowTooShort(minimumMinutes: PolicyLimits.minWindowMinutes)
        }
    }

    static func validate(_ policy: PolicyDocument) throws {
        guard policy.schedules.count <= PolicyLimits.maxSchedules else {
            throw PolicyValidationError.tooManySchedules(limit: PolicyLimits.maxSchedules)
        }
        guard Set(policy.schedules.map(\.id)).count == policy.schedules.count else {
            throw PolicyValidationError.duplicateScheduleId
        }
        try validate(policy.selectionLists)
        try validate(policy.vows)
        for schedule in policy.schedules {
            try validate(schedule)
            guard policy.hasList(inSlot: schedule.listSlot) else {
                throw PolicyValidationError.unknownSelectionList
            }
            if let vowId = schedule.vowId, policy.vow(withId: vowId) == nil {
                throw PolicyValidationError.unknownVow
            }
        }
        for budget in policy.budgets {
            guard policy.hasList(inSlot: budget.slot) else {
                throw PolicyValidationError.unknownSelectionList
            }
            guard (PolicyLimits.minBudgetMinutes...PolicyLimits.maxBudgetMinutes).contains(budget.minutesPerDay) else {
                throw PolicyValidationError.invalidBudget(
                    minimum: PolicyLimits.minBudgetMinutes,
                    maximum: PolicyLimits.maxBudgetMinutes
                )
            }
        }
        guard Set(policy.budgets.map(\.slot)).count == policy.budgets.count else {
            throw PolicyValidationError.duplicateBudget
        }
        try validateCooldown(policy.cooldownMinutes)

        let required = ActivityPlanner.activityNames(for: policy).count
        guard required <= PolicyLimits.maxMonitoredActivities else {
            throw PolicyValidationError.tooManyActivities(
                required: required,
                limit: PolicyLimits.maxMonitoredActivities
            )
        }
    }

    /// The rules for the set of custom blocked lists as a whole.
    static func validate(_ lists: [SelectionList]) throws {
        guard lists.count <= PolicyLimits.maxCustomLists else {
            throw PolicyValidationError.tooManyLists(limit: PolicyLimits.maxCustomLists)
        }
        for list in lists {
            guard (1...PolicyLimits.maxCustomLists).contains(list.slot) else {
                throw PolicyValidationError.invalidListSlot
            }
            try validateListName(list.name)
        }
        guard Set(lists.map(\.slot)).count == lists.count else {
            throw PolicyValidationError.duplicateListSlot
        }
        guard Set(lists.map { normalizedListName($0.name) }).count == lists.count else {
            throw PolicyValidationError.duplicateListName
        }
    }

    /// The rules for the vows as a whole. Dates relative to today are checked
    /// by the operations that need them, which know what today is.
    static func validate(_ vows: [Vow]) throws {
        guard vows.count <= PolicyLimits.maxVows else {
            throw PolicyValidationError.tooManyVows(limit: PolicyLimits.maxVows)
        }
        for vow in vows {
            guard !vow.id.isEmpty, vow.id.count <= 64 else {
                throw PolicyValidationError.invalidVowIdentifier
            }
            let name = vow.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { throw PolicyValidationError.emptyVowName }
            guard name.count <= PolicyLimits.maxNameLength else {
                throw PolicyValidationError.vowNameTooLong(limit: PolicyLimits.maxNameLength)
            }
            guard vow.motivation.trimmingCharacters(in: .whitespacesAndNewlines).count <= PolicyLimits.maxMotivationLength else {
                throw PolicyValidationError.motivationTooLong(limit: PolicyLimits.maxMotivationLength)
            }
            let inRange = (PolicyLimits.minCooldownMinutes...PolicyLimits.maxCooldownMinutes).contains(vow.cooldownMinutes)
            let allowed: Bool
            switch vow.mode {
            case .mindful: allowed = vow.cooldownMinutes == 0
            case .focus: allowed = vow.cooldownMinutes == 0 || inRange
            case .vow: allowed = inRange
            }
            guard allowed else { throw PolicyValidationError.invalidVowCooldown }
            let days = [vow.startDay, vow.lastDay, vow.committedOn, vow.endedEarlyOn].compactMap { $0 }
            guard days.allSatisfy({ (0...PolicyLimits.lastDayNumber).contains($0) }) else {
                throw PolicyValidationError.invalidVowPeriod
            }
            if let lastDay = vow.lastDay {
                guard lastDay >= vow.startDay else { throw PolicyValidationError.invalidVowPeriod }
                guard lastDay - vow.startDay + 1 <= PolicyLimits.maxVowDays else {
                    throw PolicyValidationError.vowTooLong(limit: PolicyLimits.maxVowDays)
                }
            }
        }
        guard Set(vows.map(\.id)).count == vows.count else {
            throw PolicyValidationError.duplicateVowId
        }
    }

    static func validateListName(_ name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw PolicyValidationError.emptyListName }
        guard trimmed.count <= PolicyLimits.maxListNameLength else {
            throw PolicyValidationError.listNameTooLong(limit: PolicyLimits.maxListNameLength)
        }
    }

    /// Names are compared without regard to case or surrounding space.
    static func normalizedListName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func validateCooldown(_ minutes: Int) throws {
        guard (PolicyLimits.minCooldownMinutes...PolicyLimits.maxCooldownMinutes).contains(minutes) else {
            throw PolicyValidationError.cooldownOutOfRange(
                minimum: PolicyLimits.minCooldownMinutes,
                maximum: PolicyLimits.maxCooldownMinutes
            )
        }
    }
}

/// One DeviceActivity registration: a daily repeating interval.
struct MonitoredWindow: Hashable, Comparable, Sendable {
    var startMinute: Int
    var endMinute: Int

    var activityName: String {
        ActivityPlanner.activityPrefix + MonitoredWindow.pad(startMinute) + "." + MonitoredWindow.pad(endMinute)
    }

    static func < (lhs: MonitoredWindow, rhs: MonitoredWindow) -> Bool {
        (lhs.startMinute, lhs.endMinute) < (rhs.startMinute, rhs.endMinute)
    }

    /// Zero-padded to four digits so activity names sort chronologically.
    private static func pad(_ minute: Int) -> String {
        let text = String(minute)
        return String(repeating: "0", count: max(0, 4 - text.count)) + text
    }
}

/// Turns schedules into the smallest set of DeviceActivity registrations.
///
/// iOS monitors at most twenty activities per app, so we do not register one
/// activity per schedule and weekday. Instead each *distinct start/end pair* is
/// registered once as a daily repeating interval. An activity is only a wake-up
/// call: whenever one fires, the monitor extension re-evaluates the entire
/// policy (including weekdays) and brings every shield in line with it.
enum ActivityPlanner {
    static let activityPrefix = "sv.w."
    /// The one daily activity that carries every budget, as its events.
    static let budgetActivityName = "sv.b.daily"
    static let budgetEventPrefix = "sv.b."

    /// Every DeviceActivity activity the policy needs, by name: the windows,
    /// sorted, then the budget activity when there are budgets.
    static func activityNames(for policy: PolicyDocument) -> [String] {
        plan(for: policy).map(\.activityName) + (policy.budgets.isEmpty ? [] : [budgetActivityName])
    }

    static func budgetEventName(slot: Int) -> String {
        budgetEventPrefix + String(slot)
    }

    /// The list a budget event is about, or `nil` for any other name.
    static func budgetSlot(fromEvent name: String) -> Int? {
        guard name.hasPrefix(budgetEventPrefix), name != budgetActivityName else { return nil }
        return Int(name.dropFirst(budgetEventPrefix.count))
    }

    /// True for every activity name ScrollVow registers.
    static func isOurs(_ name: String) -> Bool {
        name.hasPrefix(activityPrefix) || name == budgetActivityName
    }

    static func plan(for policy: PolicyDocument) -> [MonitoredWindow] {
        var windows = Set<MonitoredWindow>()
        for schedule in policy.enabledSchedules {
            for window in schedule.windows {
                windows.insert(monitoredWindow(for: window))
            }
        }
        return windows.sorted()
    }

    static func monitoredWindow(for window: ScheduleWindow) -> MonitoredWindow {
        if window.durationMinutes == ScheduleWindow.minutesPerDay {
            // DeviceActivity cannot express a zero-length (start == end) daily
            // interval. Register one that is a single minute short; the start
            // and end callbacks still re-evaluate the full policy, which keeps
            // the shield in place across the one-minute seam.
            let end = (window.startMinute + ScheduleWindow.minutesPerDay - 1) % ScheduleWindow.minutesPerDay
            return MonitoredWindow(startMinute: window.startMinute, endMinute: end)
        }
        return MonitoredWindow(startMinute: window.startMinute, endMinute: window.endMinute)
    }
}
