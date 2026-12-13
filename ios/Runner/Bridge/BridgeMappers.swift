import Foundation

// Conversions between the engine's own types and the Pigeon DTOs declared in
// pigeons/protection_api.dart (generated into ProtectionApi.g.swift).
//
// Nothing in this file can carry an application token: the DTOs only have
// fields for counts.

func epochMilliseconds(_ date: Date) -> Int64 {
    Int64((date.timeIntervalSince1970 * 1000).rounded())
}

// MARK: - Schedules

extension ScheduleKind {
    var dto: ScheduleKindDto {
        switch self {
        case .office: return .office
        case .sleep: return .sleep
        case .study: return .study
        case .gym: return .gym
        case .custom: return .custom
        }
    }

    init(dto: ScheduleKindDto) {
        switch dto {
        case .office: self = .office
        case .sleep: self = .sleep
        case .study: self = .study
        case .gym: self = .gym
        case .custom: self = .custom
        }
    }
}

extension FocusSchedule {
    var dto: ScheduleDto {
        ScheduleDto(
            id: id,
            name: name,
            kind: kind.dto,
            isEnabled: isEnabled,
            windows: windows.map { window in
                ScheduleWindowDto(
                    weekdayMask: Int64(window.weekdayMask),
                    startMinute: Int64(window.startMinute),
                    endMinute: Int64(window.endMinute)
                )
            },
            selectionSlot: selectionSlot.map(Int64.init),
            vowId: vowId
        )
    }

    init(dto: ScheduleDto) {
        self.init(
            id: dto.id,
            name: dto.name,
            kind: ScheduleKind(dto: dto.kind),
            isEnabled: dto.isEnabled,
            windows: dto.windows.map { window in
                ScheduleWindow(
                    weekdayMask: Int(clamping: window.weekdayMask),
                    startMinute: Int(clamping: window.startMinute),
                    endMinute: Int(clamping: window.endMinute)
                )
            },
            selectionSlot: dto.selectionSlot.map { Int(clamping: $0) },
            vowId: dto.vowId
        )
    }
}

// MARK: - Budgets

extension UsageBudget {
    var dto: BudgetDto {
        BudgetDto(slot: Int64(slot), minutesPerDay: Int64(minutesPerDay))
    }

    init(dto: BudgetDto) {
        self.init(slot: Int(clamping: dto.slot), minutesPerDay: Int(clamping: dto.minutesPerDay))
    }
}

// MARK: - Vows

extension VowMode {
    var dto: VowModeDto {
        switch self {
        case .mindful: return .mindful
        case .focus: return .focus
        case .vow: return .vow
        }
    }

    init(dto: VowModeDto) {
        switch dto {
        case .mindful: self = .mindful
        case .focus: self = .focus
        case .vow: self = .vow
        }
    }
}

extension VowState {
    var dto: VowStateDto {
        switch self {
        case .draft: return .draft
        case .scheduled: return .scheduled
        case .active: return .active
        case .changePending: return .changePending
        case .completed: return .completed
        case .recoveryPending: return .recoveryPending
        case .interrupted: return .interrupted
        }
    }
}

extension Vow {
    func dto(state: VowState) -> VowDto {
        VowDto(
            id: id,
            name: name,
            motivation: motivation,
            mode: mode.dto,
            startDay: Int64(startDay),
            cooldownMinutes: Int64(cooldownMinutes),
            state: state.dto,
            archivedSchedules: archivedSchedules.map(\.dto),
            lastDay: lastDay.map(Int64.init),
            committedOn: committedOn.map(Int64.init),
            endedEarlyOn: endedEarlyOn.map(Int64.init)
        )
    }

    /// A vow as it was recorded, for restoring a configuration whose policy
    /// file could not be read. Activation only happens while nothing is
    /// enforced, so a restored vow cannot loosen anything that is.
    init(restoring dto: VowDto) {
        self.init(dto: dto)
        committedOn = dto.committedOn.map { Int(clamping: $0) }
        endedEarlyOn = dto.endedEarlyOn.map { Int(clamping: $0) }
        archivedSchedules = dto.archivedSchedules.map(FocusSchedule.init(dto:))
    }

