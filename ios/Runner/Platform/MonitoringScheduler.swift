import DeviceActivity
import FamilyControls
import Foundation

/// What iOS needs to watch one daily budget.
struct BudgetRegistration {
    var slot: Int
    var minutesPerDay: Int
    /// `nil` when nothing is chosen for the list: the budget then has no event.
    var selection: FamilyActivitySelection?
    /// Changes whenever the list's selection does.
    var fingerprint: String?

    /// Identifies what was registered, without any token in it.
    var signature: String {
        "\(slot):\(minutesPerDay):\(fingerprint ?? "-")"
    }
}

/// Registers schedule boundaries with DeviceActivity.
///
/// DeviceActivity, not the app, is what wakes the monitor extension. Once an
/// activity is registered iOS keeps it across app termination and device
/// restarts, so nothing here relies on timers, background tasks or the Flutter
/// engine staying alive.
///
/// Verified against Apple's documentation (see docs/known-limitations.md):
///  * at most twenty activities may be monitored at once;
///  * an interval must be at least fifteen minutes long;
///  * callbacks are delivered when the device is next used inside or outside
///    the interval, not at the exact second of the boundary;
///  * starting an activity whose interval is already under way delivers
///    `intervalDidStart` immediately, and stopping one that is under way
///    delivers `intervalDidEnd`.
struct MonitoringScheduler {
    private let center = DeviceActivityCenter()

    private func isOurs(_ name: DeviceActivityName) -> Bool {
        ActivityPlanner.isOurs(name.rawValue)
    }

    static func signature(of budgets: [BudgetRegistration]) -> String {
        budgets.sorted { $0.slot < $1.slot }.map(\.signature).joined(separator: ";")
    }

    /// One budget's threshold event: the combined time in everything on the
    /// list. On iOS 17.4 and later, time already used today counts too, so
    /// that registering mid-day does not start the day's count afresh.
    static func event(for budget: BudgetRegistration, selection: FamilyActivitySelection) -> DeviceActivityEvent {
        let threshold = DateComponents(hour: budget.minutesPerDay / 60, minute: budget.minutesPerDay % 60)
        if #available(iOS 17.4, *) {
            return DeviceActivityEvent(
                applications: selection.applicationTokens,
                categories: selection.categoryTokens,
                webDomains: selection.webDomainTokens,
                threshold: threshold,
                includesPastActivity: true
            )
        }
        return DeviceActivityEvent(
            applications: selection.applicationTokens,
            categories: selection.categoryTokens,
            webDomains: selection.webDomainTokens,
            threshold: threshold
        )
    }

    /// Makes the set of monitored activities equal to `windows`, plus the
    /// daily budget activity when there are budgets.
    ///
    /// - Parameter registeredBudgetSignature: what the budget activity was
    ///   last registered with. When it matches and the activity is still
    ///   monitored, it is left alone.
    func register(
        _ windows: [MonitoredWindow],
        budgets: [BudgetRegistration] = [],
        registeredBudgetSignature: String? = nil,
        now: Date
    ) -> MonitoringReport {
        var desired = Set(windows.map(\.activityName))
        if !budgets.isEmpty {
            desired.insert(ActivityPlanner.budgetActivityName)
        }

        let stale = center.activities.filter { isOurs($0) && !desired.contains($0.rawValue) }
        if !stale.isEmpty {
            center.stopMonitoring(stale)
        }

        var registered = 0
        var failures: [MonitoringFailure] = []
        for window in windows {
            let name = DeviceActivityName(window.activityName)
            let start = DateComponents(hour: window.startMinute / 60, minute: window.startMinute % 60)
            let end = DateComponents(hour: window.endMinute / 60, minute: window.endMinute % 60)

            // Leave an identical registration alone. Re-registering restarts
            // the activity, which makes iOS replay its start and end callbacks.
            if let existing = center.schedule(for: name),
               existing.repeats,
               existing.intervalStart.hour == start.hour,
               existing.intervalStart.minute == start.minute,
               existing.intervalEnd.hour == end.hour,
               existing.intervalEnd.minute == end.minute {
                registered += 1
                continue
            }

            let schedule = DeviceActivitySchedule(intervalStart: start, intervalEnd: end, repeats: true)
            do {
                try center.startMonitoring(name, during: schedule)
                registered += 1
            } catch {
                failures.append(
                    MonitoringFailure(
                        activityName: window.activityName,
                        code: MonitoringScheduler.code(for: error),
                        message: MonitoringScheduler.message(for: error)
                    )
                )
            }
        }

        if !budgets.isEmpty {
            let name = DeviceActivityName(ActivityPlanner.budgetActivityName)
            if center.activities.contains(name) && registeredBudgetSignature == MonitoringScheduler.signature(of: budgets) {
                registered += 1
            } else {
                var events: [DeviceActivityEvent.Name: DeviceActivityEvent] = [:]
                for budget in budgets {
                    guard let selection = budget.selection else { continue }
                    let eventName = DeviceActivityEvent.Name(ActivityPlanner.budgetEventName(slot: budget.slot))
                    events[eventName] = MonitoringScheduler.event(for: budget, selection: selection)
                }
                // The whole day, a minute short: an interval cannot start and
                // end at the same time. The start callback at midnight lifts
                // yesterday's reached budgets.
                let schedule = DeviceActivitySchedule(
                    intervalStart: DateComponents(hour: 0, minute: 0),
                    intervalEnd: DateComponents(hour: 23, minute: 59),
                    repeats: true
                )
                do {
                    try center.startMonitoring(name, during: schedule, events: events)
                    registered += 1
                } catch {
                    failures.append(
                        MonitoringFailure(
                            activityName: ActivityPlanner.budgetActivityName,
                            code: MonitoringScheduler.code(for: error),
                            message: MonitoringScheduler.message(for: error)
                        )
                    )
                }
            }
        }

        let requested = windows.count + (budgets.isEmpty ? 0 : 1)
        return MonitoringReport(requested: requested, registered: registered, failures: failures, at: now)
    }

    /// Stops every activity ScrollVow registered.
    func stopAll() {
        let ours = center.activities.filter { isOurs($0) }
        if !ours.isEmpty {
            center.stopMonitoring(ours)
        }
    }

    func registeredActivityNames() -> Set<String> {
        Set(center.activities.filter { isOurs($0) }.map(\.rawValue))
    }

    static func code(for error: Error) -> String {
        guard let monitoringError = error as? DeviceActivityCenter.MonitoringError else {
            return "unknown"
        }
        switch monitoringError {
        case .excessiveActivities: return "excessive_activities"
        case .intervalTooLong: return "interval_too_long"
        case .intervalTooShort: return "interval_too_short"
        case .invalidDateComponents: return "invalid_date_components"
        case .unauthorized: return "unauthorized"
        @unknown default: return "unknown"
        }
    }

    static func message(for error: Error) -> String {
        guard let monitoringError = error as? DeviceActivityCenter.MonitoringError else {
            return "iOS could not start monitoring this window."
        }
        switch monitoringError {
        case .excessiveActivities:
            return "iOS can monitor at most \(PolicyLimits.maxMonitoredActivities) time windows at once."
        case .intervalTooLong:
            return "iOS rejected this window as too long."
        case .intervalTooShort:
            return "iOS cannot monitor windows shorter than \(PolicyLimits.minWindowMinutes) minutes."
        case .invalidDateComponents:
            return "iOS rejected the start or end time of this window."
        case .unauthorized:
            return "Screen Time access is required before schedules can be monitored."
        @unknown default:
            return "iOS could not start monitoring this window."
        }
    }
}
