import Foundation

/// What a widget shows at one moment, worked out from the policy by the same
/// evaluator that enforces.
///
/// A widget can be seen by anyone who picks up the phone, on the Lock Screen
/// too. So it names only the kind of protection ("Sleep", "Office hours",
/// "Focus"), never a schedule's or a vow's own name, and never what is
/// blocked. Like Home, it shows the plan, not proof that iOS is shielding.
struct WidgetSnapshot: Equatable, Sendable {
    enum State: Equatable, Sendable {
        /// Protection has not been activated, or the policy cannot be read.
        case notSetUp
        /// A schedule protects this minute. `until` is `nil` when it never
        /// stops within the horizon.
        case protected(kind: String, until: Date?)
        /// Nothing protects this minute. `next` is `nil` when nothing is
        /// scheduled at all.
        case free(next: Date?, kind: String?)
    }

    var date: Date
    var state: State

    /// The most entries a timeline holds, and how far ahead it looks.
    static let timelineLimit = 12
    static let horizon: TimeInterval = 24 * 60 * 60

    static func make(policy: PolicyDocument?, at date: Date, timeZone: TimeZone) -> WidgetSnapshot {
        guard let policy, policy.isActivated else { return WidgetSnapshot(date: date, state: .notSetUp) }
        let evaluation = ScheduleEvaluator.evaluate(policy, at: EvaluationInstant(date: date, timeZone: timeZone))
        if evaluation.isActive {
            return WidgetSnapshot(
                date: date,
                state: .protected(kind: label(evaluation.activeKinds), until: evaluation.releaseAt)
            )
        }
        return WidgetSnapshot(
            date: date,
            state: .free(next: evaluation.nextStartAt, kind: evaluation.nextKind?.displayName)
        )
    }

    /// One entry now and one at each change of state over the next day, so
    /// the widget turns over at the right minute without the app running.
    static func timeline(policy: PolicyDocument?, from start: Date, timeZone: TimeZone) -> [WidgetSnapshot] {
        var entries = [make(policy: policy, at: start, timeZone: timeZone)]
        let end = start.addingTimeInterval(horizon)
        while entries.count < timelineLimit, let change = entries.last?.nextChange, change > entries.last!.date, change <= end {
            entries.append(make(policy: policy, at: change, timeZone: timeZone))
        }
        return entries
    }

    /// When this entry stops being true.
    var nextChange: Date? {
        switch state {
        case .notSetUp: return nil
        case .protected(_, let until): return until
        case .free(let next, _): return next
        }
    }

    /// One kind, or the first in a fixed order followed by "and more".
    private static func label(_ kinds: Set<ScheduleKind>) -> String {
        let ordered = ScheduleKind.allCases.filter(kinds.contains)
        guard let first = ordered.first else { return "Protection" }
        return ordered.count == 1 ? first.displayName : "\(first.displayName) and more"
    }
}
