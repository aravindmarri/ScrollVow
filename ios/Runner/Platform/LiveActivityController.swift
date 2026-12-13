import ActivityKit
import Foundation
import UIKit

/// Keeps the protection Live Activity in step with the policy: started when
/// a window that ends within eight hours is on, updated when its end moves,
/// ended when nothing protects.
///
/// iOS lets an app start a Live Activity only while it is in the foreground,
/// so it starts the next time ScrollVow is opened during a window. The user
/// can turn Live Activities off for ScrollVow in iOS Settings; then nothing
/// is shown. Nothing here is logged.
@MainActor
enum LiveActivityController {
    static func sync(policy: PolicyDocument?, now: Date = Date()) async {
        let running = Activity<ProtectionActivityAttributes>.activities
        let plan = ActivityAuthorizationInfo().areActivitiesEnabled
            ? LiveActivityPlan.make(policy: policy, at: now, timeZone: .current)
            : nil

        guard let plan else {
            for activity in running {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            return
        }

        let state = ProtectionActivityAttributes.ContentState(kind: plan.kind, until: plan.until)
        let content = ActivityContent(state: state, staleDate: plan.until)
        if let current = running.first {
            if current.content.state != state {
                await current.update(content)
            }
            for extra in running.dropFirst() {
                await extra.end(nil, dismissalPolicy: .immediate)
            }
            return
        }

        guard UIApplication.shared.applicationState == .active else { return }
        // Refused when the system allows no more activities; the widgets
        // still show the same thing.
        _ = try? Activity.request(attributes: ProtectionActivityAttributes(), content: content, pushType: nil)
    }
}
