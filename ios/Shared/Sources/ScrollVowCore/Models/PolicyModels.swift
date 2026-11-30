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
    /// Blocked lists besides the main one. Every list owns a named
    /// ManagedSettings store, and every store is visited on every
    /// reconciliation, so the number is kept small on purpose.
    static let maxCustomLists = 8
    static let maxListNameLength = 30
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
    /// The blocked list this schedule shields. `nil` is the main list.
    var selectionSlot: Int? = nil

    /// The slot as a number: 0 for the main list.
    var listSlot: Int { selectionSlot ?? SelectionList.mainSlot }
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

/// A named set of apps, categories and websites that schedules can shield.
///
/// The tokens themselves live in the native token store, filed under `slot`.
/// This record carries the name and the counts, which is all that is ever
/// shown or sent across the bridge. The main list (slot 0) always exists and
/// is not stored as a `SelectionList`; its counts are `selectionCounts`.
struct SelectionList: Codable, Equatable, Identifiable, Sendable {
    static let mainSlot = 0

    /// 1...`PolicyLimits.maxCustomLists`.
    var slot: Int
    var name: String
    var counts: SelectionCounts

    var id: Int { slot }

    /// Every slot a shield store exists for, the main list included.
    static var allSlots: ClosedRange<Int> { mainSlot...PolicyLimits.maxCustomLists }
}

/// What is known about how blocked lists contain one another.
///
/// The rules in this module cannot look inside a list: tokens are opaque and
/// stay in the token store. The caller, who can compare them, states which
/// lists contain everything another list contains. With nothing stated, every
/// list is treated as unrelated to every other, which is the cautious reading.
struct ListRelations: Equatable, Sendable {
    struct Pair: Hashable, Sendable {
        var smaller: Int
        var larger: Int
    }

    var pairs: Set<Pair>

    static let none = ListRelations(pairs: [])

    init(pairs: Set<Pair>) {
        self.pairs = pairs
    }

    /// From `[smaller, larger]` pairs, the form used in the shared vectors.
    init(_ raw: [[Int]]) {
        pairs = Set(raw.filter { $0.count == 2 }.map { Pair(smaller: $0[0], larger: $0[1]) })
    }

    /// True when everything `slot` shields is also shielded by `other`.
    func isCovered(_ slot: Int, by other: Int) -> Bool {
        slot == other || pairs.contains(Pair(smaller: slot, larger: other))
    }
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
        /// Replace the selection of a list with its parked pending selection.
        /// `intValue` is the slot of the list; `nil` is the main list.
        case replaceSelection
        /// Remove the accountability PIN. `boolValue == true` marks forgotten-PIN recovery.
        case removeAccountabilityPin
        /// Create a blocked list (`intValue == nil`) or rename one. `stringValue` is the name.
        case upsertSelectionList
        /// Delete the blocked list in slot `intValue`. Refused while a schedule uses it.
        case deleteSelectionList
    }

    var kind: Kind
    var schedule: FocusSchedule?
    var scheduleId: String?
    var boolValue: Bool?
    var intValue: Int?
    var stringValue: String? = nil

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

    /// A change to the selection of the main list.
    static let replaceSelection = PolicyOperation(kind: .replaceSelection, schedule: nil, scheduleId: nil, boolValue: nil, intValue: nil)

    /// A change to the selection of the list in `slot`.
    static func selectionChange(slot: Int) -> PolicyOperation {
        PolicyOperation(
            kind: .replaceSelection,
            schedule: nil,
            scheduleId: nil,
            boolValue: nil,
            intValue: slot == SelectionList.mainSlot ? nil : slot
        )
    }

    /// Pass `slot: nil` to create a list in the lowest free slot.
    static func upsertSelectionList(slot: Int?, name: String) -> PolicyOperation {
        PolicyOperation(kind: .upsertSelectionList, schedule: nil, scheduleId: nil, boolValue: nil, intValue: slot, stringValue: name)
    }

    static func deleteSelectionList(slot: Int) -> PolicyOperation {
        PolicyOperation(kind: .deleteSelectionList, schedule: nil, scheduleId: nil, boolValue: nil, intValue: slot)
    }

    /// The list a selection operation is about. Meaningless for other kinds.
    var listSlot: Int { intValue ?? SelectionList.mainSlot }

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
    /// Version 2 added blocked lists (`selectionLists`, and the
    /// `selectionSlot` of a schedule). A version 1 document is a version 2
    /// document with no custom lists, so reading one needs no conversion.
    static let currentSchemaVersion = 2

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
    /// Counts of the main list (slot 0).
    var selectionCounts: SelectionCounts
    /// The custom blocked lists.
    var selectionLists: [SelectionList] = []

    // Written out so that `init(from:)` below can tolerate documents that
    // predate a field. Declaring the keys here, and the initializer in an
    // extension, keeps the memberwise initializer.
    enum CodingKeys: String, CodingKey {
        case schemaVersion, version, updatedAt, activatedAt, strictMode, cooldownMinutes
        case denyAppRemoval, schedules, pendingChanges, selectionCounts, selectionLists
    }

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

    func selectionList(inSlot slot: Int) -> SelectionList? {
        selectionLists.first { $0.slot == slot }
    }

    /// True for the main list and for every custom list that exists.
    func hasList(inSlot slot: Int) -> Bool {
        slot == SelectionList.mainSlot || selectionLists.contains { $0.slot == slot }
    }

    /// Number of items in a list. Zero for a slot that holds no list.
    func itemCount(inSlot slot: Int) -> Int {
        if slot == SelectionList.mainSlot {
            return selectionCounts.total
        }
        return selectionList(inSlot: slot)?.counts.total ?? 0
    }

    /// "Main list", or the name the user gave a custom list.
    func listName(inSlot slot: Int) -> String {
        if slot == SelectionList.mainSlot {
            return "Main list"
        }
        return selectionList(inSlot: slot)?.name ?? "List \(slot)"
    }

    /// Slots that at least one enabled schedule shields.
    var slotsInUse: Set<Int> {
        Set(enabledSchedules.map(\.listSlot))
    }
}

extension PolicyDocument {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        version = try container.decode(Int.self, forKey: .version)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        activatedAt = try container.decodeIfPresent(Date.self, forKey: .activatedAt)
        strictMode = try container.decode(Bool.self, forKey: .strictMode)
        cooldownMinutes = try container.decode(Int.self, forKey: .cooldownMinutes)
        denyAppRemoval = try container.decode(Bool.self, forKey: .denyAppRemoval)
        schedules = try container.decode([FocusSchedule].self, forKey: .schedules)
        pendingChanges = try container.decode([PendingChange].self, forKey: .pendingChanges)
        selectionCounts = try container.decode(SelectionCounts.self, forKey: .selectionCounts)
        selectionLists = try container.decodeIfPresent([SelectionList].self, forKey: .selectionLists) ?? []
    }
}
