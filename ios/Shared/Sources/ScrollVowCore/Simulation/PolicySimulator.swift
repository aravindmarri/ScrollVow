import Foundation

// MARK: - Input

/// One calendar day handed to the simulator.
///
/// The simulator itself knows nothing about time zones. Whoever calls it works
/// out, from the real time zone, whether the clocks change on a day, and says
/// so here. That keeps the rules below free of any time-zone database, which
/// is what lets the same cases be replayed in Swift, Dart and Python.
struct SimulationDay: Codable, Equatable, Sendable {
    /// Monday-based weekday index, 0...6.
    var weekday: Int
    /// `[from, to)` wall-clock minutes that do not happen (clocks go forward).
    var skipped: [Int]?
    /// `[from, to)` wall-clock minutes that happen twice (clocks go back).
    var repeated: [Int]?
    /// The date, as a `LocalDay` number. Vows need it: without it only the
    /// weekday is known, and every schedule is treated as in force.
    var day: Int?

    init(weekday: Int, skipped: [Int]? = nil, repeated: [Int]? = nil, day: Int? = nil) {
        self.weekday = weekday
        self.skipped = skipped
        self.repeated = repeated
        self.day = day
    }
}

/// A pending change, placed on the simulated days at the earliest moment it
/// may apply.
struct SimulationChange: Codable, Equatable, Sendable {
    var id: String
    var dayIndex: Int
    var minuteOfDay: Int
    /// `nil` for a change that does not alter the policy document (a PIN
    /// removal, say). It is still marked on the timeline.
    var operation: PolicyOperation?
}

// MARK: - Output

struct SimulationSegment: Codable, Equatable, Sendable {
    var startMinute: Int
    var endMinute: Int
    var scheduleIds: [String]
    var kinds: [ScheduleKind]
    var slots: [Int]
}

struct SimulatedDay: Codable, Equatable, Sendable {
    var weekday: Int
    /// 1440, or less or more on a day the clocks change.
    var lengthMinutes: Int
    var protectedMinutes: Int
    /// Stretches of wall-clock time with the same schedules active.
    var segments: [SimulationSegment]
}

struct SimulationMarker: Codable, Equatable, Sendable {
    var changeId: String
    var dayIndex: Int
    var minuteOfDay: Int
    /// False for changes that leave the timetable alone, and for changes that
    /// can no longer be applied.
    var altersTimeline: Bool
}

enum SimulationNoteCode: String, Codable, Sendable {
    case changeDropped = "change_dropped"
    case clocksSkipAhead = "dst_skipped"
    case clocksFallBack = "dst_repeated"
    case nothingScheduled = "nothing_scheduled"
    case alwaysOn = "always_on"
    case overlapExtends = "overlap_extends"
    case shortGap = "short_gap"
    case redundantSchedule = "redundant_schedule"
    case listEmpty = "list_empty"
    case capacityHigh = "capacity_high"
    case vowStarts = "vow_starts"
    case vowEnds = "vow_ends"
    case budgetLimit = "budget_limit"
}

/// Something worth pointing out about a simulated policy. Facts only: the
/// sentence a person reads is composed by the interface.
struct SimulationNote: Codable, Equatable, Sendable {
    var code: SimulationNoteCode
    var dayIndex: Int?
    var minuteOfDay: Int?
    var endMinute: Int?
    var untilDayIndex: Int?
    var untilMinute: Int?
    var minutes: Int?
    var count: Int?
    var scheduleId: String?
    var continuing: [String]?
    var sameList: Bool?
    var slot: Int?
    var changeId: String?
    var vowId: String?

    init(
        _ code: SimulationNoteCode,
        dayIndex: Int? = nil,
        minuteOfDay: Int? = nil,
        endMinute: Int? = nil,
        untilDayIndex: Int? = nil,
        untilMinute: Int? = nil,
        minutes: Int? = nil,
        count: Int? = nil,
        scheduleId: String? = nil,
        continuing: [String]? = nil,
        sameList: Bool? = nil,
        slot: Int? = nil,
        changeId: String? = nil,
        vowId: String? = nil
    ) {
        self.code = code
        self.dayIndex = dayIndex
        self.minuteOfDay = minuteOfDay
        self.endMinute = endMinute
        self.untilDayIndex = untilDayIndex
        self.untilMinute = untilMinute
        self.minutes = minutes
        self.count = count
        self.scheduleId = scheduleId
        self.continuing = continuing
        self.sameList = sameList
        self.slot = slot
        self.changeId = changeId
        self.vowId = vowId
    }
}

struct Simulation: Codable, Equatable, Sendable {
    var days: [SimulatedDay]
    var totalProtectedMinutes: Int
    var totalMinutes: Int
    var changes: [SimulationMarker]
    var notes: [SimulationNote]
    /// Distinct start/end pairs DeviceActivity would have to monitor.
    var activitiesRequired: Int
    var activityLimit: Int
}

