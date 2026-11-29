import Foundation

enum AIAvailability: Equatable {
    case available
    case disabledByUser
    case unsupportedOS
    case deviceNotEligible
    case appleIntelligenceNotEnabled
    case modelNotReady
    case unsupportedLocale
    case unavailable(String)

    var detail: String? {
        switch self {
        case .available:
            return nil
        case .disabledByUser:
            return "On-device AI features are turned off in Settings."
        case .unsupportedOS:
            return "Apple Intelligence features need iOS 26 or later. Everything else works without them."
        case .deviceNotEligible:
            return "This device does not support Apple Intelligence. Everything else works without it."
        case .appleIntelligenceNotEnabled:
            return "Turn on Apple Intelligence in the Settings app to use these features."
        case .modelNotReady:
            return "The on-device model is still being prepared by iOS. Try again later."
        case .unsupportedLocale:
            return "The on-device model does not support this device's language yet."
        case .unavailable(let reason):
            return "On-device AI is unavailable (\(reason))."
        }
    }
}

struct AIFailure: Error, Equatable {
    var code: String
    var message: String

    static let unavailable = AIFailure(code: "ai_unavailable", message: "On-device AI is not available right now.")
    static let busy = AIFailure(code: "ai_busy", message: "Another request is still being generated.")
    static let emptyInput = AIFailure(code: "empty_input", message: "There is nothing to work from yet.")
    static let ungrounded = AIFailure(
        code: "ungrounded_output",
        message: "The generated text mentioned a figure the app could not verify, so it was discarded."
    )
    static let generationFailed = AIFailure(
        code: "generation_failed",
        message: "The on-device model could not complete the request."
    )
}

/// Optional, on-device, advisory AI.
///
/// Hard rules for everything in this folder:
///
///  * **On-device only.** The only model used is `SystemLanguageModel` from
///    Apple's Foundation Models framework. `PrivateCloudComputeLanguageModel`
///    is never referenced, there is no cloud fallback, and no network request
///    is made.
///  * **No authority.** The model is created without tools. It receives a
///    prompt and returns text or a typed value; it has no reference to the
///    policy store, the strict-mode engine, ManagedSettings, the PIN vault or
///    the authorization centre, so it cannot change or weaken protection.
///  * **Untrusted output.** Generated schedules pass through
///    `RoutineValidator`; generated prose passes through `NumericGrounding`.
///    Nothing generated is ever applied without the user confirming it.
///  * **Optional.** When the model is unavailable every caller falls back to
///    deterministic behaviour. No core feature depends on this class.
@MainActor
final class AIService {
    static let maxInputCharacters = 1_200
    static let maxFacts = 40

    private let isEnabledByUser: () -> Bool
    private var isGenerating = false

    init(isEnabledByUser: @escaping () -> Bool) {
        self.isEnabledByUser = isEnabledByUser
    }

    func availability() -> AIAvailability {
        guard isEnabledByUser() else { return .disabledByUser }
        return AIBackend.availability()
    }

    // MARK: Feature 1 - natural language routine

    /// Turns a description of a routine into validated schedule proposals.
    func routine(from text: String) async throws -> ValidatedRoutine {
        let input = AIService.clipped(text)
        guard !input.isEmpty else { throw AIFailure.emptyInput }
        let draft = try await run { try await AIBackend.routineDraft(from: input) }
        // Deterministic validation. The model's output is only a proposal.
        return RoutineValidator.validate(draft)
    }

    // MARK: Features 2 and 3 - insights and suggestions

    /// A short summary written from `facts` and nothing else.
    func insight(facts: [String], period: String, goal: String?) async throws -> String {
        let usableFacts = Array(facts.prefix(AIService.maxFacts))
        guard !usableFacts.isEmpty else { throw AIFailure.emptyInput }
        let text = try await run {
            try await AIBackend.insight(facts: usableFacts, period: period, goal: goal.map(AIService.clipped))
        }
        let cleaned = AIService.cleaned(text)
        guard !cleaned.isEmpty else { throw AIFailure.generationFailed }
        // Every figure in the output must come from the supplied facts.
        guard NumericGrounding.isGrounded(cleaned, facts: usableFacts + [period]) else {
            throw AIFailure.ungrounded
        }
        return cleaned
    }

    // MARK: Feature 4 - encouragement

    /// Candidate messages for the shield. The user approves them before any is
    /// stored; the shield never triggers inference.
    func encouragements(goal: String) async throws -> [String] {
        let input = AIService.clipped(goal)
        guard !input.isEmpty else { throw AIFailure.emptyInput }
        let messages = try await run { try await AIBackend.encouragements(goal: input) }
        let usable = messages
            .map(AIService.cleaned)
            .filter { !$0.isEmpty && $0.count <= 120 && NumericGrounding.numbers(in: $0).isEmpty }
        guard !usable.isEmpty else { throw AIFailure.generationFailed }
        return Array(usable.prefix(3))
    }

    // MARK: Feature 5 - read-only assistant

    func answer(question: String, facts: [String]) async throws -> String {
        let input = AIService.clipped(question)
        guard !input.isEmpty else { throw AIFailure.emptyInput }
        let usableFacts = Array(facts.prefix(AIService.maxFacts))
        let text = try await run { try await AIBackend.answer(question: input, facts: usableFacts) }
        let cleaned = AIService.cleaned(text)
        guard !cleaned.isEmpty else { throw AIFailure.generationFailed }
        // Numbers the user typed in the question are allowed back.
        guard NumericGrounding.isGrounded(cleaned, facts: usableFacts + [input]) else {
            throw AIFailure.ungrounded
        }
        return cleaned
    }

    // MARK: Helpers

    private func run<Value>(_ operation: () async throws -> Value) async throws -> Value {
        guard availability() == .available else { throw AIFailure.unavailable }
        guard !isGenerating else { throw AIFailure.busy }
        isGenerating = true
        defer { isGenerating = false }
        do {
            return try await operation()
        } catch let failure as AIFailure {
            throw failure
        } catch {
            throw AIBackend.failure(from: error)
        }
    }

    static func clipped(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(maxInputCharacters))
    }

    static func cleaned(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
