import Foundation

/// Where a vow stands. Derived, never stored: the same vow, policy and day
/// always give the same state.
enum VowState: String, Codable, CaseIterable, Sendable {
    /// Not made yet. Enforces nothing, and can be changed freely.
    case draft
    /// Made; its first day is still to come.
    case scheduled
    /// Made, and today is one of its days.
    case active
    /// Active or scheduled, with a change to it waiting out its cooldown.
    case changePending
    /// Its last day has passed.
    case completed
    /// An early end has been asked for and is waiting out the cooldown.
    case recoveryPending
    /// Ended before its last day.
    case interrupted
}

/// The rules of a vow's life that are not changes: what state it is in, and
/// when its schedules can be filed away.
///
/// Changes to vows (making one, editing it, ending it early, deleting it) are
/// ordinary operations judged by `StrictModeEngine`, like every other change.
enum VowEngine {
    /// The state of `vow` on `today`, given the changes waiting in `policy`.
    static func state(of vow: Vow, in policy: PolicyDocument, today: Int) -> VowState {
        guard vow.committedOn != nil else { return .draft }
        if vow.endedEarlyOn != nil { return .interrupted }
        if let lastDay = vow.lastDay, today > lastDay { return .completed }

        let key = "vow:" + vow.id
        if policy.pendingChanges.contains(where: { $0.targetKey == key && $0.operation.kind == .endVow }) {
            return .recoveryPending
        }
        let schedules = Set(policy.schedules.filter { $0.vowId == vow.id }.map { "schedule:" + $0.id })
        if policy.pendingChanges.contains(where: { $0.targetKey == key || schedules.contains($0.targetKey) }) {
            return .changePending
        }
        if today < vow.startDay { return .scheduled }
        return .active
    }

    /// Files away the schedules of vows that can no longer shield anything,
    /// or returns `nil` when there is nothing to file.
    ///
    /// A window belongs to the day it starts on and lasts at most a day, so
    /// two days after a vow's last day nothing of it can still be running.
    /// Until then its schedules stay where the reconciler sees them, even
    /// though they are no longer in force on any new day. Settling therefore
    /// removes nothing that is enforced, and needs no cooldown.
    ///
    /// Filing schedules away frees what they held while they still counted:
    /// DeviceActivity registrations and places towards the schedule limit.
    static func settling(_ policy: PolicyDocument, today: Int) -> PolicyDocument? {
        var next = policy
        var changed = false
        for index in next.vows.indices {
            let vow = next.vows[index]
            guard vow.committedOn != nil, let last = vow.lastInForceDay, today >= last + 2 else { continue }
            let moved = next.schedules.filter { $0.vowId == vow.id }
            guard !moved.isEmpty else { continue }
            next.vows[index].archivedSchedules += moved
            next.schedules.removeAll { $0.vowId == vow.id }
            changed = true
        }
        return changed ? next : nil
    }

    /// How far into its period a vow is on `today`: day 1 is its first day.
    /// `nil` before it starts; capped at its length once it is over.
    static func dayNumber(of vow: Vow, today: Int) -> Int? {
        guard today >= vow.startDay else { return nil }
        let number = today - vow.startDay + 1
        // Past the end, or past an early end, the count stops.
        if let last = vow.lastInForceDay {
            return min(number, last - vow.startDay + 1)
        }
        return number
    }

    /// Days in the vow's period, or `nil` for an open-ended vow.
    static func length(of vow: Vow) -> Int? {
        vow.lastDay.map { $0 - vow.startDay + 1 }
    }
}
