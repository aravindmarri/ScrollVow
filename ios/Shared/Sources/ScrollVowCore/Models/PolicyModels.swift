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
    /// Commitments, draft or made, that the policy can hold at once.
    static let maxVows = 12
    static let maxMotivationLength = 280
    /// The longest period a vow can name. An open-ended vow has no end at all.
    static let maxVowDays = 365
    /// A vow can be made to start at most this many days ahead.
    static let maxVowLeadDays = 365
    /// Every day number in a vow lies in `0...lastDayNumber` (1 January 2243),
    /// which keeps all arithmetic on days far from overflowing.
    static let lastDayNumber = 100_000
    /// No search over the calendar looks further ahead than this many days.
    /// A vow made through the operations always ends within it: it starts at
    /// most a year ahead and lasts at most a year, and the searches look a
    /// week past the end. A document that somehow holds a vow beyond it is
    /// searched only this far, so it cannot make the engine allocate without
    /// bound.
    static let horizonDays = maxVowLeadDays + maxVowDays + 7
    /// A daily usage budget, in whole minutes.
    static let minBudgetMinutes = 5
    static let maxBudgetMinutes = 720
}

/// A daily usage budget for one blocked list.
///
/// iOS counts the time spent in everything on the list and tells the monitor
/// extension when the day's total reaches the budget; from then until the
/// end of that day the list is shielded. ScrollVow never learns the usage
/// itself, only that the threshold was reached. A budget only ever adds
/// shielding: it never lifts a shield a schedule calls for.
struct UsageBudget: Codable, Equatable, Hashable, Sendable {
    /// The blocked list. 0 is the main list.
    var slot: Int
    var minutesPerDay: Int
}

// MARK: - Calendar days

/// A calendar day as a number: days since 1 January 1970, in whatever time
/// zone the day was read in. Vows are made of whole days, and a number makes
/// "the next day" and "the weekday" plain arithmetic that the Swift, Dart and
/// Python implementations can agree on exactly.
enum LocalDay {
    /// Days since 1 January 1970 for a proleptic Gregorian date. The
    /// algorithm is Howard Hinnant's `days_from_civil`.
    static func number(year: Int, month: Int, day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yearOfEra = y - era * 400
        let monthFromMarch = (month + 9) % 12
        let dayOfYear = (153 * monthFromMarch + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }

    /// The day an instant falls on, read as wall-clock time in its zone.
    static func of(_ instant: EvaluationInstant) -> Int {
        let components = WeekClock.calendar(in: instant.timeZone).dateComponents([.year, .month, .day], from: instant.date)
        return number(year: components.year ?? 1970, month: components.month ?? 1, day: components.day ?? 1)
    }

    /// Monday-based weekday (0...6). 1 January 1970 was a Thursday.
    static func weekday(_ day: Int) -> Int {
        let remainder = (day + 3) % 7
        return remainder < 0 ? remainder + 7 : remainder
    }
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
    /// The vow this schedule belongs to. `nil` follows the policy's own rules
    /// and is in force on every day.
    var vowId: String? = nil

    /// The slot as a number: 0 for the main list.
    var listSlot: Int { selectionSlot ?? SelectionList.mainSlot }

    /// Whose rules the schedule follows: its vow, or "" for the policy's own.
    var owner: String { vowId ?? "" }
}

// MARK: - Vows

/// How a vow treats a change that would weaken it. Ordered from the gentlest
/// to the strictest.
enum VowMode: String, Codable, CaseIterable, Sendable {
    /// Gentle: no cooldown. Weakening changes apply at once.
    case mindful
    /// Scheduled focus. A cooldown is optional.
    case focus
    /// No immediate way back: every weakening change waits for the cooldown.
    case vow

    var strictness: Int {
        switch self {
        case .mindful: return 0
        case .focus: return 1
        case .vow: return 2
        }
    }
}

/// A commitment: schedules, made for a period, with rules of their own.
///
/// A schedule that belongs to a vow is in force only for windows that start
/// on a day of the vow's period. A window belongs to the day it starts on, so
/// every window of a vow begins with a schedule boundary inside the vow, and
/// the last one runs to its end: protection can outlast the vow by a few
/// hours, never fall short of it.
struct Vow: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    /// Why the user made the vow, in their words. Private: never logged and
    /// never in the diagnostics file.
    var motivation: String
    var mode: VowMode
    /// First day, as a `LocalDay` number.
    var startDay: Int
    /// Last day, inclusive. `nil` is open-ended.
    var lastDay: Int?
    /// Minutes a weakening change waits. Zero for mindful; optional for focus.
    var cooldownMinutes: Int
    /// The day the vow was made. `nil` is a draft, which enforces nothing.
    var committedOn: Int?
    /// The day an early end took effect. From that day on nothing is in force.
    var endedEarlyOn: Int?
    /// Schedules filed away once the vow could no longer shield anything.
    var archivedSchedules: [FocusSchedule]

