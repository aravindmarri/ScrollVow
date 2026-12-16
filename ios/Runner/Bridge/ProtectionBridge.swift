import Flutter
import Foundation
import UIKit

/// The Swift end of the Pigeon bridge (`ProtectionHostApi`).
///
/// This class is deliberately thin: it converts DTOs and forwards to
/// `AppEngine`. It adds no capability of its own, and in particular it has no
/// way to clear shields or overwrite the policy - the generated protocol does
/// not declare one, and every change is routed through
/// `AppEngine.submit`, which applies the strict-mode rules.
///
/// Every requirement in the generated protocol is `async throws`, and Pigeon
/// invokes them from a main-actor task, so this class is main-actor isolated.
@MainActor
final class ProtectionBridge: ProtectionHostApi {
    private let engine: AppEngine
    private let calendars = CalendarReader()
    private let partnerSetup = PartnerCodeSetupPresenter()
    /// The backup file picked last, until it opens or another is picked.
    private var pickedBackup: Data?

    init(engine: AppEngine) {
        self.engine = engine
    }

    /// Registers the bridge and the usage-report platform view with the engine
    /// that Flutter created for the storyboard's view controller.
    static func register(with engineBridge: FlutterImplicitEngineBridge) {
        let registrar = engineBridge.applicationRegistrar
        ProtectionHostApiSetup.setUp(
            binaryMessenger: registrar.messenger(),
            api: ProtectionBridge(engine: AppEngine.shared)
        )
        registrar.register(UsageReportViewFactory(), withId: UsageReportViewFactory.viewType)
    }

    // MARK: Authorization

    func requestAuthorization() async throws -> AuthorizationStatusDto {
        let status = await engine.refreshAuthorization(userInitiated: true)
        if status.isApproved {
            // Access may have just been restored: bring monitoring and shields
            // back in line with the policy straight away.
            _ = await engine.reconcile(.manual, authorization: status)
        }
        return status.dto
    }

    func getAuthorizationStatus() async throws -> AuthorizationStatusDto {
        await engine.refreshAuthorization(userInitiated: false).dto
    }

    // MARK: Selection

    func presentActivityPicker(slot: Int64) async throws -> SelectionSummaryDto {
        await engine.presentPicker(slot: ProtectionBridge.listSlot(slot)).dto
    }

    func getSelectionSummary(slot: Int64) async throws -> SelectionSummaryDto {
        engine.selectionSummary(slot: ProtectionBridge.listSlot(slot)).dto
    }

    /// A slot number from the bridge, kept inside the range that exists.
    private static func listSlot(_ raw: Int64?) -> Int {
        guard let raw else { return SelectionList.mainSlot }
        return min(max(Int(clamping: raw), SelectionList.mainSlot), PolicyLimits.maxCustomLists)
    }

    // MARK: Policy

    func getPolicy() async throws -> PolicySnapshotDto {
        engine.policyView().dto
    }

    func activateProtection(request: ActivationRequestDto) async throws -> PolicyChangeResultDto {
        await engine.activate(
            schedules: request.schedules.map(FocusSchedule.init(dto:)),
            strictMode: request.strictMode,
            cooldownMinutes: Int(clamping: request.cooldownMinutes),
            denyAppRemoval: request.denyAppRemoval,
            selectionLists: request.selectionLists?.map(SelectionList.init(dto:)),
            vows: request.vows?.map(Vow.init(restoring:)),
            budgets: request.budgets?.map(UsageBudget.init(dto:))
        ).dto
    }

    func registerSchedules() async throws -> MonitoringReportDto {
        await engine.registerSchedules().dto
    }

    func reconcileProtection() async throws -> ProtectionStatusDto {
        await engine.reconcile(.appForeground).dto
    }

    func getProtectionStatus() async throws -> ProtectionStatusDto {
        // Reading the status and reconciling are the same operation: the only
        // trustworthy status is one that has just been checked.
        await engine.reconcile(.manual).dto
    }

    func getPendingChanges() async throws -> [PendingChangeDto] {
        engine.policyView().pendingDtos
    }

