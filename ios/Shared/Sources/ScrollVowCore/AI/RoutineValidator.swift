import Foundation

/// A routine as proposed by the on-device language model, before any of it has
/// been checked. Plain data: this module has no dependency on FoundationModels.
struct RoutineDraft: Equatable, Sendable {
    struct Window: Equatable, Sendable {
        var kind: String
        var label: String
        var startHour: Int
        var startMinute: Int
        var endHour: Int
        var endMinute: Int
        var days: [String]
    }

    var windows: [Window]
}

struct ValidatedRoutine: Equatable, Sendable {
    /// Schedules that satisfy every rule in `PolicyValidator`.
    var schedules: [FocusSchedule]
    /// Plain-language notes about anything that was dropped.
    var notes: [String]
}

/// Deterministic gatekeeper for AI-generated schedules.
///
/// Model output is treated as untrusted input. It is parsed, bounds-checked
/// and validated here by ordinary code; anything that does not fit is dropped
/// with a note rather than "repaired" by guesswork. The result is only ever a
/// *proposal*: the bridge returns it to the review screen and nothing is
/// enforced until the user confirms.
enum RoutineValidator {
    static let maxWindows = 6

    static func validate(_ draft: RoutineDraft, makeIdentifier: () -> String = { UUID().uuidString }) -> ValidatedRoutine {
        var notes: [String] = []
        var windowsByKind: [ScheduleKind: [ScheduleWindow]] = [:]
        var labelByKind: [ScheduleKind: String] = [:]
        var kindOrder: [ScheduleKind] = []

        if draft.windows.count > maxWindows {
            notes.append("Only the first \(maxWindows) suggested windows were considered.")
        }

        for (index, proposed) in draft.windows.prefix(maxWindows).enumerated() {
            let position = index + 1
            guard (0...23).contains(proposed.startHour), (0...23).contains(proposed.endHour),
                  (0...59).contains(proposed.startMinute), (0...59).contains(proposed.endMinute) else {
                notes.append("Suggestion \(position) had a time outside the day and was dropped.")
                continue
            }
            let mask = weekdayMask(from: proposed.days)
            guard mask != 0 else {
                notes.append("Suggestion \(position) had no recognisable days and was dropped.")
                continue
            }

            let window = ScheduleWindow(
                weekdayMask: mask,
                startMinute: proposed.startHour * 60 + proposed.startMinute,
                endMinute: proposed.endHour * 60 + proposed.endMinute
            )
            do {
                try PolicyValidator.validate(window)
            } catch {
                notes.append("Suggestion \(position) was shorter than \(PolicyLimits.minWindowMinutes) minutes and was dropped.")
                continue
            }

            let kind = ScheduleKind(rawValue: proposed.kind.lowercased()) ?? .custom
            if windowsByKind[kind] == nil {
                kindOrder.append(kind)
                labelByKind[kind] = cleanedLabel(proposed.label, fallback: kind.displayName)
            }
            var existing = windowsByKind[kind] ?? []
            if existing.count >= PolicyLimits.maxWindowsPerSchedule {
                notes.append("Suggestion \(position) exceeded the number of windows a schedule can hold.")
                continue
            }
            if !existing.contains(window) {
                existing.append(window)
            }
            windowsByKind[kind] = existing
        }

        var schedules: [FocusSchedule] = []
        for kind in kindOrder {
            let schedule = FocusSchedule(
                id: makeIdentifier(),
                name: labelByKind[kind] ?? kind.displayName,
                kind: kind,
                isEnabled: true,
                windows: windowsByKind[kind] ?? []
            )
            do {
                try PolicyValidator.validate(schedule)
                schedules.append(schedule)
            } catch {
                notes.append("The suggested \(kind.displayName.lowercased()) schedule was not valid and was dropped.")
            }
        }

        if schedules.isEmpty && notes.isEmpty {
            notes.append("No protected hours could be recognised in that description.")
        }
        return ValidatedRoutine(schedules: schedules, notes: notes)
    }

    /// Accepts day names, common abbreviations and the group words
    /// "weekdays", "weekends" and "daily". Anything else is ignored.
    static func weekdayMask(from days: [String]) -> Int {
        var mask = 0
        for raw in days {
            let token = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            switch token {
            case "mon", "monday": mask |= 1 << 0
            case "tue", "tues", "tuesday": mask |= 1 << 1
            case "wed", "wednesday": mask |= 1 << 2
            case "thu", "thur", "thurs", "thursday": mask |= 1 << 3
            case "fri", "friday": mask |= 1 << 4
            case "sat", "saturday": mask |= 1 << 5
            case "sun", "sunday": mask |= 1 << 6
            case "weekday", "weekdays": mask |= 0b001_1111
            case "weekend", "weekends": mask |= 0b110_0000
            case "daily", "everyday", "every day", "all": mask |= ScheduleWindow.allWeekdaysMask
            default: break
            }
        }
        return mask
    }

    static func cleanedLabel(_ label: String, fallback: String) -> String {
        let singleLine = label
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !singleLine.isEmpty else { return fallback }
        return String(singleLine.prefix(PolicyLimits.maxNameLength))
    }
}

/// Rejects generated prose that states a number the app did not supply.
///
/// Weekly insights and assistant answers are generated from a short list of
/// verified facts. A language model can still invent a figure, so every number
/// in the output is checked against the numbers in those facts. If even one is
/// not grounded, the caller discards the generated text and shows the
/// deterministic summary instead. The app would rather say less than state a
/// statistic it cannot stand behind.
enum NumericGrounding {
    /// Numbers appearing in `text`, normalised (no thousands separators, no
    /// trailing zeros after a decimal point).
    static func numbers(in text: String) -> [String] {
        var results: [String] = []
        var current = ""
        let characters = Array(text)

        func flush() {
            guard !current.isEmpty else { return }
            results.append(normalize(current))
            current = ""
        }

        for (index, character) in characters.enumerated() {
            if character.isASCII, character.isNumber {
                current.append(character)
                continue
            }
            let isSeparator = character == "." || character == ","
            let nextIsDigit = index + 1 < characters.count
                && characters[index + 1].isASCII
                && characters[index + 1].isNumber
            if isSeparator, !current.isEmpty, nextIsDigit {
                // "1,250" is one number; "7.5" keeps its decimal point.
                if character == "." {
                    current.append(character)
                }
                continue
            }
            flush()
        }
        flush()
        return results
    }

    static func normalize(_ number: String) -> String {
        guard number.contains(".") else {
            let trimmed = number.drop { $0 == "0" }
            return trimmed.isEmpty ? "0" : String(trimmed)
        }
        var text = number
        while text.hasSuffix("0") {
            text.removeLast()
        }
        if text.hasSuffix(".") {
            text.removeLast()
        }
        let trimmed = text.drop { $0 == "0" }
        if trimmed.isEmpty { return "0" }
        return trimmed.hasPrefix(".") ? "0" + trimmed : String(trimmed)
    }

    /// Numbers in `text` that do not appear in any of `facts`.
    static func ungroundedNumbers(in text: String, facts: [String]) -> [String] {
        var allowed = Set<String>()
        for fact in facts {
            for number in numbers(in: fact) {
                allowed.insert(number)
            }
        }
        return numbers(in: text).filter { !allowed.contains($0) }
    }

    static func isGrounded(_ text: String, facts: [String]) -> Bool {
        ungroundedNumbers(in: text, facts: facts).isEmpty
    }
}