    init(
        id: String,
        name: String,
        motivation: String = "",
        mode: VowMode,
        startDay: Int,
        lastDay: Int?,
        cooldownMinutes: Int,
        committedOn: Int? = nil,
        endedEarlyOn: Int? = nil,
        archivedSchedules: [FocusSchedule] = []
    ) {
        self.id = id
        self.name = name
        self.motivation = motivation
        self.mode = mode
        self.startDay = startDay
        self.lastDay = lastDay
        self.cooldownMinutes = cooldownMinutes
        self.committedOn = committedOn
        self.endedEarlyOn = endedEarlyOn
        self.archivedSchedules = archivedSchedules
    }

    var isDraft: Bool { committedOn == nil }

    /// Whether windows that start on `day` belong to the vow's period.
    func isInForce(on day: Int) -> Bool {
        guard committedOn != nil, day >= startDay else { return false }
        if let lastDay, day > lastDay { return false }
        if let endedEarlyOn, day >= endedEarlyOn { return false }
        return true
    }

    /// Ended early, or past its last day.
    func isFinished(today: Int) -> Bool {
        if endedEarlyOn != nil { return true }
        if let lastDay { return lastDay < today }
        return false
    }

    /// The last day a window of the vow can start on, or `nil` for an
    /// open-ended vow that has not been ended.
    var lastInForceDay: Int? {
        var days: [Int] = []
        if let lastDay { days.append(lastDay) }
        if let endedEarlyOn { days.append(endedEarlyOn - 1) }
        return days.min()
    }
}

extension Vow {
    private enum CodingKeys: String, CodingKey {
        case id, name, motivation, mode, startDay, lastDay, cooldownMinutes, committedOn, endedEarlyOn
        case archivedSchedules
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        motivation = try container.decodeIfPresent(String.self, forKey: .motivation) ?? ""
        mode = try container.decode(VowMode.self, forKey: .mode)
        startDay = try container.decode(Int.self, forKey: .startDay)
        lastDay = try container.decodeIfPresent(Int.self, forKey: .lastDay)
        cooldownMinutes = try container.decode(Int.self, forKey: .cooldownMinutes)
        committedOn = try container.decodeIfPresent(Int.self, forKey: .committedOn)
        endedEarlyOn = try container.decodeIfPresent(Int.self, forKey: .endedEarlyOn)
        archivedSchedules = try container.decodeIfPresent([FocusSchedule].self, forKey: .archivedSchedules) ?? []
    }