    func previewPolicyChange(request: PolicyChangeRequestDto) async throws -> PolicyChangePreviewDto {
        let operation: PolicyOperation
        var selectionReduces = false
        if request.kind == .commitSelectionDraft {
            operation = .selectionChange(slot: ProtectionBridge.listSlot(request.intValue))
            selectionReduces = true
        } else if let parsed = PolicyOperation(request: request) {
            operation = parsed
        } else {
            return PolicyChangePreviewDto(
                isValid: false,
                isReduction: false,
                willBeDelayed: false,
                requiresPin: false,
                requiresVowKey: false,
                delaySeconds: 0,
                reasons: [],
                removedMinutesPerWeek: 0,
                errorCode: PolicyValidationError.missingPayload.code,
                message: PolicyValidationError.missingPayload.message
            )
        }

        let preview = engine.preview(operation, selectionReduces: selectionReduces)
        guard let assessment = preview.assessment else {
            return PolicyChangePreviewDto(
                isValid: false,
                isReduction: false,
                willBeDelayed: false,
                requiresPin: false,
                requiresVowKey: false,
                delaySeconds: 0,
                reasons: [],
                removedMinutesPerWeek: 0,
                errorCode: preview.error?.code,
                message: preview.error?.message
            )
        }
        return PolicyChangePreviewDto(
            isValid: true,
            isReduction: assessment.isReduction,
            willBeDelayed: assessment.willBeDelayed,
            requiresPin: preview.requiresPin,
            requiresVowKey: preview.requiresVowKey,
            delaySeconds: Int64(assessment.delaySeconds.rounded()),
            reasons: assessment.reasons.map(\.dto),
            removedMinutesPerWeek: Int64(assessment.removedMinutesPerWeek),
            errorCode: nil,
            message: nil
        )
    }

    func requestPolicyChange(request: PolicyChangeRequestDto) async throws -> PolicyChangeResultDto {
        if request.kind == .commitSelectionDraft {
            return await engine.commitSelectionDraft(
                slot: ProtectionBridge.listSlot(request.intValue),
                pin: request.accountabilityPin
            ).dto
        }
        guard let operation = PolicyOperation(request: request) else {
            return ChangeResult(
                outcome: .rejected(
                    code: PolicyValidationError.missingPayload.code,
                    message: PolicyValidationError.missingPayload.message
                ),
                assessment: nil,
                policy: engine.policyView(),
                monitoring: nil
            ).dto
        }
        return await engine.submit(operation, pin: request.accountabilityPin).dto
    }

    func cancelPendingChange(changeId: String) async throws -> PolicySnapshotDto {
        await engine.cancelPendingChange(id: changeId).dto
    }

    func simulatePolicy(request: SimulationRequestDto) async throws -> SimulationDto {
        // A preview of what the rules say. It reads the policy and writes
        // nothing.
        let dayCount = Int(clamping: request.dayCount)
        let result = engine.simulate(
            draftSchedules: request.draftSchedules?.map(FocusSchedule.init(dto:)),
            dayCount: dayCount
        )
        let days = PolicySimulator.days(startingAt: result.start, in: TimeZone.current, count: result.simulation.days.count)
        return result.simulation.dto(start: result.start, days: days, summaries: result.summaries)
    }

    // MARK: Accountability

    func getAccountabilityStatus() async throws -> AccountabilityStatusDto {
        let status = engine.pinVault.status()
        let reset = engine.policyView().policy.pendingChanges.first { $0.operation.kind == .removeAccountabilityPin }
        return AccountabilityStatusDto(
            isPinSet: status.isPinSet,
            usesPartnerCodes: status.method == .code,
            failedAttempts: Int64(status.failedAttempts),
            lockoutSeconds: Int64(status.lockoutRemaining.rounded(.up)),
            resetPending: reset != nil,
            resetEffectiveAtMs: reset.map { epochMilliseconds($0.effectiveAt) }
        )
    }

