import Foundation

/// A minute-resolution map of one week (Monday 00:00 = minute 0).
///
/// Every schedule question the app asks - "is anything active right now?",
/// "does this edit remove protected time?", "when does protection end?" - is
/// answered from this structure, so there is a single definition of what a
/// schedule covers. The Dart implementation in
/// `lib/features/schedules/domain/week_coverage.dart` mirrors it and both are
/// checked against the same vectors in `test_vectors/`.
struct WeekCoverage: Equatable, Sendable {
    static let minutesPerDay = 1440
    static let minutesPerWeek = 10080

    private(set) var bits: [Bool]

    init() {
        bits = Array(repeating: false, count: WeekCoverage.minutesPerWeek)
    }

    init(windows: [ScheduleWindow]) {
        self.init()
        for window in windows {
            insert(window)
        }
    }

    mutating func insert(_ window: ScheduleWindow) {
        let duration = window.durationMinutes
        for day in window.weekdayIndexes {
            let start = day * WeekCoverage.minutesPerDay + window.startMinute
            for offset in 0..<duration {
                bits[(start + offset) % WeekCoverage.minutesPerWeek] = true
            }
        }
    }

    mutating func formUnion(_ other: WeekCoverage) {
        for index in 0..<WeekCoverage.minutesPerWeek where other.bits[index] {
            bits[index] = true
        }
    }

    func union(_ other: WeekCoverage) -> WeekCoverage {
        var copy = self
        copy.formUnion(other)
        return copy
    }

    func contains(minuteOfWeek: Int) -> Bool {
        bits[WeekCoverage.normalize(minuteOfWeek)]
    }

    func isSuperset(of other: WeekCoverage) -> Bool {
        for index in 0..<WeekCoverage.minutesPerWeek where other.bits[index] && !bits[index] {
            return false
        }
        return true
    }

    /// The minutes this coverage has and `other` does not.
    func subtracting(_ other: WeekCoverage) -> WeekCoverage {
        var copy = self
        for index in 0..<WeekCoverage.minutesPerWeek where other.bits[index] {
            copy.bits[index] = false
        }
        return copy
    }

    /// Number of minutes that `other` covers and this coverage does not.
    func minutesMissing(from other: WeekCoverage) -> Int {
        var missing = 0
        for index in 0..<WeekCoverage.minutesPerWeek where other.bits[index] && !bits[index] {
            missing += 1
        }
        return missing
    }

    var totalMinutes: Int {
        bits.reduce(0) { $0 + ($1 ? 1 : 0) }
    }

    var isEmpty: Bool { !bits.contains(true) }
    var isFull: Bool { !bits.contains(false) }

    /// Covered minutes on a Monday-based weekday index (0...6).
    func minutes(onWeekday index: Int) -> Int {
        let start = index * WeekCoverage.minutesPerDay
        var count = 0
        for minute in start..<(start + WeekCoverage.minutesPerDay) where bits[minute] {
            count += 1
        }
        return count
    }

    /// Minutes from `minuteOfWeek` until the covered/uncovered state flips.
    /// Returns `nil` when the whole week has the same state.
    func minutesUntilChange(from minuteOfWeek: Int) -> Int? {
        let start = WeekCoverage.normalize(minuteOfWeek)
        let state = bits[start]
        for offset in 1...WeekCoverage.minutesPerWeek {
            if bits[(start + offset) % WeekCoverage.minutesPerWeek] != state {
                return offset
            }
        }
        return nil
    }

    static func normalize(_ minuteOfWeek: Int) -> Int {
        let modulo = minuteOfWeek % minutesPerWeek
        return modulo < 0 ? modulo + minutesPerWeek : modulo
    }

    /// Minutes of the week in which something `before` shielded is no longer
    /// shielded by `after`.
    ///
    /// Protection is a set of (minute, list) pairs, not of minutes. A minute
    /// that list A covered stays protected only if `after` covers that minute
    /// with A itself or with a list that `relations` says contains A.
    static func minutesRemoved(
        from before: PolicyDocument,
        to after: PolicyDocument,
        relations: ListRelations
    ) -> Int {
        let afterSlots = after.slotsInUse.sorted()
        var afterCoverage: [Int: WeekCoverage] = [:]
        for slot in afterSlots {
            afterCoverage[slot] = after.coverage(slot: slot)
        }

        var removed = WeekCoverage()
        for slot in before.slotsInUse.sorted() {
            var still = WeekCoverage()
            for other in afterSlots where relations.isCovered(slot, by: other) {
                if let coverage = afterCoverage[other] {
                    still.formUnion(coverage)
                }
            }
            removed.formUnion(before.coverage(slot: slot).subtracting(still))
        }
        return removed.totalMinutes
    }
}

