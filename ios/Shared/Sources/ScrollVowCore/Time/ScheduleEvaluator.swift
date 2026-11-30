import Foundation

/// What the policy says about one minute of the week, in minutes rather than
/// dates. This is the part of evaluation that is shared, vector for vector,
/// with the Dart implementation.
struct WeekEvaluation: Equatable, Sendable {
    /// Kinds with at least one enabled schedule covering the minute.
    var activeKinds: Set<ScheduleKind>
    /// Names of the schedules covering the minute, in policy order.
    var activeScheduleNames: [String]
    /// Minutes until the uninterrupted protected stretch ends. `nil` when
    /// inactive, or when protection never ends within the week.
    var minutesUntilRelease: Int?
    /// True when every minute of the week is covered.
    var isContinuous: Bool
    /// Minutes until the next protected stretch begins, when inactive.
    var minutesUntilNextStart: Int?
    var nextScheduleName: String?
    var nextKind: ScheduleKind?

    var isActive: Bool { !activeKinds.isEmpty }

    static let inactive = WeekEvaluation(
        activeKinds: [],
        activeScheduleNames: [],
        minutesUntilRelease: nil,
        isContinuous: false,
        minutesUntilNextStart: nil,
        nextScheduleName: nil,
        nextKind: nil
    )
}

/// The same answer expressed as dates in a particular time zone.
struct ProtectionEvaluation: Equatable, Sendable {
    var activeKinds: Set<ScheduleKind>
    var activeScheduleNames: [String]
    /// When the uninterrupted protected stretch ends.
    var releaseAt: Date?
    var isContinuous: Bool
    /// Start of the next protected stretch when currently inactive.
    var nextStartAt: Date?
    var nextScheduleName: String?
    var nextKind: ScheduleKind?

    var isActive: Bool { !activeKinds.isEmpty }

    static let inactive = ProtectionEvaluation(
        activeKinds: [],
        activeScheduleNames: [],
        releaseAt: nil,
        isContinuous: false,
        nextStartAt: nil,
        nextScheduleName: nil,
        nextKind: nil
    )
}

/// One reason a shield is up: a kind of schedule, shielding one blocked list.
struct ActiveSource: Hashable, Sendable {
    var kind: ScheduleKind
    var slot: Int
}

/// Pure, deterministic evaluation of a policy against wall-clock time.
/// Nothing here reads a clock, a file or a system service.
enum ScheduleEvaluator {
    /// Every (kind, list) pair with an enabled schedule covering the minute.
    /// Empty until protection has been activated.
    static func activeSources(_ policy: PolicyDocument, minuteOfWeek: Int) -> Set<ActiveSource> {
        guard policy.isActivated else { return [] }
        var sources = Set<ActiveSource>()
        for schedule in policy.enabledSchedules {
            let source = ActiveSource(kind: schedule.kind, slot: schedule.listSlot)
            if !sources.contains(source), schedule.coverage.contains(minuteOfWeek: minuteOfWeek) {
                sources.insert(source)
            }
        }
        return sources
    }

    static func activeSources(_ policy: PolicyDocument, at instant: EvaluationInstant) -> Set<ActiveSource> {
        activeSources(policy, minuteOfWeek: WeekClock.minuteOfWeek(instant))
    }

    /// Blocked lists that should be shielded at the minute.
    static func activeSlots(_ policy: PolicyDocument, minuteOfWeek: Int) -> Set<Int> {
        Set(activeSources(policy, minuteOfWeek: minuteOfWeek).map(\.slot))
    }

    /// Kinds that should be shielded at `instant`. Empty until protection has
    /// been activated.
    static func activeKinds(_ policy: PolicyDocument, at instant: EvaluationInstant) -> Set<ScheduleKind> {
        activeKinds(policy, minuteOfWeek: WeekClock.minuteOfWeek(instant))
    }

    static func activeKinds(_ policy: PolicyDocument, minuteOfWeek: Int) -> Set<ScheduleKind> {
        guard policy.isActivated else { return [] }
        var kinds = Set<ScheduleKind>()
        for schedule in policy.enabledSchedules where !kinds.contains(schedule.kind) {
            if schedule.coverage.contains(minuteOfWeek: minuteOfWeek) {
                kinds.insert(schedule.kind)
            }
        }
        return kinds
    }

    static func evaluate(_ policy: PolicyDocument, minuteOfWeek: Int) -> WeekEvaluation {
        guard policy.isActivated else { return .inactive }

        let minute = WeekCoverage.normalize(minuteOfWeek)
        let union = policy.coverage()

        var activeKinds = Set<ScheduleKind>()
        var activeNames: [String] = []
        for schedule in policy.enabledSchedules where schedule.coverage.contains(minuteOfWeek: minute) {
            activeKinds.insert(schedule.kind)
            activeNames.append(schedule.name)
        }

        if !activeKinds.isEmpty {
            let untilRelease = union.minutesUntilChange(from: minute)
            return WeekEvaluation(
                activeKinds: activeKinds,
                activeScheduleNames: activeNames,
                minutesUntilRelease: untilRelease,
                isContinuous: untilRelease == nil,
                minutesUntilNextStart: nil,
                nextScheduleName: nil,
                nextKind: nil
            )
        }

        guard let untilStart = union.minutesUntilChange(from: minute) else {
            // Nothing is scheduled at all.
            return .inactive
        }
        let startMinute = WeekCoverage.normalize(minute + untilStart)
        let next = policy.enabledSchedules.first { $0.coverage.contains(minuteOfWeek: startMinute) }
        return WeekEvaluation(
            activeKinds: [],
            activeScheduleNames: [],
            minutesUntilRelease: nil,
            isContinuous: false,
            minutesUntilNextStart: untilStart,
            nextScheduleName: next?.name,
            nextKind: next?.kind
        )
    }

    static func evaluate(_ policy: PolicyDocument, at instant: EvaluationInstant) -> ProtectionEvaluation {
        let week = evaluate(policy, minuteOfWeek: WeekClock.minuteOfWeek(instant))
        return ProtectionEvaluation(
            activeKinds: week.activeKinds,
            activeScheduleNames: week.activeScheduleNames,
            releaseAt: week.minutesUntilRelease.map { WeekClock.date(byAddingWallMinutes: $0, to: instant) },
            isContinuous: week.isContinuous,
            nextStartAt: week.minutesUntilNextStart.map { WeekClock.date(byAddingWallMinutes: $0, to: instant) },
            nextScheduleName: week.nextScheduleName,
            nextKind: week.nextKind
        )
    }
}