    func setAccountabilityPin(newPin: String, currentPin: String?) async throws -> PinOperationResultDto {
        await engine.setPin(newPin, currentPin: currentPin).dto
    }

    func verifyAccountabilityPin(pin: String) async throws -> PinOperationResultDto {
        await engine.verifyPin(pin).dto
    }

    func setUpPartnerCodes(currentPin: String?) async throws -> PinOperationResultDto {
        // A credential already set must be right before anything is shown,
        // so a wrong one never reveals a new secret.
        if engine.pinVault.isPinSet {
            guard let currentPin, !currentPin.isEmpty else { return PinSetResult.currentPinRequired.dto }
            let verification = await engine.verifyPin(currentPin)
            guard verification == .success else { return verification.dto }
        }
        let secret = PartnerCode.randomSecret()
        guard let code = await partnerSetup.present(secret: secret) else {
            return PinOperationResultDto(result: .cancelled, lockoutSeconds: 0, attemptsBeforeLockout: 0, message: nil)
        }
        // The current credential was checked above. The vault checks the
        // confirmation code again; if it has gone stale, nothing changes.
        let result = await engine.storePartnerSecret(secret, confirmationCode: code)
        if result != .success && result != .storageFailure {
            return PinOperationResultDto(
                result: .invalidFormat,
                lockoutSeconds: 0,
                attemptsBeforeLockout: 0,
                message: "The code expired before it was saved. Nothing was changed; try again."
            )
        }
        return result.dto
    }

    func getPartnerApprovals() async throws -> [PartnerApprovalDto] {
        engine.partnerApprovals().map(\.dto)
    }

    // MARK: Encrypted backup

    func exportBackup(contents: String, passphrase: String) async throws -> Bool {
        guard BackupSeal.isAcceptable(passphrase: passphrase) else { return false }
        // Key stretching takes a moment; keep it off the main thread.
        let plain = Data(contents.utf8)
        let sealed = await Task.detached(priority: .userInitiated) {
            BackupSeal.seal(plain, passphrase: passphrase)
        }.value
        guard let sealed else { return false }
        let day = Date().formatted(.iso8601.year().month().day())
        return await BackupFiles.share(sealed, named: "ScrollVow backup \(day).scrollvow")
    }

    func pickBackup() async throws -> Bool {
        pickedBackup = await BackupFiles.pick()
        return pickedBackup != nil
    }

    func openBackup(passphrase: String) async throws -> BackupOpenResultDto {
        guard let file = pickedBackup else { return BackupOpenResultDto(outcome: .noFile, contents: nil) }
        let result = await Task.detached(priority: .userInitiated) {
            BackupSeal.open(file, passphrase: passphrase)
        }.value
        switch result {
        case .success(let data):
            pickedBackup = nil
            guard let text = String(data: data, encoding: .utf8) else {
                return BackupOpenResultDto(outcome: .notABackup, contents: nil)
            }
            return BackupOpenResultDto(outcome: .opened, contents: text)
        case .failure(.notABackup):
            pickedBackup = nil
            return BackupOpenResultDto(outcome: .notABackup, contents: nil)
        case .failure(.cannotOpen):
            return BackupOpenResultDto(outcome: .cannotOpen, contents: nil)
        }
    }

    // MARK: History

    func getProtectionEvents() async throws -> [ProtectionEventDto] {
        guard let context = engine.context else { return [] }
        return context.journal.readAll().map(\.dto)
    }

    func getChangeHistory() async throws -> [ChangeRecordDto] {
        engine.changeHistory().map(\.dto)
    }

    func acknowledgeProtectionEvents(eventIds: [String]) async throws {
        guard let context = engine.context, !eventIds.isEmpty else { return }
        let identifiers = Set(eventIds)
        context.lock.withLock {
            context.journal.remove(ids: identifiers)
        }
    }

    // MARK: On-device AI

    func getAIAvailability() async throws -> AIAvailabilityDto {
        engine.ai.availability().dto
    }

    func setAIEnabled(enabled: Bool) async throws {
        engine.updateSettings { $0.aiEnabled = enabled }
    }