extension FocusSchedule {
    var coverage: WeekCoverage { WeekCoverage(windows: windows) }
}

extension PolicyDocument {
    /// Union of every enabled schedule, optionally restricted to one kind.
    func coverage(kind: ScheduleKind? = nil) -> WeekCoverage {
        var result = WeekCoverage()
        for schedule in enabledSchedules where kind == nil || schedule.kind == kind {
            for window in schedule.windows {
                result.insert(window)
            }
        }
        return result
    }

    /// Minutes in which the enabled schedules shield the list in `slot`.
    func coverage(slot: Int) -> WeekCoverage {
        var result = WeekCoverage()
        for schedule in enabledSchedules where schedule.listSlot == slot {
            for window in schedule.windows {
                result.insert(window)
            }
        }
        return result
    }
}

// MARK: - Calendar coverage

/// Coverage on real calendar days, which is what vows need: a vow's schedule
/// counts only on the days of its period. Minutes are counted from midnight
/// at the start of 1 January 1970 in wall-clock time, so minute `m` of day
/// `d` is `d * 1440 + m`.
///
/// For a schedule outside any vow, calendar coverage is the weekly coverage
/// repeated, and every question answered here has the same answer as the
/// weekly one. The shared vectors check that.
extension PolicyDocument {
    /// Whether `schedule` shields at a minute of a calendar day. A window
    /// belongs to the day it starts on, so one that started the evening
    /// before can still cover the early hours.
    func covers(_ schedule: FocusSchedule, day: Int, minuteOfDay: Int) -> Bool {
        let previous = day - 1
        let todayInForce = isInForce(schedule, on: day)
        let previousInForce = isInForce(schedule, on: previous)
        guard todayInForce || previousInForce else { return false }
        for window in schedule.windows {
            let span = window.durationMinutes
            if todayInForce,
               window.weekdayMask & (1 << LocalDay.weekday(day)) != 0,
               minuteOfDay >= window.startMinute, minuteOfDay < window.startMinute + span {
                return true
            }
            let shifted = minuteOfDay + WeekCoverage.minutesPerDay
            if previousInForce,
               window.weekdayMask & (1 << LocalDay.weekday(previous)) != 0,
               shifted >= window.startMinute, shifted < window.startMinute + span {
                return true
            }
        }
        return false
    }

    /// Minutes in `lo..<hi` covered by windows of `schedules` that start on
    /// days `firstDay...lastDay`. Index 0 is minute `lo`.
    func calendarBits(of schedules: [FocusSchedule], firstDay: Int, lastDay: Int, lo: Int, hi: Int) -> [Bool] {
        var bits = Array(repeating: false, count: max(0, hi - lo))
        guard firstDay <= lastDay else { return bits }
        for schedule in schedules {
            for day in firstDay...lastDay where isInForce(schedule, on: day) {
                let weekday = LocalDay.weekday(day)
                for window in schedule.windows where window.weekdayMask & (1 << weekday) != 0 {
                    let start = day * WeekCoverage.minutesPerDay + window.startMinute
                    let from = max(start, lo)
                    let to = min(start + window.durationMinutes, hi)
                    if from < to {
                        for minute in from..<to {
                            bits[minute - lo] = true
                        }
                    }
                }
            }
        }
        return bits
    }
}

