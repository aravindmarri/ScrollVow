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
            return "A schedule still uses this list. Move the schedule to another list first."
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
        for schedule in policy.schedules {
            try validate(schedule)
            guard policy.hasList(inSlot: schedule.listSlot) else {
                throw PolicyValidationError.unknownSelectionList
            }
        }
        try validateCooldown(policy.cooldownMinutes)

        let required = ActivityPlanner.plan(for: policy).count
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