    func generateRoutineSuggestion(routineText: String) async throws -> RoutineSuggestionDto {
        do {
            // The result is a proposal for the review screen. Nothing here
            // touches the policy.
            let routine = try await engine.ai.routine(from: routineText)
            return RoutineSuggestionDto(
                success: true,
                schedules: routine.schedules.map(\.dto),
                notes: routine.notes,
                errorCode: nil,
                message: nil
            )
        } catch let failure as AIFailure {
            return RoutineSuggestionDto(success: false, schedules: [], notes: [], errorCode: failure.code, message: failure.message)
        } catch {
            return RoutineSuggestionDto(
                success: false,
                schedules: [],
                notes: [],
                errorCode: AIFailure.generationFailed.code,
                message: AIFailure.generationFailed.message
            )
        }
    }

    func generateLocalInsights(request: InsightRequestDto) async throws -> GeneratedTextDto {
        let facts = request.facts.map { "\($0.label): \($0.value)" }
        return await generatedText {
            try await self.engine.ai.insight(facts: facts, period: request.periodLabel, goal: request.goal)
        }
    }

    func generateEncouragements(goal: String) async throws -> [String] {
        (try? await engine.ai.encouragements(goal: goal)) ?? []
    }

    func askAssistant(question: String, facts: [InsightFactDto]) async throws -> GeneratedTextDto {
        let factLines = facts.map { "\($0.label): \($0.value)" }
        return await generatedText {
            try await self.engine.ai.answer(question: question, facts: factLines)
        }
    }

