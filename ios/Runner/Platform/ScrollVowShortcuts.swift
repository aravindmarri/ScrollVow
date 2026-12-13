import AppIntents
import Foundation

// Shortcuts and Siri.
//
// A shortcut can only add protection or report on it. Nothing here can end a
// session, remove a schedule or weaken anything: those stay in the app, behind
// the delay, the partner and the VowKey. That is what makes it safe to run a
// shortcut from an automation ("when I arrive at the library", "at 22:00",
// "when my Work Focus turns on") with nobody looking.

/// Starts a focus session on the main blocked list, now, for a number of
/// minutes. The same thing as Vows → Focus session in the app.
struct StartFocusSessionIntent: AppIntent {
    static let title: LocalizedStringResource = "Start a focus session"
    static let description = IntentDescription(
        "Blocks your main list from now, for the minutes you choose. A shortcut can only add protection; ending a session early stays in ScrollVow."
    )
    static let openAppWhenRun = false

    @Parameter(title: "Minutes", default: 30, inclusiveRange: (5, 240))
    var minutes: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Start a \(\.$minutes)-minute focus session")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = await AppEngine.shared.startFocusSessionFromShortcut(minutes: minutes)
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

/// Says whether ScrollVow's rules protect this minute. Reads only.
struct ProtectionStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Check protection"
    static let description = IntentDescription(
        "Says whether ScrollVow's schedules protect you right now. It reads the rules; it cannot see what iOS is showing."
    )
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> & ProvidesDialog {
        let (isProtected, message) = AppEngine.shared.protectionSummaryForShortcut()
        return .result(value: isProtected, dialog: IntentDialog(stringLiteral: message))
    }
}

struct ScrollVowShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartFocusSessionIntent(),
            phrases: [
                "Start a focus session in \(.applicationName)",
                "Focus with \(.applicationName)",
            ],
            shortTitle: "Focus session",
            systemImageName: "lock.fill"
        )
        AppShortcut(
            intent: ProtectionStatusIntent(),
            phrases: [
                "Am I protected in \(.applicationName)",
                "Check \(.applicationName)",
            ],
            shortTitle: "Check protection",
            systemImageName: "shield"
        )
    }
}

extension AppEngine {
    /// The prefix the Flutter side gives focus sessions (`VowActions.focusPrefix`),
    /// so that the app treats a session started here like its own.
    static let focusSessionPrefix = "focus-"

    /// Starts a focus session through the one entry point for changes. Each
    /// step strengthens protection, so none needs the PIN or a VowKey; if the
    /// engine says otherwise, the session is abandoned and nothing is left
    /// half made.
    func startFocusSessionFromShortcut(minutes requested: Int) async -> String {
        let minutes = min(max(requested, 5), 240)
        let view = policyView()
        guard view.isReadable else {
            return "ScrollVow could not read its settings. Open the app to check them."
        }
        guard view.policy.isActivated else {
            return "Set up ScrollVow first: open the app and choose what to block."
        }

        // Finished sessions are cleared first so they do not use up the vows
        // a policy can hold. Deleting a finished vow loosens nothing.
        for vow in view.policy.vows where vow.id.hasPrefix(AppEngine.focusSessionPrefix) {
            let state = VowEngine.state(of: vow, in: view.policy, today: view.today)
            if state == .completed || state == .interrupted {
                _ = await submit(.deleteVow(id: vow.id), pin: nil)
            }
        }

        let now = Date()
        let (today, minute) = ScheduleEvaluator.calendarPosition(
            of: EvaluationInstant(date: now, timeZone: .current)
        )
        let id = AppEngine.focusSessionPrefix + String(Int64(now.timeIntervalSince1970 * 1_000_000), radix: 36)
        let vow = Vow(
            id: id,
            name: "Focus session",
            mode: .focus,
            startDay: today,
            lastDay: today,
            cooldownMinutes: 0
        )
        let schedule = FocusSchedule(
            id: id + "-time",
            name: "Focus session",
            kind: .custom,
            isEnabled: true,
            windows: [
                ScheduleWindow(
                    weekdayMask: 1 << LocalDay.weekday(today),
                    startMinute: minute,
                    endMinute: (minute + minutes) % ScheduleWindow.minutesPerDay
                ),
            ],
            selectionSlot: nil,
            vowId: id
        )

        for operation in [PolicyOperation.upsertVow(vow), .upsertSchedule(schedule), .commitVow(id: id)] {
            let result = await submit(operation, pin: nil)
            guard case .applied = result.outcome else {
                _ = await submit(.deleteVow(id: id), pin: nil)
                if case .rejected(_, let message) = result.outcome {
                    return "The session did not start. \(message)"
                }
                return "The session did not start. Open ScrollVow to see why."
            }
        }
        let end = now.addingTimeInterval(TimeInterval(minutes * 60))
        let time = end.formatted(date: .omitted, time: .shortened)
        return "Focus session started. Your main list is blocked until \(time)."
    }

    /// Whether the rules protect this minute, in a sentence.
    func protectionSummaryForShortcut() -> (Bool, String) {
        let view = policyView()
        guard view.isReadable else {
            return (false, "ScrollVow could not read its settings. Open the app to check them.")
        }
        guard view.policy.isActivated else {
            return (false, "ScrollVow is not set up yet.")
        }
        let kinds = ScheduleEvaluator.activeKinds(
            view.policy,
            at: EvaluationInstant(date: Date(), timeZone: .current)
        )
        if kinds.isEmpty {
            return (false, "Not protected right now: no schedule is running.")
        }
        let names = kinds.map(\.displayName).sorted().joined(separator: ", ")
        return (true, "Protected right now by \(names). Open ScrollVow to see how sure it is.")
    }
}