// MARK: - Simulator

/// What a policy is expected to do over consecutive calendar days.
///
/// The answer comes from the same coverage and strict-mode rules that the
/// reconciler enforces with, so the preview and the enforcement cannot drift
/// apart. It is still only what the rules say. It is not evidence that a
/// device shields anything, and the interface labels it accordingly.
enum PolicySimulator {
    /// An unprotected stretch shorter than this, between two protected ones,
    /// is pointed out as probably unintended.
    static let shortGapMinutes = 30
    /// From this many monitored activities on, the limit of twenty is close.
    static let capacityWarning = 16

    private struct ActiveEntry: Hashable {
        var id: String
        var kind: ScheduleKind
        var slot: Int
    }

    static func simulate(
        _ policy: PolicyDocument,
        days: [SimulationDay],
        changes: [SimulationChange]
    ) -> Simulation {
        let dayLength = WeekCoverage.minutesPerDay
        let total = days.count * dayLength
        var inForce = policy
        var notes: [SimulationNote] = []
        var markers: [SimulationMarker] = []

        // Time order; changes due at the same minute keep the order given.
        let ordered = changes.enumerated().sorted { lhs, rhs in
            (lhs.element.dayIndex, lhs.element.minuteOfDay, lhs.offset)
                < (rhs.element.dayIndex, rhs.element.minuteOfDay, rhs.offset)
        }.map { $0.element }

        // The active schedules for every minute, with pending changes applied
        // from the minute they may take effect. Sets are interned so that a
        // minute costs one integer.
        var sets: [[ActiveEntry]] = [[]]
        var setIndex: [[ActiveEntry]: Int] = [[]: 0]
        var active: [Int] = []
        active.reserveCapacity(total)

        var cached = coverages(of: inForce)
        var calendar = asIfActivated(inForce)

        var cursor = 0
        for (index, day) in days.enumerated() {
            for minute in 0..<dayLength {
                while cursor < ordered.count,
                      (ordered[cursor].dayIndex, ordered[cursor].minuteOfDay) <= (index, minute) {
                    let change = ordered[cursor]
                    cursor += 1
                    var alters = false
                    if let operation = change.operation {
                        do {
                            let changeDay = days[change.dayIndex].day ?? 0
                            inForce = try StrictModeEngine.applying(operation, to: inForce, today: changeDay)
                            alters = changesTimetable(operation.kind)
                            cached = coverages(of: inForce)
                            calendar = asIfActivated(inForce)
                        } catch {
                            notes.append(
                                SimulationNote(
                                    .changeDropped,
                                    dayIndex: change.dayIndex,
                                    minuteOfDay: change.minuteOfDay,
                                    changeId: change.id
                                )
                            )
                        }
                    }
                    markers.append(
                        SimulationMarker(
                            changeId: change.id,
                            dayIndex: change.dayIndex,
                            minuteOfDay: change.minuteOfDay,
                            altersTimeline: alters
                        )
                    )
                }
                var entries: [ActiveEntry] = []
                if let date = day.day {
                    // A calendar day: a vow's schedules count only within its
                    // period. The plan is shown as if it were in force.
                    for schedule in calendar.schedules where calendar.covers(schedule, day: date, minuteOfDay: minute) {
                        entries.append(ActiveEntry(id: schedule.id, kind: schedule.kind, slot: schedule.listSlot))
                    }
                } else {
                    let minuteOfWeek = day.weekday * dayLength + minute
                    for candidate in cached where candidate.coverage.contains(minuteOfWeek: minuteOfWeek) {
                        entries.append(candidate.entry)
                    }
                }
                if let known = setIndex[entries] {
                    active.append(known)
                } else {
                    setIndex[entries] = sets.count
                    active.append(sets.count)
                    sets.append(entries)
                }
            }
        }

        // Days: runs of minutes with the same active schedules.
        var simulatedDays: [SimulatedDay] = []
        var protectedTotal = 0
        var lengthTotal = 0
        for (index, day) in days.enumerated() {
            var segments: [SimulationSegment] = []
            var start = 0
            for minute in 1...dayLength {
                let before = active[index * dayLength + minute - 1]
                if minute == dayLength || active[index * dayLength + minute] != before {
                    let entries = sets[before]
                    if !entries.isEmpty {
                        segments.append(
                            SimulationSegment(
                                startMinute: start,
                                endMinute: minute,
                                scheduleIds: entries.map(\.id),
                                kinds: ScheduleKind.allCases.filter { kind in entries.contains { $0.kind == kind } },
                                slots: Set(entries.map(\.slot)).sorted()
                            )
                        )
                    }
                    start = minute
                }
            }

            var protected = 0
            for segment in segments {
                protected += segment.endMinute - segment.startMinute
                protected -= overlap(segment, with: day.skipped)
                protected += overlap(segment, with: day.repeated)
            }
            var length = dayLength
            if let skipped = range(day.skipped) {
                length -= skipped.to - skipped.from
                notes.append(
                    SimulationNote(
                        .clocksSkipAhead,
                        dayIndex: index,
                        minuteOfDay: skipped.from,
                        endMinute: skipped.to,
                        minutes: segments.reduce(0) { $0 + overlap($1, with: day.skipped) }
                    )
                )
            }
            if let repeated = range(day.repeated) {
                length += repeated.to - repeated.from
                notes.append(
                    SimulationNote(
                        .clocksFallBack,
                        dayIndex: index,
                        minuteOfDay: repeated.from,
                        endMinute: repeated.to,
                        minutes: segments.reduce(0) { $0 + overlap($1, with: day.repeated) }
                    )
                )
            }
            simulatedDays.append(
                SimulatedDay(weekday: day.weekday, lengthMinutes: length, protectedMinutes: protected, segments: segments)
            )
            protectedTotal += protected
            lengthTotal += length
        }

        let covered = active.map { $0 != 0 }
        if !covered.contains(true) {
            notes.append(SimulationNote(.nothingScheduled))
        } else if !covered.contains(false) {
            notes.append(SimulationNote(.alwaysOn))
        }

        // A schedule ends while another carries on.
        if total > 1 {
            for minute in 1..<total where covered[minute] && active[minute] != active[minute - 1] {
                let now = sets[active[minute]]
                let still = Set(now.map(\.id))
                let ended = sets[active[minute - 1]].filter { !still.contains($0.id) }
                if ended.isEmpty {
                    continue
                }
                var until: Int?
                if minute + 1 < total {
                    until = ((minute + 1)..<total).first(where: { !covered[$0] })
                }
                for entry in ended {
                    notes.append(
                        SimulationNote(
                            .overlapExtends,
                            dayIndex: minute / dayLength,
                            minuteOfDay: minute % dayLength,
                            untilDayIndex: until.map { $0 / dayLength },
                            untilMinute: until.map { $0 % dayLength },
                            scheduleId: entry.id,
                            continuing: now.map(\.id),
                            sameList: now.contains { $0.slot == entry.slot }
                        )
                    )
                }
            }
        }

        // Short unprotected gaps between two protected stretches.
        var position = 0
        while position < total {
            if covered[position] {
                position += 1
                continue
            }
            var end = position
            while end < total && !covered[end] {
                end += 1
            }
            if position > 0 && end < total && end - position < shortGapMinutes {
                notes.append(
                    SimulationNote(
                        .shortGap,
                        dayIndex: position / dayLength,
                        minuteOfDay: position % dayLength,
                        untilDayIndex: end / dayLength,
                        untilMinute: end % dayLength,
                        minutes: end - position
                    )
                )
            }
            position = end
        }

        // Whole-policy observations, made on the policy as it stands today.
        let enabled = policy.enabledSchedules
        for schedule in enabled {
            // Only schedules that last at least as long can stand in for this
            // one: the policy's own, or the same vow's.
            var others = WeekCoverage()
            for other in enabled
            where other.id != schedule.id && other.listSlot == schedule.listSlot
                && (other.owner.isEmpty || other.owner == schedule.owner) {
                others.formUnion(other.coverage)
            }
            if others.isSuperset(of: schedule.coverage) {
                notes.append(SimulationNote(.redundantSchedule, scheduleId: schedule.id))
            }
        }
        for schedule in enabled where policy.itemCount(inSlot: schedule.listSlot) == 0 {
            notes.append(SimulationNote(.listEmpty, scheduleId: schedule.id, slot: schedule.listSlot))
        }
        let required = ActivityPlanner.activityNames(for: policy).count
        if required >= capacityWarning {
            notes.append(SimulationNote(.capacityHigh, count: required))
        }
        // A budget runs out when iOS says so: the days above cannot show it.
        for budget in policy.budgets {
            notes.append(SimulationNote(.budgetLimit, minutes: budget.minutesPerDay, slot: budget.slot))
        }
        // Vows that begin or end on one of the days shown.
        var indexOfDay: [Int: Int] = [:]
        for (index, day) in days.enumerated() {
            if let date = day.day, indexOfDay[date] == nil {
                indexOfDay[date] = index
            }
        }
        for vow in policy.vows where vow.committedOn != nil && vow.endedEarlyOn == nil {
            if let index = indexOfDay[vow.startDay] {
                notes.append(SimulationNote(.vowStarts, dayIndex: index, vowId: vow.id))
            }
            if let lastDay = vow.lastDay, let index = indexOfDay[lastDay] {
                notes.append(SimulationNote(.vowEnds, dayIndex: index, vowId: vow.id))
            }
        }

        return Simulation(
            days: simulatedDays,
            totalProtectedMinutes: protectedTotal,
            totalMinutes: lengthTotal,
            changes: markers,
            notes: notes,
            activitiesRequired: required,
            activityLimit: PolicyLimits.maxMonitoredActivities
        )
    }