    /// Only what the user chooses is read from the bridge. Being made, ending
    /// early and settling are the engine's to record.
    init(dto: VowDto) {
        self.init(
            id: dto.id,
            name: dto.name,
            motivation: dto.motivation,
            mode: VowMode(dto: dto.mode),
            startDay: Int(clamping: dto.startDay),
            lastDay: dto.lastDay.map { Int(clamping: $0) },
            cooldownMinutes: Int(clamping: dto.cooldownMinutes)
        )
    }
}

extension SelectionList {
    var dto: SelectionListDto {
        SelectionListDto(
            slot: Int64(slot),
            name: name,
            applicationCount: Int64(counts.applications),
            categoryCount: Int64(counts.categories),
            webDomainCount: Int64(counts.webDomains)
        )
    }

    /// Only the slot and the name are taken from the bridge. The counts are
    /// read from the token store by the engine.
    init(dto: SelectionListDto) {
        self.init(slot: Int(clamping: dto.slot), name: dto.name, counts: .empty)
    }
}

// MARK: - Policy

extension ReductionReason {
    var dto: ReductionReasonDto {
        switch self {
        case .coverageReduced: return .coverageReduced
        case .strictModeDisabled: return .strictModeDisabled
        case .cooldownShortened: return .cooldownShortened
        case .removalGuardDisabled: return .removalGuardDisabled
        case .selectionReduced: return .selectionReduced
        case .accountabilityPinRemoved: return .accountabilityPinRemoved
        case .commitmentShortened: return .commitmentShortened
        case .modeWeakened: return .modeWeakened
        case .budgetLoosened: return .budgetLoosened
        }
    }
}

extension PolicyOperation.Kind {
    /// The bridge has two kinds for one: removing the PIN with it, and
    /// forgotten-PIN recovery.
    func dto(pinRecovery: Bool) -> PolicyOperationKindDto {
        switch self {
        case .upsertSchedule: return .upsertSchedule
        case .deleteSchedule: return .deleteSchedule
        case .setStrictMode: return .setStrictMode
        case .setCooldownMinutes: return .setCooldownMinutes
        case .setDenyAppRemoval: return .setDenyAppRemoval
        case .replaceSelection: return .commitSelectionDraft
        case .removeAccountabilityPin: return pinRecovery ? .resetAccountabilityPin : .removeAccountabilityPin
        case .upsertSelectionList: return .upsertSelectionList
        case .deleteSelectionList: return .deleteSelectionList
        case .upsertVow: return .upsertVow
        case .commitVow: return .commitVow
        case .endVow: return .endVow
        case .deleteVow: return .deleteVow
        case .upsertBudget: return .upsertBudget
        case .deleteBudget: return .deleteBudget
        }
    }
}

extension ChangeEvent {
    var dto: ChangeEventDto {
        switch self {
        case .applied: return .applied
        case .scheduled: return .scheduled
        case .cancelled: return .cancelled
        case .appliedAfterWait: return .appliedAfterWait
        case .dropped: return .dropped
        case .activated: return .activated
        }
    }
}

extension ChangeRecord {
    var dto: ChangeRecordDto {
        ChangeRecordDto(
            id: id,
            atMs: epochMilliseconds(at),
            event: event.dto,
            summary: summary,
            reasons: reasons.map(\.dto),
            delaySeconds: Int64(delaySeconds),
            kind: kind?.dto(pinRecovery: isPinRecovery),
            targetKey: targetKey
        )
    }
}

extension PolicyOperation {
    var kindDto: PolicyOperationKindDto {
        kind.dto(pinRecovery: isPinRecovery)
    }

