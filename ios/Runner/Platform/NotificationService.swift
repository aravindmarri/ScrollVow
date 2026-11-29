import Foundation
import UserNotifications

/// Optional local notifications. Everything here is scheduled on the device;
/// there is no push service and no server.
///
/// Two kinds exist:
///  * a reminder a few minutes before a protected window begins (opt-in);
///  * a note that a delayed change is ready to be applied.
struct NotificationService {
    static let reminderPrefix = "sv.reminder."
    static let pendingPrefix = "sv.pending."
    /// iOS keeps at most 64 pending local notifications per app.
    static let maxReminders = 40

    private var center: UNUserNotificationCenter { UNUserNotificationCenter.current() }

    func isAuthorized() async -> Bool {
        let settings = await center.notificationSettings()
        return settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
    }

    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// Replaces every reminder with ones that match the policy.
    func rescheduleReminders(for policy: PolicyDocument, minutesBefore: Int) async {
        let pending = await center.pendingNotificationRequests()
        let stale = pending.map(\.identifier).filter { $0.hasPrefix(NotificationService.reminderPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: stale)

        guard minutesBefore > 0, policy.isActivated, await isAuthorized() else { return }

        var scheduled = 0
        for schedule in policy.enabledSchedules {
            for window in schedule.windows {
                for dayIndex in window.weekdayIndexes {
                    guard scheduled < NotificationService.maxReminders else { return }

                    let startOfWindow = dayIndex * WeekCoverage.minutesPerDay + window.startMinute
                    let reminderMinute = WeekCoverage.normalize(startOfWindow - minutesBefore)
                    let reminderDay = reminderMinute / WeekCoverage.minutesPerDay
                    let minuteOfDay = reminderMinute % WeekCoverage.minutesPerDay

                    var components = DateComponents()
                    // Monday-based index to Calendar weekday (1 = Sunday).
                    components.weekday = (reminderDay + 1) % 7 + 1
                    components.hour = minuteOfDay / 60
                    components.minute = minuteOfDay % 60

                    let content = UNMutableNotificationContent()
                    content.title = "Protected time starts soon"
                    content.body = "\u{201C}\(schedule.name)\u{201D} begins in \(minutesBefore) minutes."
                    content.sound = .default

                    let request = UNNotificationRequest(
                        identifier: NotificationService.reminderPrefix + String(scheduled),
                        content: content,
                        trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
                    )
                    try? await center.add(request)
                    scheduled += 1
                }
            }
        }
    }

    /// Keeps one "ready to apply" notification per pending change.
    func syncPendingChangeNotifications(for policy: PolicyDocument, now: Date) async {
        let pending = await center.pendingNotificationRequests()
        let existing = Set(pending.map(\.identifier).filter { $0.hasPrefix(NotificationService.pendingPrefix) })
        let wanted = Set(policy.pendingChanges.map { NotificationService.pendingPrefix + $0.id })

        center.removePendingNotificationRequests(withIdentifiers: Array(existing.subtracting(wanted)))
        guard await isAuthorized() else { return }

        for change in policy.pendingChanges {
            let identifier = NotificationService.pendingPrefix + change.id
            guard !existing.contains(identifier) else { continue }

            let content = UNMutableNotificationContent()
            content.title = "A change is ready"
            content.body = "A change you requested has finished waiting. Open ScrollVow to apply it."
            content.sound = .default

            let delay = max(60, change.effectiveAt.timeIntervalSince(now))
            let request = UNNotificationRequest(
                identifier: identifier,
                content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
            )
            try? await center.add(request)
        }
    }
}
