import 'package:flutter/services.dart' show MissingPluginException, PlatformException;

import '../../features/schedules/domain/schedule_models.dart';
import 'generated/protection_api.g.dart' as pg;
import 'protection_gateway.dart';
import 'protection_models.dart';

/// The real gateway: Pigeon calls into the Swift `ProtectionBridge`.
///
/// This is the only file that touches the generated DTOs. Platform exceptions
/// are converted to [BridgeFailure] so callers have one error type to handle.
class PigeonProtectionGateway implements ProtectionGateway {
  PigeonProtectionGateway({pg.ProtectionHostApi? api}) : _api = api ?? pg.ProtectionHostApi();

  final pg.ProtectionHostApi _api;

  @override
  bool get enforcesProtection => true;

  Future<T> _call<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on PlatformException catch (error) {
      throw BridgeFailure(error.code, error.message ?? 'The native engine reported an error.');
    } on MissingPluginException {
      throw const BridgeFailure('bridge_unavailable', 'The native engine is not available.');
    }
  }

  // --- Authorization ------------------------------------------------------
  @override
  Future<AuthorizationStatus> requestAuthorization() =>
      _call(() async => _authorization(await _api.requestAuthorization()));

  @override
  Future<AuthorizationStatus> getAuthorizationStatus() =>
      _call(() async => _authorization(await _api.getAuthorizationStatus()));

  // --- Selection ----------------------------------------------------------
  @override
  Future<SelectionSummary> presentActivityPicker({int slot = SelectionList.mainSlot}) =>
      _call(() async => _selection(await _api.presentActivityPicker(slot)));

  @override
  Future<SelectionSummary> getSelectionSummary({int slot = SelectionList.mainSlot}) =>
      _call(() async => _selection(await _api.getSelectionSummary(slot)));

  // --- Policy -------------------------------------------------------------
  @override
  Future<PolicySnapshot> getPolicy() => _call(() async => _policy(await _api.getPolicy()));

  @override
  Future<PolicyChangeResult> activateProtection(ActivationRequest request) => _call(() async {
    final result = await _api.activateProtection(
      pg.ActivationRequestDto(
        schedules: request.schedules.map(_scheduleDto).toList(),
        strictMode: request.strictMode,
        cooldownMinutes: request.cooldownMinutes,
        denyAppRemoval: request.denyAppRemoval,
        selectionLists: request.selectionLists?.map(_listDto).toList(),
        vows: request.vows?.map(_recordedVowDto).toList(),
        budgets: request.budgets?.map(_budgetDto).toList(),
      ),
    );
    return _changeResult(result);
  });

  @override
  Future<MonitoringReport> registerSchedules() =>
      _call(() async => _monitoring(await _api.registerSchedules()));

  @override
  Future<ProtectionStatus> reconcileProtection() =>
      _call(() async => _status(await _api.reconcileProtection()));

  @override
  Future<ProtectionStatus> getProtectionStatus() =>
      _call(() async => _status(await _api.getProtectionStatus()));

  @override
  Future<List<PendingChange>> getPendingChanges() =>
      _call(() async => (await _api.getPendingChanges()).map(_pending).toList());

  @override
  Future<PolicyChangePreview> previewPolicyChange(PolicyChangeRequest request) => _call(() async {
    final preview = await _api.previewPolicyChange(_requestDto(request));
    return PolicyChangePreview(
      isValid: preview.isValid,
      isReduction: preview.isReduction,
      willBeDelayed: preview.willBeDelayed,
      requiresPin: preview.requiresPin,
      requiresVowKey: preview.requiresVowKey,
      delaySeconds: preview.delaySeconds,
      reasons: preview.reasons.map(_reason).toList(),
      removedMinutesPerWeek: preview.removedMinutesPerWeek,
      errorCode: preview.errorCode,
      message: preview.message,
    );
  });

  @override
  Future<PolicyChangeResult> requestPolicyChange(PolicyChangeRequest request) =>
      _call(() async => _changeResult(await _api.requestPolicyChange(_requestDto(request))));

  @override
  Future<PolicySnapshot> cancelPendingChange(String changeId) =>
      _call(() async => _policy(await _api.cancelPendingChange(changeId)));

  @override
  Future<PolicySimulation> simulatePolicy({
    List<FocusSchedule>? draftSchedules,
    int dayCount = 7,
  }) => _call(() async {
    final simulation = await _api.simulatePolicy(
      pg.SimulationRequestDto(
        dayCount: dayCount,
        draftSchedules: draftSchedules?.map(_scheduleDto).toList(),
      ),
    );
    return _simulation(simulation);
  });

  // --- Accountability -----------------------------------------------------
  @override
  Future<AccountabilityStatus> getAccountabilityStatus() => _call(() async {
    final status = await _api.getAccountabilityStatus();
    return AccountabilityStatus(
      isPinSet: status.isPinSet,
      failedAttempts: status.failedAttempts,
      lockoutSeconds: status.lockoutSeconds,
      resetPending: status.resetPending,
      usesPartnerCodes: status.usesPartnerCodes,
      resetEffectiveAt: _date(status.resetEffectiveAtMs),
    );
  });

  @override
  Future<PinOperationResult> setAccountabilityPin(String newPin, {String? currentPin}) =>
      _call(() async => _pinResult(await _api.setAccountabilityPin(newPin, currentPin)));

  @override
  Future<PinOperationResult> verifyAccountabilityPin(String pin) =>
      _call(() async => _pinResult(await _api.verifyAccountabilityPin(pin)));

  @override
  Future<PinOperationResult> setUpPartnerCodes({String? currentPin}) =>
      _call(() async => _pinResult(await _api.setUpPartnerCodes(currentPin)));

  @override
  Future<bool> exportBackup(String contents, String passphrase) =>
      _call(() => _api.exportBackup(contents, passphrase));

  @override
  Future<bool> pickBackup() => _call(_api.pickBackup);

  @override
  Future<BackupOpenResult> openBackup(String passphrase) => _call(() async {
    final result = await _api.openBackup(passphrase);
    return BackupOpenResult(BackupOpenOutcome.values[result.outcome.index], result.contents);
  });

  @override
  Future<List<PartnerApproval>> getPartnerApprovals() => _call(
    () async => [
      for (final approval in await _api.getPartnerApprovals())
        PartnerApproval(
          at: DateTime.fromMillisecondsSinceEpoch(approval.atMs),
          result: PartnerApprovalResult.values[approval.result.index],
          byCode: approval.byCode,
          kind: approval.kind == null ? null : PolicyOperationKind.values[approval.kind!.index],
        ),
    ],
  );

  // --- History ------------------------------------------------------------
  @override
  Future<List<ProtectionEvent>> getProtectionEvents() => _call(() async {
    final events = await _api.getProtectionEvents();
    return [
      for (final event in events)
        ProtectionEvent(
          id: event.id,
          at: DateTime.fromMillisecondsSinceEpoch(event.atMs),
          type: ProtectionEventType.values[event.eventType.index],
          kind: event.kind == null ? null : ScheduleKind.values[event.kind!.index],
          detail: event.detail,
        ),
    ];
  });

  @override
  Future<List<ChangeRecord>> getChangeHistory() => _call(() async {
    final records = await _api.getChangeHistory();
    return [
      for (final record in records)
        ChangeRecord(
          id: record.id,
          at: DateTime.fromMillisecondsSinceEpoch(record.atMs),
          event: ChangeEvent.values[record.event.index],
          summary: record.summary,
          reasons: record.reasons.map(_reason).toList(),
          delaySeconds: record.delaySeconds,
          kind: record.kind == null ? null : PolicyOperationKind.values[record.kind!.index],
          targetKey: record.targetKey,
        ),
    ];
  });

  @override
  Future<void> acknowledgeProtectionEvents(List<String> eventIds) =>
      _call(() => _api.acknowledgeProtectionEvents(eventIds));

  // --- On-device AI -------------------------------------------------------
  @override
  Future<AIAvailability> getAIAvailability() => _call(() async {
    final availability = await _api.getAIAvailability();
    return AIAvailability(
      state: AIAvailabilityState.values[availability.state.index],
      detail: availability.detail,
    );
  });

  @override
  Future<void> setAIEnabled({required bool enabled}) => _call(() => _api.setAIEnabled(enabled));

  @override
  Future<RoutineSuggestion> generateRoutineSuggestion(String routineText) => _call(() async {
    final suggestion = await _api.generateRoutineSuggestion(routineText);
    return RoutineSuggestion(
      success: suggestion.success,
      schedules: suggestion.schedules.map(_schedule).toList(),
      notes: suggestion.notes,
      errorCode: suggestion.errorCode,
      message: suggestion.message,
    );
  });

  @override
  Future<GeneratedText> generateLocalInsights({
    required List<InsightFact> facts,
    required String periodLabel,
    String? goal,
  }) => _call(() async {
    final text = await _api.generateLocalInsights(
      pg.InsightRequestDto(
        facts: facts.map(_factDto).toList(),
        periodLabel: periodLabel,
        goal: goal,
      ),
    );
    return _generated(text);
  });

  @override
  Future<List<String>> generateEncouragements(String goal) =>
      _call(() => _api.generateEncouragements(goal));

  @override
  Future<GeneratedText> askAssistant(String question, List<InsightFact> facts) => _call(
    () async => _generated(await _api.askAssistant(question, facts.map(_factDto).toList())),
  );

  @override
  Future<void> setApprovedShieldMessages(List<ShieldMessage> messages) => _call(
    () => _api.setApprovedShieldMessages([
      for (final message in messages) pg.ShieldMessageDto(text: message.text, vowId: message.vowId),
    ]),
  );

  // --- VowKey ---------------------------------------------------------------
  @override
  Future<VowKeyStatus> getVowKeyStatus() =>
      _call(() async => _vowKeyStatus(await _api.getVowKeyStatus()));

  @override
  Future<VowKeyResult> registerVowKey(VowKeyKind kind, String name) => _call(
    () async => _vowKeyResult(await _api.registerVowKey(pg.VowKeyKindDto.values[kind.index], name)),
  );

  @override
  Future<VowKeyResult> presentVowKey(VowKeyKind kind) => _call(
    () async => _vowKeyResult(await _api.presentVowKey(pg.VowKeyKindDto.values[kind.index])),
  );

  @override
  Future<VowKeyResult> removeVowKey(String id) =>
      _call(() async => _vowKeyResult(await _api.removeVowKey(id)));

  @override
  Future<VowKeyResult> requestVowKeyReset() =>
      _call(() async => _vowKeyResult(await _api.requestVowKeyReset()));

  @override
  Future<VowKeyResult> cancelVowKeyReset() =>
      _call(() async => _vowKeyResult(await _api.cancelVowKeyReset()));

  static VowKeyStatus _vowKeyStatus(pg.VowKeyStatusDto status) => VowKeyStatus(
    keys: [
      for (final key in status.keys)
        VowKey(
          id: key.id,
          name: key.name,
          kind: VowKeyKind.values[key.kind.index],
          addedAt: DateTime.fromMillisecondsSinceEpoch(key.addedAtMs),
        ),
    ],
    nfcAvailable: status.nfcAvailable,
    cameraAvailable: status.cameraAvailable,
    resetDueAt: status.resetDueAtMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(status.resetDueAtMs!),
  );

  static VowKeyResult _vowKeyResult(pg.VowKeyResultDto result) => VowKeyResult(
    outcome: VowKeyOutcome.values[result.outcome.index],
    status: _vowKeyStatus(result.status),
    message: result.message,
  );

  // --- LifeSync -------------------------------------------------------------
  @override
  Future<CalendarAccess> getCalendarAccess() =>
      _call(() async => _calendarAccess(await _api.getCalendarAccess()));

  @override
  Future<CalendarAccess> requestCalendarAccess() =>
      _call(() async => _calendarAccess(await _api.requestCalendarAccess()));

  @override
  Future<List<DeviceCalendar>> listCalendars() => _call(
    () async => [
      for (final calendar in await _api.listCalendars())
        DeviceCalendar(id: calendar.id, title: calendar.title, source: calendar.source),
    ],
  );

  @override
  Future<List<CalendarOccurrence>> listCalendarEvents({
    required List<String> calendarIds,
    required DateTime from,
    required int days,
  }) => _call(
    () async => [
      for (final event in await _api.listCalendarEvents(
        calendarIds,
        from.millisecondsSinceEpoch,
        days,
      ))
        CalendarOccurrence(
          key: event.key,
          calendarId: event.calendarId,
          title: event.title,
          start: DateTime.fromMillisecondsSinceEpoch(event.startMillis),
          end: DateTime.fromMillisecondsSinceEpoch(event.endMillis),
          isAllDay: event.isAllDay,
          isRecurring: event.isRecurring,
        ),
    ],
  );

  static CalendarAccess _calendarAccess(pg.CalendarAccessDto access) => switch (access) {
    pg.CalendarAccessDto.notDetermined => CalendarAccess.notDetermined,
    pg.CalendarAccessDto.restricted => CalendarAccess.restricted,
    pg.CalendarAccessDto.denied => CalendarAccess.denied,
    pg.CalendarAccessDto.fullAccess => CalendarAccess.fullAccess,
    pg.CalendarAccessDto.writeOnly => CalendarAccess.writeOnly,
  };

  // --- Environment and diagnostics ----------------------------------------
  @override
  Future<EnvironmentInfo> getEnvironmentInfo() => _call(() async {
    final info = await _api.getEnvironmentInfo();
    return EnvironmentInfo(
      osVersion: info.osVersion,
      appVersion: info.appVersion,
      buildNumber: info.buildNumber,
      isSimulator: info.isSimulator,
      appGroupAvailable: info.appGroupAvailable,
      protectedDataDirectory: info.protectedDataDirectory,
      diagnosticsEnabled: info.diagnosticsEnabled,
      reminderMinutes: info.reminderMinutes,
      notificationsAuthorized: info.notificationsAuthorized,
      aiEnabled: info.aiEnabled,
    );
  });

  @override
  Future<void> setDiagnosticsEnabled({required bool enabled}) =>
      _call(() => _api.setDiagnosticsEnabled(enabled));

  @override
  Future<void> logDiagnostic(DiagnosticLevel level, String category, String message) => _call(
    () => _api.logDiagnostic(
      pg.DiagnosticEntryDto(
        level: pg.DiagnosticLevelDto.values[level.index],
        category: category,
        message: message,
      ),
    ),
  );

  @override
  Future<bool> exportDiagnostics() => _call(_api.exportDiagnostics);

  @override
  Future<bool> setReminderMinutes(int minutes) => _call(() => _api.setReminderMinutes(minutes));

  @override
  Future<bool> openSystemSettings() => _call(_api.openSystemSettings);

  // --- Mapping ------------------------------------------------------------
  // Enums are mapped by index. The declaration order of every domain enum in
  // protection_models.dart matches its DTO in pigeons/protection_api.dart, and
  // test/core/platform/enum_parity_test.dart fails if they drift apart.

  static DateTime? _date(int? milliseconds) =>
      milliseconds == null ? null : DateTime.fromMillisecondsSinceEpoch(milliseconds);

  static ReductionReason _reason(pg.ReductionReasonDto reason) =>
      ReductionReason.values[reason.index];

  static AuthorizationStatus _authorization(pg.AuthorizationStatusDto status) =>
      AuthorizationStatus(
        state: AuthorizationState.values[status.state.index],
        canRequest: status.canRequest,
        detail: status.detail,
      );

  static SelectionSummary _selection(pg.SelectionSummaryDto summary) => SelectionSummary(
    applicationCount: summary.applicationCount,
    categoryCount: summary.categoryCount,
    webDomainCount: summary.webDomainCount,
    hasPendingReduction: summary.hasPendingReduction,
    hasDraft: summary.hasDraft,
    voidedByRevocation: summary.voidedByRevocation,
    outcome: SelectionOutcome.values[summary.outcome.index],
    pendingEffectiveAt: _date(summary.pendingEffectiveAtMs),
    message: summary.message,
    slot: summary.slot,
  );

  static SelectionList _list(pg.SelectionListDto list) => SelectionList(
    slot: list.slot,
    name: list.name,
    applicationCount: list.applicationCount,
    categoryCount: list.categoryCount,
    webDomainCount: list.webDomainCount,
  );

  static pg.SelectionListDto _listDto(SelectionList list) => pg.SelectionListDto(
    slot: list.slot,
    name: list.name,
    applicationCount: list.applicationCount,
    categoryCount: list.categoryCount,
    webDomainCount: list.webDomainCount,
  );

  static FocusSchedule _schedule(pg.ScheduleDto schedule) => FocusSchedule(
    id: schedule.id,
    name: schedule.name,
    kind: ScheduleKind.values[schedule.kind.index],
    isEnabled: schedule.isEnabled,
    windows: [
      for (final window in schedule.windows)
        ScheduleWindow(
          weekdayMask: window.weekdayMask,
          startMinute: window.startMinute,
          endMinute: window.endMinute,
        ),
    ],
    selectionSlot: schedule.selectionSlot,
    vowId: schedule.vowId,
  );

  static pg.ScheduleDto _scheduleDto(FocusSchedule schedule) => pg.ScheduleDto(
    id: schedule.id,
    name: schedule.name,
    kind: pg.ScheduleKindDto.values[schedule.kind.index],
    isEnabled: schedule.isEnabled,
    windows: [
      for (final window in schedule.windows)
        pg.ScheduleWindowDto(
          weekdayMask: window.weekdayMask,
          startMinute: window.startMinute,
          endMinute: window.endMinute,
        ),
    ],
    selectionSlot: schedule.selectionSlot,
    vowId: schedule.vowId,
  );

  static Vow _vow(pg.VowDto vow) => Vow(
    id: vow.id,
    name: vow.name,
    motivation: vow.motivation,
    mode: VowMode.values[vow.mode.index],
    startDay: vow.startDay,
    lastDay: vow.lastDay,
    cooldownMinutes: vow.cooldownMinutes,
    committedOn: vow.committedOn,
    endedEarlyOn: vow.endedEarlyOn,
    archivedSchedules: vow.archivedSchedules.map(_schedule).toList(),
  );

  /// Only what the user chooses is read natively. The state, the days the
  /// vow was made and ended, and its archive are the engine's to record.
  static pg.VowDto _vowDto(Vow vow) => pg.VowDto(
    id: vow.id,
    name: vow.name,
    motivation: vow.motivation,
    mode: pg.VowModeDto.values[vow.mode.index],
    startDay: vow.startDay,
    cooldownMinutes: vow.cooldownMinutes,
    state: pg.VowStateDto.draft,
    archivedSchedules: const [],
    lastDay: vow.lastDay,
  );

  /// A vow as it was recorded, for restoring a configuration. Natively only
  /// activation reads the days it was made and ended.
  static pg.VowDto _recordedVowDto(Vow vow) => pg.VowDto(
    id: vow.id,
    name: vow.name,
    motivation: vow.motivation,
    mode: pg.VowModeDto.values[vow.mode.index],
    startDay: vow.startDay,
    cooldownMinutes: vow.cooldownMinutes,
    state: pg.VowStateDto.draft,
    archivedSchedules: vow.archivedSchedules.map(_scheduleDto).toList(),
    lastDay: vow.lastDay,
    committedOn: vow.committedOn,
    endedEarlyOn: vow.endedEarlyOn,
  );

  static UsageBudget _budget(pg.BudgetDto budget) =>
      UsageBudget(slot: budget.slot, minutesPerDay: budget.minutesPerDay);

  static pg.BudgetDto _budgetDto(UsageBudget budget) =>
      pg.BudgetDto(slot: budget.slot, minutesPerDay: budget.minutesPerDay);

  static pg.PolicyChangeRequestDto _requestDto(PolicyChangeRequest request) =>
      pg.PolicyChangeRequestDto(
        kind: pg.PolicyOperationKindDto.values[request.kind.index],
        schedule: request.schedule == null ? null : _scheduleDto(request.schedule!),
        scheduleId: request.scheduleId,
        boolValue: request.boolValue,
        intValue: request.intValue,
        stringValue: request.stringValue,
        vow: request.vow == null ? null : _vowDto(request.vow!),
        vowId: request.vowId,
        budget: request.budget == null ? null : _budgetDto(request.budget!),
        accountabilityPin: request.accountabilityPin,
      );

  static pg.InsightFactDto _factDto(InsightFact fact) =>
      pg.InsightFactDto(label: fact.label, value: fact.value);

  static PendingChange _pending(pg.PendingChangeDto change) => PendingChange(
    id: change.id,
    kind: PolicyOperationKind.values[change.kind.index],
    targetKey: change.targetKey,
    summary: change.summary,
    createdAt: DateTime.fromMillisecondsSinceEpoch(change.createdAtMs),
    effectiveAt: DateTime.fromMillisecondsSinceEpoch(change.effectiveAtMs),
    requiredSeconds: change.requiredSeconds,
    creditedSeconds: change.creditedSeconds,
    reasons: change.reasons.map(_reason).toList(),
    isReady: change.isReady,
  );

  static MonitoringReport _monitoring(pg.MonitoringReportDto report) => MonitoringReport(
    requested: report.requested,
    registered: report.registered,
    failures: [
      for (final failure in report.failures)
        MonitoringFailure(
          activityName: failure.activityName,
          code: failure.code,
          message: failure.message,
        ),
    ],
    at: DateTime.fromMillisecondsSinceEpoch(report.atMs),
  );

  static PolicySnapshot _policy(pg.PolicySnapshotDto policy) => PolicySnapshot(
    version: policy.version,
    isActivated: policy.isActivated,
    strictMode: policy.strictMode,
    cooldownMinutes: policy.cooldownMinutes,
    denyAppRemoval: policy.denyAppRemoval,
    schedules: policy.schedules.map(_schedule).toList(),
    pendingChanges: policy.pendingChanges.map(_pending).toList(),
    selectionLists: policy.selectionLists.map(_list).toList(),
    vows: policy.vows.map(_vow).toList(),
    vowStates: {for (final vow in policy.vows) vow.id: VowState.values[vow.state.index]},
    today: policy.today,
    budgets: policy.budgets.map(_budget).toList(),
    applicationCount: policy.applicationCount,
    categoryCount: policy.categoryCount,
    webDomainCount: policy.webDomainCount,
    isReadable: policy.isReadable,
    activatedAt: _date(policy.activatedAtMs),
    loadIssue: policy.loadIssue,
  );

  static PolicyChangeResult _changeResult(pg.PolicyChangeResultDto result) => PolicyChangeResult(
    outcome: PolicyChangeOutcome.values[result.outcome.index],
    policy: _policy(result.policy),
    reasons: result.reasons.map(_reason).toList(),
    removedMinutesPerWeek: result.removedMinutesPerWeek,
    message: result.message,
    errorCode: result.errorCode,
    effectiveAt: _date(result.effectiveAtMs),
    lockoutSeconds: result.lockoutSeconds,
    monitoring: result.monitoring == null ? null : _monitoring(result.monitoring!),
  );

  static ProtectionStatus _status(pg.ProtectionStatusDto status) => ProtectionStatus(
    state: ProtectionState.values[status.state.index],
    evaluatedAt: DateTime.fromMillisecondsSinceEpoch(status.evaluatedAtMs),
    activeKinds: [for (final kind in status.activeKinds) ScheduleKind.values[kind.index]],
    activeScheduleNames: status.activeScheduleNames,
    isContinuous: status.isContinuous,
    issues: status.issues,
    conservativeHold: status.conservativeHold,
    shieldsVerified: status.shieldsVerified,
    policyVersion: status.policyVersion,
    strictMode: status.strictMode,
    applicationCount: status.applicationCount,
    categoryCount: status.categoryCount,
    webDomainCount: status.webDomainCount,
    pendingChangeCount: status.pendingChangeCount,
    budgetSlots: status.budgetSlots,
    releaseAt: _date(status.releaseAtMs),
    nextStartAt: _date(status.nextStartAtMs),
    nextScheduleName: status.nextScheduleName,
    nextKind: status.nextKind == null ? null : ScheduleKind.values[status.nextKind!.index],
    integrity: _integrity(status.integrity),
  );

  static IntegrityReport _integrity(pg.IntegrityReportDto report) => IntegrityReport(
    state: IntegrityState.values[report.state.index],
    intended: report.intended,
    observed: ObservedState.values[report.observed.index],
    evidence: EvidenceLevel.values[report.evidence.index],
    findings: [
      for (final finding in report.findings)
        IntegrityFinding(
          code: finding.code,
          severity: FindingSeverity.values[finding.severity.index],
          action: FindingAction.values[finding.action.index],
          slot: finding.slot,
        ),
    ],
    shieldsSeenCount: report.shieldsSeenCount,
    missedBoundaries: report.missedBoundaries,
    lastShieldSeenAt: _date(report.lastShieldSeenAtMs),
    protectedSince: _date(report.protectedSinceMs),
    lastExtensionRunAt: _date(report.lastExtensionRunAtMs),
  );

  static (int, int)? _range(int? from, int? to) => from == null || to == null ? null : (from, to);

  static PolicySimulation _simulation(pg.SimulationDto simulation) => PolicySimulation(
    startOfFirstDay: DateTime.fromMillisecondsSinceEpoch(simulation.startOfFirstDayMs),
    days: [
      for (final day in simulation.days)
        SimulatedDay(
          weekday: day.weekday,
          lengthMinutes: day.lengthMinutes,
          protectedMinutes: day.protectedMinutes,
          segments: [
            for (final segment in day.segments)
              SimulationSegment(
                startMinute: segment.startMinute,
                endMinute: segment.endMinute,
                scheduleIds: segment.scheduleIds,
                kinds: [for (final kind in segment.kinds) ScheduleKind.values[kind.index]],
                slots: segment.slots,
              ),
          ],
          skipped: _range(day.skippedFrom, day.skippedTo),
          repeated: _range(day.repeatedFrom, day.repeatedTo),
        ),
    ],
    totalProtectedMinutes: simulation.totalProtectedMinutes,
    totalMinutes: simulation.totalMinutes,
    changes: [
      for (final marker in simulation.changes)
        SimulationMarker(
          changeId: marker.changeId,
          dayIndex: marker.dayIndex,
          minuteOfDay: marker.minuteOfDay,
          altersTimeline: marker.altersTimeline,
          summary: marker.summary,
        ),
    ],
    notes: [
      for (final note in simulation.notes)
        SimulationNote(
          note.code,
          dayIndex: note.dayIndex,
          minuteOfDay: note.minuteOfDay,
          endMinute: note.endMinute,
          untilDayIndex: note.untilDayIndex,
          untilMinute: note.untilMinute,
          minutes: note.minutes,
          count: note.count,
          scheduleId: note.scheduleId,
          continuing: note.continuing,
          sameList: note.sameList,
          slot: note.slot,
          changeId: note.changeId,
          vowId: note.vowId,
        ),
    ],
    activitiesRequired: simulation.activitiesRequired,
    activityLimit: simulation.activityLimit,
  );

  static PinOperationResult _pinResult(pg.PinOperationResultDto result) => PinOperationResult(
    result: PinResult.values[result.result.index],
    lockoutSeconds: result.lockoutSeconds,
    attemptsBeforeLockout: result.attemptsBeforeLockout,
    message: result.message,
  );

  static GeneratedText _generated(pg.GeneratedTextDto text) => GeneratedText(
    success: text.success,
    text: text.text,
    errorCode: text.errorCode,
    message: text.message,
  );
}