    private struct CachedCoverage {
        var entry: ActiveEntry
        var coverage: WeekCoverage
    }

    /// Operations that can change which schedules are in force when.
    private static func changesTimetable(_ kind: PolicyOperation.Kind) -> Bool {
        switch kind {
        case .upsertSchedule, .deleteSchedule, .upsertVow, .commitVow, .endVow, .deleteVow:
            return true
        default:
            return false
        }
    }

    /// The policy as if protection had been activated, which is how a plan
    /// is previewed.
    private static func asIfActivated(_ policy: PolicyDocument) -> PolicyDocument {
        var copy = policy
        if copy.activatedAt == nil {
            copy.activatedAt = Date(timeIntervalSince1970: 0)
        }
        return copy
    }

    /// The live schedules of a policy, in policy order, with their coverage.
    private static func coverages(of policy: PolicyDocument) -> [CachedCoverage] {
        policy.enabledSchedules.map { schedule in
            CachedCoverage(
                entry: ActiveEntry(id: schedule.id, kind: schedule.kind, slot: schedule.listSlot),
                coverage: schedule.coverage
            )
        }
    }

    private static func range(_ raw: [Int]?) -> (from: Int, to: Int)? {
        guard let raw, raw.count == 2, raw[1] > raw[0] else { return nil }
        return (raw[0], raw[1])
    }