    func setApprovedShieldMessages(messages: [ShieldMessageDto]) async throws {
        guard let context = engine.context else { return }
        let cleaned = messages
            .map { ShieldMessage(text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines), vowId: $0.vowId) }
            .filter { !$0.text.isEmpty && $0.text.count <= ShieldMessage.maxLength }
        StateFiles.save(Array(cleaned.prefix(ShieldMessage.maxCount)), to: context.directory.shieldMessagesURL)
    }

    private func generatedText(_ operation: () async throws -> String) async -> GeneratedTextDto {
        do {
            let text = try await operation()
            return GeneratedTextDto(success: true, text: text, errorCode: nil, message: nil)
        } catch let failure as AIFailure {
            return GeneratedTextDto(success: false, text: "", errorCode: failure.code, message: failure.message)
        } catch {
            return GeneratedTextDto(
                success: false,
                text: "",
                errorCode: AIFailure.generationFailed.code,
                message: AIFailure.generationFailed.message
            )
        }
    }

    // MARK: LifeSync

    // Read only. What is read goes straight back to Flutter and is not kept,
    // logged or exported here.

    // MARK: VowKey

    private func vowKeyStatus() -> VowKeyStatusDto {
        let service = engine.vowKeys
        service.applyDueReset()
        let ring = service.ring()
        return VowKeyStatusDto(
            keys: ring.keys.map(\.dto),
            nfcAvailable: VowKeyScanner.isNFCAvailable,
            cameraAvailable: VowKeyScanner.isCameraAvailable,
            resetDueAtMs: ring.resetDueAt.map(epochMilliseconds)
        )
    }

    private func vowKeyResult(_ outcome: VowKeyService.Outcome) -> VowKeyResultDto {
        var dto = VowKeyOutcomeDto.done
        var message: String?
        switch outcome {
        case .done:
            dto = .done
        case .cancelled:
            dto = .cancelled
        case .unavailable(let text):
            dto = .unavailable
            message = text
        case .notRecognised:
            dto = .notRecognised
            message = "That is not one of your VowKeys."
        case .rejected(let text):
            dto = .rejected
            message = text
        }
        return VowKeyResultDto(outcome: dto, status: vowKeyStatus(), message: message)
    }

    func getVowKeyStatus() async throws -> VowKeyStatusDto {
        vowKeyStatus()
    }

    func registerVowKey(kind: VowKeyKindDto, name: String) async throws -> VowKeyResultDto {
        let outcome = await engine.vowKeys.register(kind: kind.model, name: name)
        if case .done = outcome { engine.log(.notice, "vowkey", "registered") }
        return vowKeyResult(outcome)
    }

    func presentVowKey(kind: VowKeyKindDto) async throws -> VowKeyResultDto {
        vowKeyResult(await engine.vowKeys.present(kind: kind.model))
    }

    func removeVowKey(id: String) async throws -> VowKeyResultDto {
        let outcome = engine.vowKeys.remove(id: id)
        if case .done = outcome { engine.log(.notice, "vowkey", "removed") }
        return vowKeyResult(outcome)
    }

    func requestVowKeyReset() async throws -> VowKeyResultDto {
        let outcome = engine.vowKeys.requestReset()
        if case .done = outcome { engine.log(.notice, "vowkey", "reset requested") }
        return vowKeyResult(outcome)
    }

    func cancelVowKeyReset() async throws -> VowKeyResultDto {
        vowKeyResult(engine.vowKeys.cancelReset())
    }

    func getCalendarAccess() async throws -> CalendarAccessDto {
        calendars.access().dto
    }

    func requestCalendarAccess() async throws -> CalendarAccessDto {
        await calendars.requestAccess().dto
    }

    func listCalendars() async throws -> [CalendarDto] {
        calendars.calendars().map { CalendarDto(id: $0.id, title: $0.title, source: $0.source) }
    }

    func listCalendarEvents(calendarIds: [String], fromMillis: Int64, days: Int64) async throws -> [CalendarEventDto] {
        let start = Date(timeIntervalSince1970: TimeInterval(fromMillis) / 1000)
        let span = Int(clamping: days)
        return calendars.occurrences(calendarIds: calendarIds, from: start, days: span).map(\.dto)
    }

    // MARK: Environment and diagnostics

    func getEnvironmentInfo() async throws -> EnvironmentInfoDto {
        let info = Bundle.main.infoDictionary ?? [:]
        let settings = engine.settings
        return EnvironmentInfoDto(
            osVersion: UIDevice.current.systemVersion,
            appVersion: info["CFBundleShortVersionString"] as? String ?? "",
            buildNumber: info["CFBundleVersion"] as? String ?? "",
            isSimulator: AuthorizationService.isSimulator,
            appGroupAvailable: engine.context != nil,
            protectedDataDirectory: engine.protectedDataDirectory(),
            diagnosticsEnabled: engine.context?.log.isEnabled ?? false,
            reminderMinutes: Int64(settings.reminderMinutes),
            notificationsAuthorized: await engine.notifications.isAuthorized(),
            aiEnabled: settings.aiEnabled
        )
    }

    func setDiagnosticsEnabled(enabled: Bool) async throws {
        engine.context?.log.setEnabled(enabled)
        if enabled {
            engine.log(.notice, "diagnostics", "diagnostics logging enabled")
        }
    }

    func logDiagnostic(entry: DiagnosticEntryDto) async throws {
        engine.context?.log.log(DiagnosticLevel(dto: entry.level), "flutter." + entry.category, entry.message)
    }

    func exportDiagnostics() async throws -> Bool {
        let status = await engine.refreshAuthorization(userInitiated: false)
        let report = DiagnosticsExporter.report(
            environment: engine.environmentDescription(),
            authorization: status,
            context: engine.context
        )
        return await DiagnosticsExporter.share(report)
    }

    func setReminderMinutes(minutes: Int64) async throws -> Bool {
        let requested = Int(clamping: minutes)
        let clamped = min(max(requested, 0), 120)
        if clamped > 0 {
            var allowed = await engine.notifications.isAuthorized()
            if !allowed {
                allowed = await engine.notifications.requestAuthorization()
            }
            guard allowed else {
                engine.updateSettings { $0.reminderMinutes = 0 }
                return false
            }
        }
        engine.updateSettings { $0.reminderMinutes = clamped }
        await engine.notifications.rescheduleReminders(for: engine.policyView().policy, minutesBefore: clamped)
        return true
    }

    func openSystemSettings() async throws -> Bool {
        await engine.openSystemSettings()
    }
}
