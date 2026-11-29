import Foundation

// The Foundation Models integration.
//
// Two guards keep the app usable everywhere:
//
//  * compile time - `#if canImport(FoundationModels)` means the project still
//    builds with an SDK that predates the framework. Defining the compilation
//    condition SCROLLVOW_DISABLE_AI removes the integration entirely.
//  * run time - every entry point checks `#available(iOS 26.0, *)`, because
//    the app's deployment target is iOS 17.
//
// When either guard fails, `AIBackend.availability()` reports why and the app
// uses its deterministic fallbacks.

#if canImport(FoundationModels) && !SCROLLVOW_DISABLE_AI
import FoundationModels

enum AIBackend {
    static func availability() -> AIAvailability {
        guard #available(iOS 26.0, *) else { return .unsupportedOS }
        return OnDeviceModel.availability()
    }

    static func routineDraft(from text: String) async throws -> RoutineDraft {
        guard #available(iOS 26.0, *) else { throw AIFailure.unavailable }
        return try await OnDeviceModel.routineDraft(from: text)
    }

    static func insight(facts: [String], period: String, goal: String?) async throws -> String {
        guard #available(iOS 26.0, *) else { throw AIFailure.unavailable }
        return try await OnDeviceModel.insight(facts: facts, period: period, goal: goal)
    }

    static func encouragements(goal: String) async throws -> [String] {
        guard #available(iOS 26.0, *) else { throw AIFailure.unavailable }
        return try await OnDeviceModel.encouragements(goal: goal)
    }

    static func answer(question: String, facts: [String]) async throws -> String {
        guard #available(iOS 26.0, *) else { throw AIFailure.unavailable }
        return try await OnDeviceModel.answer(question: question, facts: facts)
    }

    static func failure(from error: Error) -> AIFailure {
        guard #available(iOS 26.0, *) else { return .generationFailed }
        return OnDeviceModel.failure(from: error)
    }
}

// MARK: - Guided generation types

@available(iOS 26.0, *)
@Generable(description: "Recurring protected time windows found in a person's description of their routine.")
struct GeneratedRoutine {
    @Guide(description: "The protected windows. Leave empty when the description contains no times.", .maximumCount(6))
    var windows: [GeneratedWindow]
}

@available(iOS 26.0, *)
@Generable(description: "One recurring window of protected time.")
struct GeneratedWindow {
    @Guide(description: "What the window is for.", .anyOf(["office", "sleep", "study", "gym", "custom"]))
    var kind: String

    @Guide(description: "A short label such as Office hours or Sleep.")
    var label: String

    @Guide(description: "Start hour on a 24-hour clock.", .range(0...23))
    var startHour: Int

    @Guide(description: "Start minute.", .range(0...59))
    var startMinute: Int

    @Guide(description: "End hour on a 24-hour clock. It is earlier than the start hour when the window runs past midnight.", .range(0...23))
    var endHour: Int

    @Guide(description: "End minute.", .range(0...59))
    var endMinute: Int

    @Guide(description: "The days the window starts on, written as mon, tue, wed, thu, fri, sat or sun.", .maximumCount(7))
    var days: [String]
}

@available(iOS 26.0, *)
@Generable(description: "Short supportive messages.")
struct GeneratedEncouragements {
    @Guide(description: "Three different messages, each under 90 characters, with no numbers and no emoji.", .count(3))
    var messages: [String]
}

// MARK: - The on-device model

@available(iOS 26.0, *)
enum OnDeviceModel {
    /// The on-device system model, named explicitly. No other model type from
    /// the framework is used anywhere in this project.
    private static var model: SystemLanguageModel { SystemLanguageModel.default }

    /// Greedy sampling: the same input gives the same output.
    private static var options: GenerationOptions {
        GenerationOptions(sampling: .greedy, temperature: nil, maximumResponseTokens: 600)
    }

