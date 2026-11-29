import Foundation

enum ShieldSubject: Sendable {
    case application
    case website
}

struct ShieldCopy: Equatable, Sendable {
    var title: String
    var subtitle: String
    var primaryButton: String
}

/// The words shown on the blocked-app screen.
///
/// The shield is a static screen drawn by iOS: it is configured once when it
/// appears and is not refreshed while it is visible. So this never produces a
/// countdown. It states the scheduled release *time*, which stays true however
/// long the screen is left open, and only when the device clock alone accounts
/// for the shield.
///
/// The tone is deliberate: calm, in the user's own voice, never shaming.
enum ShieldCopywriter {
    static let title = "You chose to protect this time."
    static let primaryButton = "Go Back"
    static let closing = "Return to what matters."

    static func compose(
        subject: ShieldSubject,
        policy: PolicyDocument?,
        instant: EvaluationInstant,
        approvedMessages: [String] = [],
        locale: Locale = .current
    ) -> ShieldCopy {
        var sentences: [String] = []

        let evaluation = policy.map { ScheduleEvaluator.evaluate($0, at: instant) }
        if let evaluation, evaluation.isActive {
            sentences.append(reasonSentence(for: evaluation, instant: instant, locale: locale))
        } else {
            switch subject {
            case .application:
                sentences.append("This app is unavailable during your protected hours.")
            case .website:
                sentences.append("This site is unavailable during your protected hours.")
            }
        }

        sentences.append(closingLine(approvedMessages: approvedMessages, instant: instant))
        return ShieldCopy(
            title: title,
            subtitle: sentences.joined(separator: " "),
            primaryButton: primaryButton
        )
    }

    static func reasonSentence(
        for evaluation: ProtectionEvaluation,
        instant: EvaluationInstant,
        locale: Locale
    ) -> String {
        let subjectText: String
        if evaluation.activeScheduleNames.count == 1, let name = evaluation.activeScheduleNames.first {
            subjectText = "\u{201C}\(name)\u{201D} is"
        } else {
            subjectText = "Your protected hours are"
        }

        if evaluation.isContinuous {
            return "\(subjectText) on around the clock."
        }
        guard let release = evaluation.releaseAt else {
            return "\(subjectText) on right now."
        }
        return "\(subjectText) on until \(releaseText(release, from: instant, locale: locale))."
    }

    /// "5:00 PM" when the release is later today, "Tue 7:00 AM" otherwise.
    static func releaseText(_ release: Date, from instant: EvaluationInstant, locale: Locale) -> String {
        let calendar = WeekClock.calendar(in: instant.timeZone)
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = instant.timeZone
        if calendar.isDate(release, inSameDayAs: instant.date) {
            formatter.dateStyle = .none
            formatter.timeStyle = .short
        } else {
            formatter.setLocalizedDateFormatFromTemplate("EEEjmm")
        }
        return formatter.string(from: release)
    }

    /// One of the messages the user approved, chosen by the day so it is stable
    /// for the whole day. No language model runs when a shield is shown.
    static func closingLine(approvedMessages: [String], instant: EvaluationInstant) -> String {
        let usable = approvedMessages
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0.count <= 120 }
        guard !usable.isEmpty else { return closing }
        let calendar = WeekClock.calendar(in: instant.timeZone)
        let dayOfYear = calendar.ordinality(of: .day, in: .year, for: instant.date) ?? 1
        return usable[dayOfYear % usable.count]
    }
}