    /// `nil` for `commitSelectionDraft`, which is handled by the selection flow
    /// rather than as a plain operation.
    init?(request: PolicyChangeRequestDto) {
        switch request.kind {
        case .upsertSchedule:
            guard let schedule = request.schedule else { return nil }
            self = .upsertSchedule(FocusSchedule(dto: schedule))
        case .deleteSchedule:
            guard let identifier = request.scheduleId else { return nil }
            self = .deleteSchedule(id: identifier)
        case .setStrictMode:
            guard let enabled = request.boolValue else { return nil }
            self = .setStrictMode(enabled)
        case .setCooldownMinutes:
            guard let minutes = request.intValue else { return nil }
            self = .setCooldownMinutes(Int(clamping: minutes))
        case .setDenyAppRemoval:
            guard let enabled = request.boolValue else { return nil }
            self = .setDenyAppRemoval(enabled)
        case .commitSelectionDraft:
            return nil
        case .removeAccountabilityPin:
            self = .removeAccountabilityPin(recovery: false)
        case .resetAccountabilityPin:
            self = .removeAccountabilityPin(recovery: true)
        case .upsertSelectionList:
            guard let name = request.stringValue else { return nil }
            self = .upsertSelectionList(slot: request.intValue.map { Int(clamping: $0) }, name: name)
        case .deleteSelectionList:
            guard let slot = request.intValue else { return nil }
            self = .deleteSelectionList(slot: Int(clamping: slot))
        case .upsertVow:
            guard let vow = request.vow else { return nil }
            self = .upsertVow(Vow(dto: vow))
        case .commitVow:
            guard let identifier = request.vowId else { return nil }
            self = .commitVow(id: identifier)
        case .endVow:
            guard let identifier = request.vowId else { return nil }
            self = .endVow(id: identifier)
        case .deleteVow:
            guard let identifier = request.vowId else { return nil }
            self = .deleteVow(id: identifier)
        case .upsertBudget:
            guard let budget = request.budget else { return nil }
            self = .upsertBudget(UsageBudget(dto: budget))
        case .deleteBudget:
            guard let slot = request.intValue else { return nil }
            self = .deleteBudget(slot: Int(clamping: slot))
        }
    }
}

extension PolicyView {
    func pendingDto(_ change: PendingChange) -> PendingChangeDto {
        let credited = credits[change.id] ?? 0
        return PendingChangeDto(
            id: change.id,
            kind: change.operation.kindDto,
            targetKey: change.targetKey,
            summary: change.summary,
            createdAtMs: epochMilliseconds(change.createdAt),
            effectiveAtMs: epochMilliseconds(change.effectiveAt),
            requiredSeconds: Int64(change.requiredElapsedSeconds.rounded()),
            creditedSeconds: Int64(credited.rounded()),
            reasons: change.reasons.map(\.dto),
            isReady: StrictModeEngine.isDue(change, now: now, creditedSeconds: credited)
        )
    }

    var pendingDtos: [PendingChangeDto] {
        policy.pendingChanges
            .sorted { $0.effectiveAt < $1.effectiveAt }
            .map(pendingDto)
    }

    var dto: PolicySnapshotDto {
        PolicySnapshotDto(
            version: Int64(policy.version),
            isActivated: policy.isActivated,
            strictMode: policy.strictMode,
            cooldownMinutes: Int64(policy.cooldownMinutes),
            denyAppRemoval: policy.denyAppRemoval,
            schedules: policy.schedules.map(\.dto),
            pendingChanges: pendingDtos,
            selectionLists: policy.selectionLists.sorted { $0.slot < $1.slot }.map(\.dto),
            vows: policy.vows.map { $0.dto(state: VowEngine.state(of: $0, in: policy, today: today)) },
            today: Int64(today),
            budgets: policy.budgets.sorted { $0.slot < $1.slot }.map(\.dto),
            applicationCount: Int64(policy.selectionCounts.applications),
            categoryCount: Int64(policy.selectionCounts.categories),
            webDomainCount: Int64(policy.selectionCounts.webDomains),
            isReadable: isReadable,
            activatedAtMs: policy.activatedAt.map(epochMilliseconds),
            loadIssue: loadIssue
        )
    }
}

