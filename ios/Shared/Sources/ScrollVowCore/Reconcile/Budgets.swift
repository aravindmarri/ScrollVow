import Foundation

/// A daily budget that iOS reported as reached.
struct BudgetReach: Codable, Equatable, Hashable, Sendable {
    /// The blocked list. 0 is the main list.
    var slot: Int
    /// The calendar day it was reached on, as a `LocalDay` number read in the
    /// device's time zone at that moment.
    var day: Int
}

/// What reached budgets shield, worked out without touching any store.
///
/// The usage itself is never known: iOS counts it and calls the monitor
/// extension's `eventDidReachThreshold` once the day's total reaches the
/// budget. From then until the end of that calendar day the list is
/// shielded. A reach only counts while its budget still exists, so removing a
/// budget (which waits like any other weakening change) lifts it.
enum BudgetEvaluator {
    /// Days of reach records kept either side of the newest. A clock moved by
    /// more than this cannot revive an old record; it cannot make one count
    /// on a day it was not reached either.
    static let keptDays = 2

    /// Lists shielded at `instant` because their budget was reached that day.
    static func activeSources(
        _ policy: PolicyDocument,
        reached: [BudgetReach],
        at instant: EvaluationInstant
    ) -> Set<ActiveSource> {
        guard policy.isActivated else { return [] }
        let day = LocalDay.of(instant)
        var sources = Set<ActiveSource>()
        for reach in reached where reach.day == day && policy.budget(forSlot: reach.slot) != nil {
            sources.insert(ActiveSource(kind: .custom, slot: reach.slot))
        }
        return sources
    }

    /// `reached` with the list in `slot` recorded as reached on `day`, and
    /// records far from that day dropped.
    static func recording(_ reached: [BudgetReach], slot: Int, day: Int) -> [BudgetReach] {
        var kept = reached.filter { abs($0.day - day) <= keptDays }
        let reach = BudgetReach(slot: slot, day: day)
        if !kept.contains(reach) {
            kept.append(reach)
        }
        return kept.sorted { ($0.day, $0.slot) < ($1.day, $1.slot) }
    }
}