    private static func overlap(_ segment: SimulationSegment, with raw: [Int]?) -> Int {
        guard let other = range(raw) else { return 0 }
        return max(0, min(segment.endMinute, other.to) - max(segment.startMinute, other.from))
    }
}

// MARK: - Calendar facts

extension PolicySimulator {
    /// Consecutive local days, beginning with the day that contains `start`,
    /// with the clock changes the time zone has on each.
    ///
    /// A change that takes place exactly at midnight is not reported: that
    /// day is treated as an ordinary one.
    static func days(startingAt start: Date, in timeZone: TimeZone, count: Int = 7) -> [SimulationDay] {
        let calendar = WeekClock.calendar(in: timeZone)
        var result: [SimulationDay] = []
        var dayStart = calendar.startOfDay(for: start)
        for _ in 0..<max(0, count) {
            guard let nextStart = calendar.date(byAdding: .day, value: 1, to: dayStart) else { break }
            let weekday = (calendar.component(.weekday, from: dayStart) + 5) % 7
            let components = calendar.dateComponents([.year, .month, .day], from: dayStart)
            var day = SimulationDay(
                weekday: weekday,
                day: LocalDay.number(year: components.year ?? 1970, month: components.month ?? 1, day: components.day ?? 1)
            )

            let offsetAtStart = timeZone.secondsFromGMT(for: dayStart)
            let offsetAtEnd = timeZone.secondsFromGMT(for: nextStart.addingTimeInterval(-1))
            if offsetAtStart != offsetAtEnd {
                // Find the first second that has the new offset.
                var low = dayStart
                var high = nextStart.addingTimeInterval(-1)
                while high.timeIntervalSince(low) > 1 {
                    let middle = low.addingTimeInterval((high.timeIntervalSince(low) / 2).rounded(.down))
                    if timeZone.secondsFromGMT(for: middle) == offsetAtStart {
                        low = middle
                    } else {
                        high = middle
                    }
                }
                let wallMinute = Int((high.timeIntervalSince(dayStart) / 60).rounded())
                let shift = abs(offsetAtEnd - offsetAtStart) / 60
                if offsetAtEnd > offsetAtStart {
                    day.skipped = [wallMinute, wallMinute + shift]
                } else {
                    day.repeated = [wallMinute - shift, wallMinute]
                }
            }
            result.append(day)
            dayStart = nextStart
        }
        return result
    }

    /// Where a moment falls on the simulated days. Moments before the first
    /// day map to its first minute; moments after the last day map to `nil`.
    static func position(
        of date: Date,
        startingAt start: Date,
        in timeZone: TimeZone,
        dayCount: Int
    ) -> (dayIndex: Int, minuteOfDay: Int)? {
        let calendar = WeekClock.calendar(in: timeZone)
        let firstDay = calendar.startOfDay(for: start)
        guard date >= firstDay else { return (0, 0) }
        let dayIndex = calendar.dateComponents([.day], from: firstDay, to: calendar.startOfDay(for: date)).day ?? 0
        guard dayIndex < dayCount else { return nil }
        let components = calendar.dateComponents([.hour, .minute], from: date)
        return (dayIndex, (components.hour ?? 0) * 60 + (components.minute ?? 0))
    }
}