extension MonitoringReport {
    var dto: MonitoringReportDto {
        MonitoringReportDto(
            requested: Int64(requested),
            registered: Int64(registered),
            failures: failures.map {
                MonitoringFailureDto(activityName: $0.activityName, code: $0.code, message: $0.message)
            },
            atMs: epochMilliseconds(at)
        )
    }
}

extension ChangeResult {
    var dto: PolicyChangeResultDto {
        var outcomeDto = PolicyChangeOutcomeDto.applied
        var message: String?
        var errorCode: String?
        var effectiveAt: Int64?
        var lockout: Int64?

        switch outcome {
        case .applied:
            outcomeDto = .applied
        case .scheduled(let change):
            outcomeDto = .scheduled
            effectiveAt = epochMilliseconds(change.effectiveAt)
            message = change.summary
        case .rejected(let code, let text):
            outcomeDto = .rejected
            errorCode = code
            message = text
        case .pinRequired:
            outcomeDto = .pinRequired
            message = "The accountability PIN is needed for this change."
        case .pinInvalid(let attemptsBeforeLockout):
            outcomeDto = .pinInvalid
            message = attemptsBeforeLockout > 0
                ? "That PIN is not correct. \(attemptsBeforeLockout) more tries before a lockout."
                : "That PIN is not correct."
        case .pinLockedOut(let seconds):
            outcomeDto = .pinLockedOut
            lockout = Int64(seconds.rounded(.up))
            message = "Too many incorrect attempts. Try again later."
        case .vowKeyRequired:
            outcomeDto = .vowKeyRequired
            message = "Show one of your VowKeys to make this change."
        case .unauthorized(let text):
            outcomeDto = .unauthorized
            message = text
        }

        return PolicyChangeResultDto(
            outcome: outcomeDto,
            reasons: (assessment?.reasons ?? []).map(\.dto),
            removedMinutesPerWeek: Int64(assessment?.removedMinutesPerWeek ?? 0),
            policy: policy.dto,
            message: message,
            errorCode: errorCode,
            effectiveAtMs: effectiveAt,
            lockoutSeconds: lockout,
            monitoring: monitoring?.dto
        )
    }
}

// MARK: - Status

extension AuthorizationService.Status {
    var dto: AuthorizationStatusDto {
        let stateDto: AuthorizationStateDto
        switch state {
        case .notDetermined: stateDto = .notDetermined
        case .approved: stateDto = .approved
        case .denied: stateDto = .denied
        case .revoked: stateDto = .revoked
        case .restricted: stateDto = .restricted
        case .unavailable: stateDto = .unavailable
        case .missingEntitlement: stateDto = .missingEntitlement
        case .unsupportedEnvironment: stateDto = .unsupportedEnvironment
        }
        return AuthorizationStatusDto(state: stateDto, canRequest: canRequest, detail: detail)
    }
}

extension EngineStatus {
    var dto: ProtectionStatusDto {
        let stateDto: ProtectionStateDto
        switch state {
        case .active: stateDto = .active
        case .scheduled: stateDto = .scheduled
        case .inactive: stateDto = .inactive
        case .authorizationRequired: stateDto = .authorizationRequired
        case .degraded: stateDto = .degraded
        case .configurationError: stateDto = .configurationError
        }
        return ProtectionStatusDto(
            state: stateDto,
            integrity: integrityDto,
            activeKinds: activeKinds.map(\.dto),
            activeScheduleNames: activeScheduleNames,
            isContinuous: isContinuous,
            issues: issues,
            conservativeHold: conservativeHold,
            shieldsVerified: shieldsVerified,
            policyVersion: Int64(policyVersion),
            strictMode: strictMode,
            applicationCount: Int64(selection.applications),
            categoryCount: Int64(selection.categories),
            webDomainCount: Int64(selection.webDomains),
            pendingChangeCount: Int64(pendingChangeCount),
            budgetSlots: budgetSlots.map(Int64.init),
            evaluatedAtMs: epochMilliseconds(evaluatedAt),
            releaseAtMs: releaseAt.map(epochMilliseconds),
            nextStartAtMs: nextStartAt.map(epochMilliseconds),
            nextScheduleName: nextScheduleName,
            nextKind: nextKind?.dto
        )
    }
}

