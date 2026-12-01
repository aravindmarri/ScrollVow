import DeviceActivity
import Foundation

/// The DeviceActivity monitor extension.
///
/// iOS launches this small native process at every schedule boundary, whether
/// or not the ScrollVow app is running. It contains no Flutter code and never
/// starts the Flutter engine: enforcement must not depend on either.
///
/// Every callback does the same thing - it asks the shared
/// `ProtectionReconciler` to re-evaluate the whole policy and bring the named
/// ManagedSettings stores in line with it. The activity that fired is only a
/// wake-up call. That is why:
///
///  * a schedule that applies on some weekdays can be registered as a single
///    daily activity (the weekday is checked here, against the policy);
///  * one source ending cannot clear the shields of another;
///  * re-registering schedules while a window is open (which makes iOS send
///    `intervalDidEnd`) does not lower the shield.
///
/// The class name is referenced by NSExtensionPrincipalClass in Info.plist.
final class DeviceActivityMonitorExtension: DeviceActivityMonitor {
    private let context = EnforcementContext.make(process: "monitor")

    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        reconcile(.intervalStart(activity.rawValue))
    }

    override func intervalDidEnd(for activity: DeviceActivityName) {
        super.intervalDidEnd(for: activity)
        reconcile(.intervalEnd(activity.rawValue))
    }

    /// iOS says the time spent in a budgeted list has reached its daily
    /// budget. That is all it says: no usage figure reaches this extension.
    override func eventDidReachThreshold(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) {
        super.eventDidReachThreshold(event, activity: activity)
        guard let context, let slot = ActivityPlanner.budgetSlot(fromEvent: event.rawValue) else { return }
        context.reconciler.recordBudgetReached(slot: slot)
        reconcile(.budgetReached(slot))
    }

    private func reconcile(_ trigger: ReconcileTrigger) {
        guard let context else {
            // The App Group container is unavailable, so there is no policy to
            // read. Nothing is cleared.
            return
        }
        let outcome = context.reconciler.reconcile(trigger: trigger)
        if outcome.failedClosed {
            context.log.log(.error, "monitor", "\(trigger.label): configuration unreadable, shields left unchanged")
        } else {
            context.log.log(.info, "monitor", "\(trigger.label): \(outcome.appliedKinds.count) active sources")
        }
    }
}
