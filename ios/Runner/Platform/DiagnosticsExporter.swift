import Foundation
import UIKit

/// Builds the diagnostics report and hands it to the system share sheet.
///
/// Nothing is ever sent anywhere by ScrollVow itself: the user chooses what to
/// do with the file, or cancels. The report is written to be safe to share. It
/// contains versions, counts and states - not schedule names or times, not
/// tokens, not PINs and not anything typed into or produced by the AI
/// features.
@MainActor
enum DiagnosticsExporter {
    static func report(
        environment: [String: String],
        authorization: AuthorizationService.Status,
        context: EnforcementContext?
    ) -> String {
        var lines: [String] = ["ScrollVow diagnostics", "====================="]

        for key in environment.keys.sorted() {
            lines.append("\(key): \(environment[key] ?? "")")
        }
        lines.append("authorization: \(authorization.state)")

        guard let context else {
            lines.append("app group: unavailable")
            return lines.joined(separator: "\n")
        }

        lines.append("")
        lines.append("Policy")
        switch context.policyStore.load() {
        case .loaded(let policy, let recovered):
            let windowCount = policy.schedules.reduce(0) { $0 + $1.windows.count }
            lines.append("  version: \(policy.version)")
            lines.append("  activated: \(policy.isActivated)")
            lines.append("  strict mode: \(policy.strictMode)")
            lines.append("  change delay (minutes): \(policy.cooldownMinutes)")
            lines.append("  removal guard: \(policy.denyAppRemoval)")
            lines.append("  schedules: \(policy.schedules.count) (\(policy.enabledSchedules.count) enabled, \(windowCount) windows)")
            lines.append("  monitored activities needed: \(ActivityPlanner.activityNames(for: policy).count)")
            // Minutes are not personal; which list a budget is on is a slot.
            lines.append("  daily budgets: " + policy.budgets.map { "list \($0.slot) \($0.minutesPerDay) min" }.joined(separator: ", "))
            lines.append("  pending changes: \(policy.pendingChanges.count)")
            lines.append("  main list: \(policy.selectionCounts.applications) apps, \(policy.selectionCounts.categories) categories, \(policy.selectionCounts.webDomains) sites")
            // Lists are reported by slot and size. Their names were typed by
            // the user and do not belong in a file that may be shared.
            for list in policy.selectionLists.sorted(by: { $0.slot < $1.slot }) {
                let users = policy.schedules.filter { $0.listSlot == list.slot }.count
                lines.append("  list \(list.slot): \(list.counts.total) items, used by \(users) schedules")
            }
            // Vows by state only. Their names and the reasons behind them are
            // the user's own words.
            let ledger = StateFiles.load(TimeLedger.self, from: context.directory.ledgerURL)
            let today = AppEngine.decisionDay(at: Date(), ledger: ledger)
            let states = policy.vows.map { VowEngine.state(of: $0, in: policy, today: today).rawValue }
            lines.append("  vows: \(policy.vows.count)" + (states.isEmpty ? "" : " (\(states.joined(separator: ", ")))"))
            lines.append("  recovered from backup: \(recovered)")
        case .missing:
            lines.append("  not configured")
        case .corrupt(let reason):
            lines.append("  unreadable: \(reason)")
        }

        lines.append("")
        lines.append("Runtime")
        if let runtime = StateFiles.load(RuntimeState.self, from: context.directory.runtimeURL) {
            lines.append("  active sources: \(runtime.activeKinds.map(\.rawValue).joined(separator: ", "))")
            lines.append("  last trigger: \(runtime.lastTrigger ?? "none")")
            lines.append("  conservative hold: \(runtime.conservativeHold)")
            lines.append("  shielded lists: \(runtime.activeSlots.map { String($0) }.joined(separator: ", "))")
            lines.append("  budgets reached: " + runtime.budgetsReached.map { "list \($0.slot) on day \($0.day)" }.joined(separator: ", "))
            lines.append("  lists to choose again: \(runtime.voidedSlots.map { String($0) }.joined(separator: ", "))")
            lines.append("  boundaries missed in a row: \(runtime.missedBoundaries)")
            lines.append("  monitor extension has run: \(runtime.lastExtensionReconcileAt != nil)")
            lines.append("  monitor extension reported an error: \(runtime.lastExtensionErrorAt != nil)")
            lines.append("  issues: \(runtime.lastIssueCodes.joined(separator: ", "))")
            if let monitoring = runtime.monitoring {
                lines.append("  monitoring: \(monitoring.registered)/\(monitoring.requested) registered")
                for failure in monitoring.failures {
                    lines.append("    failed: \(failure.code)")
                }
            } else {
                lines.append("  monitoring: never registered")
            }
        } else {
            lines.append("  no runtime state yet")
        }

        // The history's entries name schedules and vows; only the count goes
        // into a file that may be shared.
        let history = StateFiles.load(ChangeHistory.self, from: context.directory.historyURL)
        lines.append("")
        lines.append("Change history")
        lines.append("  entries: \(history?.records.count ?? 0)")

        let evidence = StateFiles.load(ShieldEvidence.self, from: context.directory.evidenceURL)
        lines.append("")
        lines.append("Evidence")
        lines.append("  shields drawn by iOS (requests seen): \(evidence?.shownCount ?? 0)")

        if let ledger = StateFiles.load(TimeLedger.self, from: context.directory.ledgerURL) {
            lines.append("")
            lines.append("Clock")
            lines.append("  suspicious: \(ledger.isClockSuspicious)")
            lines.append("  restarts observed: \(ledger.rebootCount)")
            lines.append("  time-zone grace active: \(ledger.previousTimeZoneID != nil)")
        }

        lines.append("")
        lines.append("Log")
        let log = context.log.exportText()
        lines.append(log.isEmpty ? "  (diagnostics logging is off or empty)" : log)
        return lines.joined(separator: "\n")
    }

    /// Returns true when the user completed a share action.
    static func share(_ text: String) async -> Bool {
        guard let presenter = ActivityPickerPresenter.topViewController() else { return false }

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("scrollvow-diagnostics.txt")
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            return false
        }

        return await withCheckedContinuation { continuation in
            let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            controller.popoverPresentationController?.sourceView = presenter.view
            controller.popoverPresentationController?.sourceRect = CGRect(
                x: presenter.view.bounds.midX,
                y: presenter.view.bounds.midY,
                width: 1,
                height: 1
            )
            controller.completionWithItemsHandler = { _, completed, _, _ in
                try? FileManager.default.removeItem(at: url)
                continuation.resume(returning: completed)
            }
            presenter.present(controller, animated: true)
        }
    }
}