extension WeekCoverage {
    /// Protection that `before` gives and `after` does not, by owner: the
    /// policy's own schedules (owner "") and each vow.
    ///
    /// Protection is a set of (minute, list) pairs on the calendar, from the
    /// start of today until a week after the last vow ends. A pair an owner
    /// protected stays protected if `after` covers that minute with the same
    /// list, or one `relations` says contains it, through the same owner or
    /// one whose changes wait at least as long. Without that last condition a
    /// schedule could move from a strict vow into a gentle one, keep every
    /// minute, and let the next change through at once.
    ///
    /// - Returns: the removed pairs for each owner that lost any, and the
    ///   number of minutes, on any list, removed in the coming seven days.
    static func removedByOwner(
        from before: PolicyDocument,
        to after: PolicyDocument,
        relations: ListRelations,
        today: Int,
        strictness: (PolicyDocument, String) -> Int
    ) -> (owners: [String: Int], minutesThisWeek: Int) {
        let bounded = [before.maxBoundedDay, after.maxBoundedDay].compactMap { $0 }
        let lastDay = min(([today] + bounded).max()! + 7, today + PolicyLimits.horizonDays)
        let lo = today * minutesPerDay
        let hi = (lastDay + 1) * minutesPerDay
        let span = hi - lo

        struct Source: Hashable {
            var slot: Int
            var owner: String
        }
        var afterBits: [Source: [Bool]] = [:]
        for source in Set(after.schedules.map { Source(slot: $0.listSlot, owner: $0.owner) }) {
            let mine = after.schedules.filter { $0.listSlot == source.slot && $0.owner == source.owner }
            afterBits[source] = after.calendarBits(of: mine, firstDay: today - 1, lastDay: lastDay, lo: lo, hi: hi)
        }

        var owners: [String: Int] = [:]
        var week = Array(repeating: false, count: 7 * minutesPerDay)
        for source in Set(before.schedules.map { Source(slot: $0.listSlot, owner: $0.owner) }) {
            let required = strictness(before, source.owner)
            var still = Array(repeating: false, count: span)
            for (other, bits) in afterBits
            where relations.isCovered(source.slot, by: other.slot)
                && (other.owner == source.owner || strictness(after, other.owner) >= required) {
                for index in 0..<span where bits[index] {
                    still[index] = true
                }
            }
            let mine = before.schedules.filter { $0.listSlot == source.slot && $0.owner == source.owner }
            let was = before.calendarBits(of: mine, firstDay: today - 1, lastDay: lastDay, lo: lo, hi: hi)
            var count = 0
            for index in 0..<span where was[index] && !still[index] {
                count += 1
                if index < week.count {
                    week[index] = true
                }
            }
            if count > 0 {
                owners[source.owner, default: 0] += count
            }
        }
        return (owners, week.filter { $0 }.count)
    }
}

/// A point in time together with the time zone used to read it as wall-clock
/// time. Protection is always evaluated against wall-clock time, which is what
/// makes daylight-saving transitions behave the way people expect.
struct EvaluationInstant: Equatable, Sendable {
    var date: Date
    var timeZone: TimeZone
}

enum WeekClock {
    static func calendar(in timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    /// Monday-based minute of the week for an instant.
    static func minuteOfWeek(_ instant: EvaluationInstant) -> Int {
        let components = calendar(in: instant.timeZone)
            .dateComponents([.weekday, .hour, .minute], from: instant.date)
        // Calendar weekday: 1 = Sunday ... 7 = Saturday. Convert to Monday = 0.
        let mondayIndex = ((components.weekday ?? 2) + 5) % 7
        return mondayIndex * WeekCoverage.minutesPerDay
            + (components.hour ?? 0) * 60
            + (components.minute ?? 0)
    }

    /// The date at which the local wall clock will read "the current minute
    /// plus `minutes`". Calendar arithmetic keeps this correct across
    /// daylight-saving changes, where a wall-clock day is 23 or 25 hours long.
    static func date(byAddingWallMinutes minutes: Int, to instant: EvaluationInstant) -> Date {
        // Qualified on purpose: a local named `calendar` would otherwise shadow
        // the function in its own initializer.
        let calendar = WeekClock.calendar(in: instant.timeZone)
        var components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: instant.date)
        // Work in whole wall-clock days plus a minute of day, so the only
        // field left for the calendar to roll over is the day.
        let total = (components.hour ?? 0) * 60 + (components.minute ?? 0) + minutes
        let dayOffset = Int((Double(total) / Double(WeekCoverage.minutesPerDay)).rounded(.down))
        let minuteOfDay = total - dayOffset * WeekCoverage.minutesPerDay
        components.day = (components.day ?? 1) + dayOffset
        components.hour = minuteOfDay / 60
        components.minute = minuteOfDay % 60
        components.second = 0
        return calendar.date(from: components)
            ?? instant.date.addingTimeInterval(TimeInterval(minutes * 60))
    }
}
