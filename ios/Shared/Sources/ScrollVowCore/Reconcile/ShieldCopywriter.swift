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

/// A line the user approved for the shield. With `vowId`, it belongs to that
/// vow and is shown while the vow's schedules are shielding; without, it can
/// be shown at any time.
struct ShieldMessage: Codable, Equatable, Sendable {
    var text: String
    var vowId: String?

    init(text: String, vowId: String? = nil) {
        self.text = text
        self.vowId = vowId
    }

    /// The most a message can be: the shield has room for a sentence.
    static let maxLength = 120
    /// The most messages kept: eight of the user's own and three for each of
    /// twelve vows.
    static let maxCount = 8 + 3 * PolicyLimits.maxVows

    /// Reads the approved messages. Versions before vows stored a plain list
    /// of strings; those are read as messages for any time.
    static func load(from url: URL) -> [ShieldMessage] {
        if let messages = StateFiles.load([ShieldMessage].self, from: url) {
            return messages
        }
        return (StateFiles.load([String].self, from: url) ?? []).map { ShieldMessage(text: $0) }
    }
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
        approvedMessages: [ShieldMessage] = [],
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

        let vows = policy.map { shieldingVows(in: $0, at: instant) } ?? []
        if let vow = vows.first {
            sentences.append(progressSentence(for: vow, today: ScheduleEvaluator.calendarPosition(of: instant).day))
            if vow.mode == .mindful {
                sentences.append(reflectionPrompt(instant: instant))
            }
        }
        sentences.append(
            closingLine(approvedMessages: approvedMessages, vowIds: Set(vows.map(\.id)), instant: instant)
        )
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

    /// The vows whose schedules shield at `instant`, in policy order.
    static func shieldingVows(in policy: PolicyDocument, at instant: EvaluationInstant) -> [Vow] {
        let (day, minute) = ScheduleEvaluator.calendarPosition(of: instant)
        var identifiers: [String] = []
        for schedule in policy.schedules {
            guard let vowId = schedule.vowId, !identifiers.contains(vowId),
                  policy.covers(schedule, day: day, minuteOfDay: minute) else { continue }
            identifiers.append(vowId)
        }
        return identifiers.compactMap { policy.vow(withId: $0) }
    }

    /// "Day 12 of your 30-day vow." The vow's name is left out: the shield can
    /// be seen by anyone holding the phone.
    static func progressSentence(for vow: Vow, today: Int) -> String {
        let number = VowEngine.dayNumber(of: vow, today: today) ?? 1
        if let length = VowEngine.length(of: vow) {
            return length == 1 ? "This is your one-day vow." : "Day \(number) of your \(length)-day vow."
        }
        return "Day \(number) of your vow."
    }

    /// Questions a Mindful vow puts on the shield. Calm, never shaming, and
    /// never an offer to open the app: the shield has no button for that.
    static let reflectionPrompts = [
        "Take a breath. What were you reaching for?",
        "Notice the pull, and let it pass.",
        "Is this how you want to spend the next ten minutes?",
        "What would you rather be doing right now?",
    ]

    /// One reflection prompt, chosen by the day so it is stable for the day.
    static func reflectionPrompt(instant: EvaluationInstant) -> String {
        let calendar = WeekClock.calendar(in: instant.timeZone)
        let dayOfYear = calendar.ordinality(of: .day, in: .year, for: instant.date) ?? 1
        return reflectionPrompts[dayOfYear % reflectionPrompts.count]
    }

    /// One of the messages the user approved, chosen by the day so it is stable
    /// for the whole day. Messages for a vow that is shielding come first; then
    /// messages for any time. No language model runs when a shield is shown.
    static func closingLine(
        approvedMessages: [ShieldMessage],
        vowIds: Set<String> = [],
        instant: EvaluationInstant
    ) -> String {
        let usable = approvedMessages
            .map { ShieldMessage(text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines), vowId: $0.vowId) }
            .filter { !$0.text.isEmpty && $0.text.count <= ShieldMessage.maxLength }
        let forVows = usable.filter { $0.vowId.map(vowIds.contains) ?? false }
        let general = usable.filter { $0.vowId == nil }
        let chosen = forVows.isEmpty ? general : forVows
        guard !chosen.isEmpty else { return closing }
        let calendar = WeekClock.calendar(in: instant.timeZone)
        let dayOfYear = calendar.ordinality(of: .day, in: .year, for: instant.date) ?? 1
        return chosen[dayOfYear % chosen.count].text
    }
}