extension EngineStatus {
    var integrityDto: IntegrityReportDto {
        let stateDto: IntegrityStateDto
        switch integrity.state {
        case .active: stateDto = .active
        case .scheduled: stateDto = .scheduled
        case .idle: stateDto = .idle
        case .notConfigured: stateDto = .notConfigured
        case .awaitingAuthorization: stateDto = .awaitingAuthorization
        case .degraded: stateDto = .degraded
        case .recoveryRequired: stateDto = .recoveryRequired
        case .unavailable: stateDto = .unavailable
        }
        let observedDto: ObservedStateDto
        switch integrity.observed {
        case .match: observedDto = .match
        case .mismatch: observedDto = .mismatch
        case .unknown: observedDto = .unknown
        }
        let evidenceDto: EvidenceLevelDto
        switch integrity.evidence {
        case .seenThisWindow: evidenceDto = .seenThisWindow
        case .seenEarlier: evidenceDto = .seenEarlier
        case .never: evidenceDto = .never
        case .notApplicable: evidenceDto = .notApplicable
        }
        return IntegrityReportDto(
            state: stateDto,
            intended: integrity.intended,
            observed: observedDto,
            evidence: evidenceDto,
            findings: integrity.findings.map(\.dto),
            shieldsSeenCount: Int64(evidence.shieldsSeenCount),
            missedBoundaries: Int64(evidence.missedBoundaries),
            lastShieldSeenAtMs: evidence.lastShieldSeenAt.map(epochMilliseconds),
            protectedSinceMs: evidence.protectedSince.map(epochMilliseconds),
            lastExtensionRunAtMs: evidence.lastExtensionReconcileAt.map(epochMilliseconds)
        )
    }
}

extension IntegrityFinding {
    var dto: IntegrityFindingDto {
        let severityDto: FindingSeverityDto
        switch severity {
        case .info: severityDto = .info
        case .warning: severityDto = .warning
        case .critical: severityDto = .critical
        }
        let actionDto: FindingActionDto
        switch action {
        case .noAction: actionDto = .noAction
        case .authorize: actionDto = .authorize
        case .chooseApps: actionDto = .chooseApps
        case .reregister: actionDto = .reregister
        case .restore: actionDto = .restore
        case .reconcile: actionDto = .reconcile
        case .openSettings: actionDto = .openSettings
        case .exportDiagnostics: actionDto = .exportDiagnostics
        }
        return IntegrityFindingDto(code: code.rawValue, severity: severityDto, action: actionDto, slot: slot.map(Int64.init))
    }
}

// MARK: - Simulation

extension Simulation {
    /// - Parameters:
    ///   - start: local midnight of the first simulated day.
    ///   - summaries: what each pending change does, by change identifier.
    func dto(start: Date, days input: [SimulationDay], summaries: [String: String]) -> SimulationDto {
        SimulationDto(
            startOfFirstDayMs: epochMilliseconds(start),
            days: days.enumerated().map { index, day in
                let facts = index < input.count ? input[index] : nil
                return SimulatedDayDto(
                    weekday: Int64(day.weekday),
                    lengthMinutes: Int64(day.lengthMinutes),
                    protectedMinutes: Int64(day.protectedMinutes),
                    segments: day.segments.map { segment in
                        SimulationSegmentDto(
                            startMinute: Int64(segment.startMinute),
                            endMinute: Int64(segment.endMinute),
                            scheduleIds: segment.scheduleIds,
                            kinds: segment.kinds.map(\.dto),
                            slots: segment.slots.map(Int64.init)
                        )
                    },
                    skippedFrom: facts?.skipped?.first.map(Int64.init),
                    skippedTo: facts?.skipped?.last.map(Int64.init),
                    repeatedFrom: facts?.repeated?.first.map(Int64.init),
                    repeatedTo: facts?.repeated?.last.map(Int64.init)
                )
            },
            totalProtectedMinutes: Int64(totalProtectedMinutes),
            totalMinutes: Int64(totalMinutes),
            changes: changes.map { marker in
                SimulationMarkerDto(
                    changeId: marker.changeId,
                    dayIndex: Int64(marker.dayIndex),
                    minuteOfDay: Int64(marker.minuteOfDay),
                    altersTimeline: marker.altersTimeline,
                    summary: summaries[marker.changeId] ?? ""
                )
            },
            notes: notes.map { note in
                SimulationNoteDto(
                    code: note.code.rawValue,
                    dayIndex: note.dayIndex.map(Int64.init),
                    minuteOfDay: note.minuteOfDay.map(Int64.init),
                    endMinute: note.endMinute.map(Int64.init),
                    untilDayIndex: note.untilDayIndex.map(Int64.init),
                    untilMinute: note.untilMinute.map(Int64.init),
                    minutes: note.minutes.map(Int64.init),
                    count: note.count.map(Int64.init),
                    scheduleId: note.scheduleId,
                    continuing: note.continuing,
                    sameList: note.sameList,
                    slot: note.slot.map(Int64.init),
                    changeId: note.changeId,
                    vowId: note.vowId
                )
            },
            activitiesRequired: Int64(activitiesRequired),
            activityLimit: Int64(activityLimit)
        )
    }
}

