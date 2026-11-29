import Foundation

// MARK: - Limits

/// Hard limits. Several of these mirror limits imposed by iOS itself.
enum PolicyLimits {
    /// Upper bound on the number of schedules a user can create.
    static let maxSchedules = 16
    /// Upper bound on the windows inside one schedule.
    static let maxWindowsPerSchedule = 8
    /// DeviceActivity rejects intervals shorter than fifteen minutes.
    static let minWindowMinutes = 15
    /// DeviceActivity monitors at most twenty activities per app.
    static let maxMonitoredActivities = 20
    /// ManagedSettings shields at most fifty tokens of each type at once.
    static let maxTokensPerType = 50
    static let maxNameLength = 40
    static let defaultCooldownMinutes = 24 * 60
    static let minCooldownMinutes = 60
    static let maxCooldownMinutes = 7 * 24 * 60
    /// Forgotten-PIN recovery never completes faster than this.
    static let pinRecoveryMinimumMinutes = 72 * 60
}

// MARK: - Schedules

/// A protection source. Each kind owns its own named ManagedSettings store so
/// that one source ending can never clear the shields of another.
enum ScheduleKind: String, Codable, CaseIterable, Sendable {
    case office
    case sleep
    case study
    case gym
    case custom

    var displayName: String {
        switch self {
        case .office: return "Office hours"
        case .sleep: return "Sleep"
        case .study: return "Study"
        case .gym: return "Gym"
        case .custom: return "Focus"
        }
    }
}

/// A recurring window of protected time, expressed in local wall-clock minutes.
///
/// `weekdayMask` uses bit 0 for Monday through bit 6 for Sunday and refers to
/// the day on which the window *starts*. When `endMinute <= startMinute` the
/// window runs into the following day; equal values mean a full 24 hours.
struct ScheduleWindow: Codable, Equatable, Hashable, Sendable {
    var weekdayMask: Int
    var startMinute: Int
    var endMinute: Int

    static let allWeekdaysMask = 0b111_1111
    static let minutesPerDay = 1440

    var durationMinutes: Int {
        let raw = (endMinute - startMinute + ScheduleWindow.minutesPerDay) % ScheduleWindow.minutesPerDay
        return raw == 0 ? ScheduleWindow.minutesPerDay : raw
    }

    var crossesMidnight: Bool {
        startMinute + durationMinutes > ScheduleWindow.minutesPerDay
    }

    /// Monday-based weekday indexes (0...6) on which the window starts.
    var weekdayIndexes: [Int] {
        (0..<7).filter { weekdayMask & (1 << $0) != 0 }
    }
}

struct FocusSchedule: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var kind: ScheduleKind
    var isEnabled: Bool
    var windows: [ScheduleWindow]
}

// MARK: - Selection

/// The only information about the user's selection that ever leaves the
/// native token store. Tokens themselves are opaque and stay in Swift.
struct SelectionCounts: Codable, Equatable, Sendable {
    var applications: Int
    var categories: Int
    var webDomains: Int

    static let empty = SelectionCounts(applications: 0, categories: 0, webDomains: 0)

    var isEmpty: Bool { applications == 0 && categories == 0 && webDomains == 0 }
    var total: Int { applications + categories + webDomains }
}

// MARK: - Operations

