import DeviceActivity
import Foundation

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
        name.rawValue.hasPrefix(ActivityPlanner.activityPrefix)
    }

    /// Makes the set of monitored activities equal to `windows`.
    func register(_ windows: [MonitoredWindow], now: Date) -> MonitoringReport {
        let desired = Set(windows.map(\.activityName))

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

        return MonitoringReport(requested: windows.count, registered: registered, failures: failures, at: now)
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