extension SelectionSummary {
    var dto: SelectionSummaryDto {
        let outcomeDto: SelectionOutcomeDto
        switch outcome {
        case .unchanged: outcomeDto = .unchanged
        case .applied: outcomeDto = .applied
        case .reductionScheduled: outcomeDto = .reductionScheduled
        case .pinRequired: outcomeDto = .pinRequired
        case .cancelled: outcomeDto = .cancelled
        case .limitExceeded: outcomeDto = .limitExceeded
        case .vowKeyRequired: outcomeDto = .vowKeyRequired
        case .unauthorized: outcomeDto = .unauthorized
        case .failed: outcomeDto = .failed
        }
        return SelectionSummaryDto(
            slot: Int64(slot),
            applicationCount: Int64(counts.applications),
            categoryCount: Int64(counts.categories),
            webDomainCount: Int64(counts.webDomains),
            hasPendingReduction: hasPendingReduction,
            hasDraft: hasDraft,
            voidedByRevocation: voidedByRevocation,
            outcome: outcomeDto,
            pendingEffectiveAtMs: pendingEffectiveAt.map(epochMilliseconds),
            message: message
        )
    }
}

// MARK: - LifeSync

extension CalendarReader.Access {
    var dto: CalendarAccessDto {
        switch self {
        case .notDetermined: return .notDetermined
        case .restricted: return .restricted
        case .denied: return .denied
        case .fullAccess: return .fullAccess
        case .writeOnly: return .writeOnly
        }
    }
}

extension CalendarReader.Occurrence {
    var dto: CalendarEventDto {
        CalendarEventDto(
            key: key,
            calendarId: calendarId,
            title: title,
            startMillis: Int64(start.timeIntervalSince1970 * 1000),
            endMillis: Int64(end.timeIntervalSince1970 * 1000),
            isAllDay: isAllDay,
            isRecurring: isRecurring
        )
    }
}

// MARK: - History, AI, diagnostics

extension ProtectionEvent {
    var dto: ProtectionEventDto {
        let typeDto: ProtectionEventTypeDto
        switch type {
        case .sessionStarted: typeDto = .sessionStarted
        case .sessionEnded: typeDto = .sessionEnded
        case .shieldDismissed: typeDto = .shieldDismissed
        case .authorizationLost: typeDto = .authorizationLost
        case .authorizationRestored: typeDto = .authorizationRestored
        case .policyChanged: typeDto = .policyChanged
        case .pendingApplied: typeDto = .pendingApplied
        case .clockSuspicious: typeDto = .clockSuspicious
        case .configurationError: typeDto = .configurationError
        case .monitoringFailed: typeDto = .monitoringFailed
        }
        return ProtectionEventDto(id: id, atMs: epochMilliseconds(at), eventType: typeDto, kind: kind?.dto, detail: detail)
    }
}