    static func availability() -> AIAvailability {
        switch model.availability {
        case .available:
            return model.supportsLocale() ? .available : .unsupportedLocale
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible:
                return .deviceNotEligible
            case .appleIntelligenceNotEnabled:
                return .appleIntelligenceNotEnabled
            case .modelNotReady:
                return .modelNotReady
            @unknown default:
                return .unavailable("unrecognised reason")
            }
        }
    }

    /// A fresh session for one request. `tools: []` is the point: the model is
    /// given nothing it could call, so it has no way to act on the device.
    private static func makeSession(instructions text: String) -> LanguageModelSession {
        LanguageModelSession(model: model, tools: [], instructions: { text })
    }

    static func routineDraft(from text: String) async throws -> RoutineDraft {
        let session = makeSession(instructions: """
            You extract recurring protected time windows from a description of a person's routine. \
            Only include windows the description actually states. Do not invent times or days. \
            Use a 24-hour clock. A window that runs past midnight has an end time earlier than its start time.
            """)
        let response = try await session.respond(
            generating: GeneratedRoutine.self,
            includeSchemaInPrompt: true,
            options: options
        ) {
            text
        }
        let windows = response.content.windows.map { window in
            RoutineDraft.Window(
                kind: window.kind,
                label: window.label,
                startHour: window.startHour,
                startMinute: window.startMinute,
                endHour: window.endHour,
                endMinute: window.endMinute,
                days: window.days
            )
        }
        return RoutineDraft(windows: windows)
    }

    static func insight(facts: [String], period: String, goal: String?) async throws -> String {
        let session = makeSession(instructions: """
            You write a short, calm, supportive summary for someone using an app that blocks distracting apps \
            during hours they chose. Use only the facts you are given. Never state a number that is not in the \
            facts. Never estimate time saved or time spent in apps. Do not give medical advice. \
            Write two or three plain sentences with no lists, headings or emoji.
            """)
        var lines = ["Period: \(period)"]
        if let goal, !goal.isEmpty {
            lines.append("The person's goal: \(goal)")
        }
        lines.append("Facts:")
        lines.append(contentsOf: facts.map { "- \($0)" })
        let prompt = lines.joined(separator: "\n")
        let response = try await session.respond(options: options) { prompt }
        return response.content
    }

    static func encouragements(goal: String) async throws -> [String] {
        let session = makeSession(instructions: """
            You write short, kind, non-judgemental reminders that a person will see when they try to open an app \
            they chose to block. Speak to them directly. Never shame, never mention numbers, never use emoji.
            """)
        let response = try await session.respond(
            generating: GeneratedEncouragements.self,
            includeSchemaInPrompt: true,
            options: options
        ) {
            "The person's goal: \(goal)"
        }
        return response.content.messages
    }

    static func answer(question: String, facts: [String]) async throws -> String {
        let session = makeSession(instructions: """
            You are a read-only assistant inside an app that blocks distracting apps during hours the person \
            chose. Answer using only the facts you are given. You cannot change schedules, settings, blocked \
            apps, restrictions or PINs, and you cannot unlock anything; if asked to, say that changes are made \
            in the Schedule and Settings tabs and follow the app's delay rules. If the facts do not contain the \
            answer, say you do not have that information. Never invent numbers. Keep the answer under 110 words \
            in plain sentences.
            """)
        var lines = ["Facts:"]
        lines.append(contentsOf: facts.map { "- \($0)" })
        lines.append("")
        lines.append("Question: \(question)")
        let prompt = lines.joined(separator: "\n")
        let response = try await session.respond(options: options) { prompt }
        return response.content
    }

    static func failure(from error: Error) -> AIFailure {
        guard let generationError = error as? LanguageModelSession.GenerationError else {
            return .generationFailed
        }
        switch generationError {
        case .guardrailViolation:
            return AIFailure(code: "guardrail", message: "The on-device model declined that request.")
        case .refusal:
            return AIFailure(code: "refusal", message: "The on-device model declined that request.")
        case .exceededContextWindowSize:
            return AIFailure(code: "too_long", message: "That was too long for the on-device model. Try something shorter.")
        case .unsupportedLanguageOrLocale:
            return AIFailure(code: "unsupported_language", message: "The on-device model does not support that language yet.")
        case .assetsUnavailable:
            return AIFailure(code: "model_not_ready", message: "The on-device model is not ready yet. Try again later.")
        default:
            return .generationFailed
        }
    }
}

#else

/// Built without Foundation Models (an older SDK, or SCROLLVOW_DISABLE_AI).
enum AIBackend {
    static func availability() -> AIAvailability { .unsupportedOS }

    static func routineDraft(from text: String) async throws -> RoutineDraft {
        throw AIFailure.unavailable
    }

    static func insight(facts: [String], period: String, goal: String?) async throws -> String {
        throw AIFailure.unavailable
    }

    static func encouragements(goal: String) async throws -> [String] {
        throw AIFailure.unavailable
    }

    static func answer(question: String, facts: [String]) async throws -> String {
        throw AIFailure.unavailable
    }

    static func failure(from error: Error) -> AIFailure { .generationFailed }
}

#endif