    // Written out so that a missing end or commitment is stored as `null`,
    // the way the shared vectors and the Dart side write it.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(motivation, forKey: .motivation)
        try container.encode(mode, forKey: .mode)
        try container.encode(startDay, forKey: .startDay)
        try container.encode(lastDay, forKey: .lastDay)
        try container.encode(cooldownMinutes, forKey: .cooldownMinutes)
        try container.encode(committedOn, forKey: .committedOn)
        try container.encode(endedEarlyOn, forKey: .endedEarlyOn)
        try container.encode(archivedSchedules, forKey: .archivedSchedules)
    }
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
        /// Create a draft vow, or edit one. The payload is `vow`.
        case upsertVow
        /// Make the draft vow `vowId`.
        case commitVow
        /// End the vow `vowId` before its last day.
        case endVow
        /// Delete the vow `vowId` and its schedules: a draft, or a vow that has finished.
        case deleteVow
        /// Set the daily budget of a list. The payload is `budget`.
        case upsertBudget
        /// Remove the daily budget of the list in slot `intValue`.
        case deleteBudget
    }

    var kind: Kind
    var schedule: FocusSchedule?
    var scheduleId: String?
    var boolValue: Bool?
    var intValue: Int?
    var stringValue: String? = nil
    var vow: Vow? = nil
    var vowId: String? = nil
    var budget: UsageBudget? = nil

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

    static func upsertVow(_ vow: Vow) -> PolicyOperation {
        PolicyOperation(kind: .upsertVow, schedule: nil, scheduleId: nil, boolValue: nil, intValue: nil, vow: vow, vowId: vow.id)
    }

    static func commitVow(id: String) -> PolicyOperation {
        PolicyOperation(kind: .commitVow, schedule: nil, scheduleId: nil, boolValue: nil, intValue: nil, vowId: id)
    }

    static func endVow(id: String) -> PolicyOperation {
        PolicyOperation(kind: .endVow, schedule: nil, scheduleId: nil, boolValue: nil, intValue: nil, vowId: id)
    }

    static func deleteVow(id: String) -> PolicyOperation {
        PolicyOperation(kind: .deleteVow, schedule: nil, scheduleId: nil, boolValue: nil, intValue: nil, vowId: id)
    }

    /// The vow an operation is about, whether named or carried.
    var targetVowId: String? { vowId ?? vow?.id }

    static func upsertBudget(_ budget: UsageBudget) -> PolicyOperation {
        PolicyOperation(kind: .upsertBudget, schedule: nil, scheduleId: nil, boolValue: nil, intValue: budget.slot, budget: budget)
    }

    static func deleteBudget(slot: Int) -> PolicyOperation {
        PolicyOperation(kind: .deleteBudget, schedule: nil, scheduleId: nil, boolValue: nil, intValue: slot)
    }

    /// The list a budget operation is about.
    var budgetSlot: Int? { budget?.slot ?? intValue }
}

/// Why a change counts as weakening protection.
enum ReductionReason: String, Codable, CaseIterable, Sendable {
    case coverageReduced
    case strictModeDisabled
    case cooldownShortened
    case removalGuardDisabled
    case selectionReduced
    case accountabilityPinRemoved
    /// A vow would end sooner, or start later, than it does now.
    case commitmentShortened
    /// A vow would move to a gentler mode.
    case modeWeakened
    /// A daily budget would be raised or removed.
    case budgetLoosened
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
    /// `selectionSlot` of a schedule). Version 3 added vows (`vows`, and the
    /// `vowId` of a schedule). An older document is a newer one with none of
    /// those, so reading one needs no conversion and changes nothing that is
    /// enforced. Version 4 added daily usage budgets (`budgets`).
    static let currentSchemaVersion = 4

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
    /// Commitments, drafts included, in the order they were made.
    var vows: [Vow] = []
    /// Daily usage budgets, at most one per list.
    var budgets: [UsageBudget] = []

    // Written out so that `init(from:)` below can tolerate documents that
    // predate a field. Declaring the keys here, and the initializer in an
    // extension, keeps the memberwise initializer.
    enum CodingKeys: String, CodingKey {
        case schemaVersion, version, updatedAt, activatedAt, strictMode, cooldownMinutes
        case denyAppRemoval, schedules, pendingChanges, selectionCounts, selectionLists, vows, budgets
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

    /// Switched on and not part of a draft vow. Needs no date: a schedule of
    /// a vow that has ended still counts until the vow is settled, which errs
    /// towards keeping protection. Whether a schedule is in force on a given
    /// day is `isInForce(_:on:)`.
    var enabledSchedules: [FocusSchedule] { schedules.filter(isLive) }

    func isLive(_ schedule: FocusSchedule) -> Bool {
        guard schedule.isEnabled else { return false }
        guard let vowId = schedule.vowId else { return true }
        return vow(withId: vowId)?.committedOn != nil
    }

    func vow(withId id: String) -> Vow? {
        vows.first { $0.id == id }
    }

    func budget(forSlot slot: Int) -> UsageBudget? {
        budgets.first { $0.slot == slot }
    }

    /// Whether a window of `schedule` that starts on `day` is enforced.
    func isInForce(_ schedule: FocusSchedule, on day: Int) -> Bool {
        guard isActivated, schedule.isEnabled else { return false }
        guard let vowId = schedule.vowId else { return true }
        return vow(withId: vowId)?.isInForce(on: day) ?? false
    }

    /// The last day on which anything in the policy stops being periodic.
    var maxBoundedDay: Int? {
        vows.filter { $0.committedOn != nil }.map { $0.lastDay ?? $0.startDay }.max()
    }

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
        vows = try container.decodeIfPresent([Vow].self, forKey: .vows) ?? []
        budgets = try container.decodeIfPresent([UsageBudget].self, forKey: .budgets) ?? []
    }
}