extension AIAvailability {
    var dto: AIAvailabilityDto {
        let stateDto: AIAvailabilityStateDto
        switch self {
        case .available: stateDto = .available
        case .disabledByUser: stateDto = .disabledByUser
        case .unsupportedOS: stateDto = .unsupportedOS
        case .deviceNotEligible: stateDto = .deviceNotEligible
        case .appleIntelligenceNotEnabled: stateDto = .appleIntelligenceNotEnabled
        case .modelNotReady: stateDto = .modelNotReady
        case .unsupportedLocale: stateDto = .unsupportedLocale
        case .unavailable: stateDto = .unavailable
        }
        return AIAvailabilityDto(state: stateDto, detail: detail)
    }
}

extension DiagnosticLevel {
    init(dto: DiagnosticLevelDto) {
        switch dto {
        case .debug: self = .debug
        case .info: self = .info
        case .notice: self = .notice
        case .warning: self = .warning
        case .error: self = .error
        }
    }
}

extension PinVerification {
    var dto: PinOperationResultDto {
        switch self {
        case .success:
            return PinOperationResultDto(result: .success, lockoutSeconds: 0, attemptsBeforeLockout: 0, message: nil)
        case .incorrect(let attemptsBeforeLockout):
            return PinOperationResultDto(
                result: .incorrect,
                lockoutSeconds: 0,
                attemptsBeforeLockout: Int64(attemptsBeforeLockout),
                message: "That PIN is not correct."
            )
        case .lockedOut(let seconds):
            return PinOperationResultDto(
                result: .lockedOut,
                lockoutSeconds: Int64(seconds.rounded(.up)),
                attemptsBeforeLockout: 0,
                message: "Too many incorrect attempts. Try again later."
            )
        case .notSet:
            return PinOperationResultDto(result: .notSet, lockoutSeconds: 0, attemptsBeforeLockout: 0, message: "No PIN has been set.")
        case .storageFailure:
            return PinOperationResultDto(result: .failed, lockoutSeconds: 0, attemptsBeforeLockout: 0, message: "The PIN could not be checked.")
        }
    }
}

extension PinSetResult {
    var dto: PinOperationResultDto {
        switch self {
        case .success:
            return PinOperationResultDto(result: .success, lockoutSeconds: 0, attemptsBeforeLockout: 0, message: nil)
        case .invalidFormat(let error):
            return PinOperationResultDto(result: .invalidFormat, lockoutSeconds: 0, attemptsBeforeLockout: 0, message: error.message)
        case .currentPinRequired:
            return PinOperationResultDto(
                result: .currentPinRequired,
                lockoutSeconds: 0,
                attemptsBeforeLockout: 0,
                message: "Enter the current PIN to change it."
            )
        case .currentPinRejected(let verification):
            return verification.dto
        case .storageFailure:
            return PinOperationResultDto(result: .failed, lockoutSeconds: 0, attemptsBeforeLockout: 0, message: "The PIN could not be saved.")
        }
    }
}

// MARK: - VowKey

extension VowKey {
    var dto: VowKeyDto {
        VowKeyDto(id: id, name: name, kind: kind.dto, addedAtMs: epochMilliseconds(addedAt))
    }
}

extension VowKeyKind {
    var dto: VowKeyKindDto {
        switch self {
        case .nfc: return .nfc
        case .qr: return .qr
        }
    }
}

extension VowKeyKindDto {
    var model: VowKeyKind {
        switch self {
        case .nfc: return .nfc
        case .qr: return .qr
        }
    }
}

// MARK: - VowPartner

extension PartnerApproval {
    var dto: PartnerApprovalDto {
        let result: PartnerApprovalResultDto
        switch self.result {
        case .approved: result = .approved
        case .refused: result = .refused
        case .lockedOut: result = .lockedOut
        }
        return PartnerApprovalDto(
            atMs: epochMilliseconds(at),
            result: result,
            byCode: method == .code,
            kind: kind?.dto(pinRecovery: false)
        )
    }
}