/// A requested change to the policy. Modelled as a kind plus optional payload
/// so the persisted shape stays stable and maps one-to-one onto the bridge.
struct PolicyOperation: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case upsertSchedule
        case deleteSchedule
        case setStrictMode
        case setCooldownMinutes
        case setDenyAppRemoval
        /// Replace the active selection with the parked pending selection.
        case replaceSelection
        /// Remove the accountability PIN. `boolValue == true` marks forgotten-PIN recovery.
        case removeAccountabilityPin
    }

    var kind: Kind
    var schedule: FocusSchedule?
    var scheduleId: String?
    var boolValue: Bool?
    var intValue: Int?

    static func upsertSchedule(_ schedule: FocusSchedule) -> PolicyOperation {
        PolicyOperation(kind: .upsertSchedule, schedule: schedule, scheduleId: schedule.id, boolValue: nil, intValue: nil)
    }

    static func deleteSchedule(id: String) -> PolicyOperation {
        PolicyOperation(kind: .deleteSchedule, schedule: nil, scheduleId: id, boolValue: nil, intValue: nil)
    }

    static func setStrictMode(_ enabled: Bool) -> PolicyOperation {
        PolicyOperation(kind: .setStrictMode, schedule: nil, scheduleId: nil, boolValue: enabled, intValue: nil)
    }

    static func setCooldownMinutes(_ minutes: Int) -> PolicyOperation {
        PolicyOperation(kind: .setCooldownMinutes, schedule: nil, scheduleId: nil, boolValue: nil, intValue: minutes)
    }

    static func setDenyAppRemoval(_ enabled: Bool) -> PolicyOperation {
        PolicyOperation(kind: .setDenyAppRemoval, schedule: nil, scheduleId: nil, boolValue: enabled, intValue: nil)
    }

    static let replaceSelection = PolicyOperation(kind: .replaceSelection, schedule: nil, scheduleId: nil, boolValue: nil, intValue: nil)

    static func removeAccountabilityPin(recovery: Bool) -> PolicyOperation {
        PolicyOperation(kind: .removeAccountabilityPin, schedule: nil, scheduleId: nil, boolValue: recovery, intValue: nil)
    }

    var isPinRecovery: Bool { kind == .removeAccountabilityPin && boolValue == true }
}

/// Why a change counts as weakening protection.
enum ReductionReason: String, Codable, CaseIterable, Sendable {
    case coverageReduced
    case strictModeDisabled
    case cooldownShortened
    case removalGuardDisabled
    case selectionReduced
    case accountabilityPinRemoved
}

/// A protection-reducing change that is waiting for its cooldown.
struct PendingChange: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var operation: PolicyOperation
    /// At most one pending change exists per target, e.g. `schedule:<id>`.
    var targetKey: String
    var createdAt: Date
    /// Earliest wall-clock time at which the change may apply.
    var effectiveAt: Date
    /// Monotonic seconds that must be credited before the change may apply.
    var requiredElapsedSeconds: Double
    var reasons: [ReductionReason]
    var summary: String
}

// MARK: - Policy document

/// The native source of truth for enforcement. Persisted in the App Group
/// container by `PolicyStore`; only the main app ever writes it.
struct PolicyDocument: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int
    /// Monotonically increasing; bumped on every persisted change.
    var version: Int
    var updatedAt: Date
    /// `nil` until the user confirms the review screen. While `nil` nothing is
    /// enforced and every change applies immediately (setup mode).
    var activatedAt: Date?
    var strictMode: Bool
    var cooldownMinutes: Int
    /// Opt-in hardening: ask iOS to refuse app removal during protected hours.
    var denyAppRemoval: Bool
    var schedules: [FocusSchedule]
    var pendingChanges: [PendingChange]
    var selectionCounts: SelectionCounts

    static func initial(now: Date) -> PolicyDocument {
        PolicyDocument(
            schemaVersion: currentSchemaVersion,
            version: 0,
            updatedAt: now,
            activatedAt: nil,
            strictMode: true,
            cooldownMinutes: PolicyLimits.defaultCooldownMinutes,
            denyAppRemoval: false,
            schedules: [],
            pendingChanges: [],
            selectionCounts: .empty
        )
    }

    var isActivated: Bool { activatedAt != nil }

    /// Strict gating only exists once protection has been activated.
    var isStrictGatingActive: Bool { isActivated && strictMode }

    var enabledSchedules: [FocusSchedule] { schedules.filter(\.isEnabled) }

    func schedule(withId id: String) -> FocusSchedule? {
        schedules.first { $0.id == id }
    }
}
