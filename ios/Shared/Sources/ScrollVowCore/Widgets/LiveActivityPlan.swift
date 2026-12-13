import Foundation

/// What the Lock Screen and Dynamic Island show while protection is on: the
/// kind of protection and when it ends, with a countdown.
///
/// Like the widgets it names only the kind ("Sleep", "Focus"), never a
/// schedule's or vow's own name, because a Lock Screen is seen by anyone
/// nearby. It is shown only for a window that ends within the time iOS keeps
/// a Live Activity running, so that a countdown is never cut off midway:
/// longer stretches, and protection with no end in sight, are left to the
/// widgets.
struct LiveActivityPlan: Equatable, Sendable {
    var kind: String
    var until: Date

    /// iOS ends a Live Activity after eight hours.
    static let longest: TimeInterval = 8 * 60 * 60

    static func make(policy: PolicyDocument?, at date: Date, timeZone: TimeZone) -> LiveActivityPlan? {
        let snapshot = WidgetSnapshot.make(policy: policy, at: date, timeZone: timeZone)
        guard case .protected(let kind, let until?) = snapshot.state,
              until > date,
              until.timeIntervalSince(date) <= longest
        else { return nil }
        return LiveActivityPlan(kind: kind, until: until)
    }
}
