import '../../features/protection/domain/strict_policy.dart';
import '../../features/schedules/domain/schedule_evaluator.dart';
import '../../features/schedules/domain/schedule_models.dart';
import '../../features/schedules/domain/schedule_validator.dart';
import 'protection_gateway.dart';
import 'protection_models.dart';

/// An in-memory stand-in for the native engine.
///
/// It exists for widget tests and for previewing the UI on a development
/// machine that has no iPhone attached. It blocks nothing, and it says so:
/// [enforcesProtection] is false, which makes the app show a permanent
/// "nothing is being blocked" banner. `gateway_selector.dart` refuses to hand
/// it out in a release build.
///
/// It follows the same strict-mode rules as the native engine by using
/// [StrictPolicy], so flows such as "this change will wait 24 hours" behave
/// the same way in tests as on a device.
class FakeProtectionGateway implements ProtectionGateway {
  FakeProtectionGateway({
    DateTime Function()? now,
    AuthorizationStatus? authorization,
    this._selection = SelectionSummary.empty,
    this.aiAvailability = const AIAvailability(
      state: AIAvailabilityState.unsupportedOS,
      detail:
          'Apple Intelligence features need iOS 26 or later. Everything else works without them.',
    ),
  }) : _now = now ?? DateTime.now,
       authorization =
           authorization ??
           const AuthorizationStatus(state: AuthorizationState.notDetermined, canRequest: true);

  final DateTime Function() _now;

  // --- Knobs for tests ------------------------------------------------------
  AuthorizationStatus authorization;

  /// What [requestAuthorization] changes the status to.
  AuthorizationStatus authorizationAfterRequest = AuthorizationStatus.approved;

  /// What the simulated picker returns next. `null` means the user cancelled.
  SelectionSummary? nextPickerSelection = const SelectionSummary(
    applicationCount: 3,
    categoryCount: 1,
    webDomainCount: 0,
  );

  /// When set, the next call throws it and the field is cleared.
  BridgeFailure? failNextCallWith;

  AIAvailability aiAvailability;
  RoutineSuggestion nextRoutineSuggestion = const RoutineSuggestion(
    success: false,
    errorCode: 'ai_unavailable',
    message: 'On-device AI is not available right now.',
  );
  GeneratedText nextGeneratedText = const GeneratedText(
    success: false,
    errorCode: 'ai_unavailable',
    message: 'On-device AI is not available right now.',
  );
  List<String> nextEncouragements = const [];
  bool policyReadable = true;
  bool notificationsAllowed = true;

  // --- State ----------------------------------------------------------------
  PolicyRules _rules = const PolicyRules(
    activated: false,
    strictMode: true,
    cooldownMinutes: PolicyLimits.defaultCooldownMinutes,
    denyAppRemoval: false,
    schedules: [],
  );
  int _version = 0;
  DateTime? _activatedAt;
  SelectionSummary _selection;
  SelectionSummary? _selectionDraft;
  final List<_Pending> _pending = [];
  final List<ProtectionEvent> _events = [];
  Set<ScheduleKind> _activeKinds = {};
  String? _pin;
  int _failedAttempts = 0;
  DateTime? _lockedUntil;
  int _sequence = 0;
  bool _diagnosticsEnabled = false;
  bool _aiEnabled = false;
  int _reminderMinutes = 0;
  List<String> approvedShieldMessages = const [];
  final List<String> diagnosticMessages = [];
  int exportCount = 0;

  @override
  bool get enforcesProtection => false;

  /// Seeds an already-activated policy, skipping onboarding in tests.
  void seedActivePolicy({
    required List<FocusSchedule> schedules,
    bool strictMode = true,
    int cooldownMinutes = PolicyLimits.defaultCooldownMinutes,
    bool denyAppRemoval = false,
    SelectionSummary selection = const SelectionSummary(
      applicationCount: 3,
      categoryCount: 1,
      webDomainCount: 0,
    ),
  }) {
    authorization = AuthorizationStatus.approved;
    _selection = selection;
    _rules = PolicyRules(
      activated: true,
      strictMode: strictMode,
      cooldownMinutes: cooldownMinutes,
      denyAppRemoval: denyAppRemoval,
      schedules: schedules,
    );
    _activatedAt = _now();
    _version++;
  }

  void seedPin(String pin) => _pin = pin;

  void _maybeFail() {
    final failure = failNextCallWith;
    if (failure != null) {
      failNextCallWith = null;
      throw failure;
    }
  }

  String _nextId(String prefix) => '$prefix-${++_sequence}';

  // --- Authorization --------------------------------------------------------
  @override
  Future<AuthorizationStatus> requestAuthorization() async {
    _maybeFail();
    final wasApproved = authorization.isApproved;
    authorization = authorizationAfterRequest;
    if (!wasApproved && authorization.isApproved && _rules.activated) {
      _events.add(
        ProtectionEvent(
          id: _nextId('event'),
          at: _now(),
          type: ProtectionEventType.authorizationRestored,
        ),
      );
    }
    return authorization;
  }

  @override
  Future<AuthorizationStatus> getAuthorizationStatus() async {
    _maybeFail();
    return authorization;
  }

  // --- Selection ------------------------------------------------------------
  SelectionSummary _summary({
    SelectionOutcome outcome = SelectionOutcome.unchanged,
    String? message,
  }) {
    final pending = _pending.where(
      (change) => change.operation.kind == StrictOperationKind.replaceSelection,
    );
    return SelectionSummary(
      applicationCount: _selection.applicationCount,
      categoryCount: _selection.categoryCount,
      webDomainCount: _selection.webDomainCount,
      hasPendingReduction: pending.isNotEmpty,
      hasDraft: _selectionDraft != null,
      outcome: outcome,
      pendingEffectiveAt: pending.isEmpty ? null : pending.first.change.effectiveAt,
      message: message,
    );
  }

  @override
  Future<SelectionSummary> getSelectionSummary() async {
    _maybeFail();
    return _summary();
  }

  @override
  Future<SelectionSummary> presentActivityPicker() async {
    _maybeFail();
    if (!authorization.isApproved) {
      return _summary(outcome: SelectionOutcome.unauthorized, message: authorization.detail);
    }
    final proposed = nextPickerSelection;
    if (proposed == null) return _summary(outcome: SelectionOutcome.cancelled);
    if (proposed.applicationCount > 50 ||
        proposed.categoryCount > 50 ||
        proposed.webDomainCount > 50) {
      return _summary(
        outcome: SelectionOutcome.limitExceeded,
        message: 'iOS can shield at most 50 apps, 50 categories and 50 websites at once.',
      );
    }

    // Tokens are opaque, so the fake compares counts.
    final reduces =
        proposed.applicationCount < _selection.applicationCount ||
        proposed.categoryCount < _selection.categoryCount ||
        proposed.webDomainCount < _selection.webDomainCount;
    final unchanged =
        proposed.applicationCount == _selection.applicationCount &&
        proposed.categoryCount == _selection.categoryCount &&
        proposed.webDomainCount == _selection.webDomainCount;

    if (!_rules.activated || !reduces) {
      if (unchanged && _selectionDraft == null) return _summary();
      _selection = proposed;
      _selectionDraft = null;
      _pending.removeWhere(
        (change) => change.operation.kind == StrictOperationKind.replaceSelection,
      );
      _version++;
      return _summary(outcome: SelectionOutcome.applied);
    }

    // Additions apply now; removals follow the strict-mode rules.
    _selection = SelectionSummary(
      applicationCount: _max(_selection.applicationCount, proposed.applicationCount),
      categoryCount: _max(_selection.categoryCount, proposed.categoryCount),
      webDomainCount: _max(_selection.webDomainCount, proposed.webDomainCount),
    );
    if (_pin != null) {
      _selectionDraft = proposed;
      return _summary(outcome: SelectionOutcome.pinRequired);
    }
    return _scheduleSelection(proposed);
  }

  static int _max(int a, int b) => a > b ? a : b;

  SelectionSummary _scheduleSelection(SelectionSummary proposed) {
    const operation = StrictOperation(kind: StrictOperationKind.replaceSelection);
    final assessment = StrictPolicy.assess(operation, _rules, selectionReduces: true);
    _pending.removeWhere((change) => change.operation.kind == StrictOperationKind.replaceSelection);
    if (!assessment.willBeDelayed) {
      _selection = proposed;
      _version++;
      return _summary(outcome: SelectionOutcome.applied);
    }
    _pending.add(
      _makePending(
        operation,
        assessment,
        PolicyOperationKind.commitSelectionDraft,
        selection: proposed,
      ),
    );
    _version++;
    return _summary(outcome: SelectionOutcome.reductionScheduled);
  }

  // --- Policy ---------------------------------------------------------------
  PolicySnapshot _snapshot() => PolicySnapshot(
    version: _version,
    isActivated: _rules.activated,
    strictMode: _rules.strictMode,
    cooldownMinutes: _rules.cooldownMinutes,
    denyAppRemoval: _rules.denyAppRemoval,
    schedules: List.unmodifiable(_rules.schedules),
    pendingChanges: _pendingChanges(),
    applicationCount: _selection.applicationCount,
    categoryCount: _selection.categoryCount,
    webDomainCount: _selection.webDomainCount,
    isReadable: policyReadable,
    activatedAt: _activatedAt,
    loadIssue: policyReadable ? null : 'checksum_mismatch',
  );

  List<PendingChange> _pendingChanges() {
    final now = _now();
    final changes = [
      for (final pending in _pending)
        PendingChange(
          id: pending.change.id,
          kind: pending.change.kind,
          targetKey: pending.change.targetKey,
          summary: pending.change.summary,
          createdAt: pending.change.createdAt,
          effectiveAt: pending.change.effectiveAt,
          requiredSeconds: pending.change.requiredSeconds,
          creditedSeconds: now
              .difference(pending.change.createdAt)
              .inSeconds
              .clamp(0, pending.change.requiredSeconds)
              .toInt(),
          reasons: pending.change.reasons,
          isReady: !now.isBefore(pending.change.effectiveAt),
        ),
    ]..sort((a, b) => a.effectiveAt.compareTo(b.effectiveAt));
    return changes;
  }

  _Pending _makePending(
    StrictOperation operation,
    ChangeAssessment assessment,
    PolicyOperationKind kind, {
    SelectionSummary? selection,
  }) {
    final now = _now();
    return _Pending(
      operation: operation,
      selection: selection,
      change: PendingChange(
        id: _nextId('change'),
        kind: kind,
        targetKey: operation.targetKey,
        summary: _summaryFor(operation),
        createdAt: now,
        effectiveAt: now.add(Duration(seconds: assessment.delaySeconds)),
        requiredSeconds: assessment.delaySeconds,
        creditedSeconds: 0,
        reasons: assessment.reasons,
        isReady: false,
      ),
    );
  }

  String _summaryFor(StrictOperation operation) => switch (operation.kind) {
    StrictOperationKind.upsertSchedule =>
      operation.schedule?.isEnabled == false
          ? 'Pause “${operation.schedule?.name}”'
          : 'Reduce “${operation.schedule?.name}”',
    StrictOperationKind.deleteSchedule => 'Delete a schedule',
    StrictOperationKind.setStrictMode => 'Turn off strict mode',
    StrictOperationKind.setCooldownMinutes => 'Shorten the change delay',
    StrictOperationKind.setDenyAppRemoval => 'Allow app removal during protected hours',
    StrictOperationKind.replaceSelection => 'Remove items from the blocked list',
    StrictOperationKind.removeAccountabilityPin =>
      operation.isPinRecovery
          ? 'Reset the forgotten accountability PIN'
          : 'Remove the accountability PIN',
  };

  void _applyDueChanges() {
    final now = _now();
    final due = _pending.where((pending) => !now.isBefore(pending.change.effectiveAt)).toList();
    for (final pending in due) {
      _pending.remove(pending);
      try {
        _rules = StrictPolicy.applying(pending.operation, _rules);
        _applySideEffects(pending.operation, selection: pending.selection);
        _version++;
        _events.add(
          ProtectionEvent(
            id: _nextId('event'),
            at: now,
            type: ProtectionEventType.pendingApplied,
            detail: pending.change.targetKey.split(':').first,
          ),
        );
      } on ScheduleValidationException {
        // The change no longer applies (for example its schedule is gone).
      }
    }
  }

  void _applySideEffects(StrictOperation operation, {SelectionSummary? selection}) {
    switch (operation.kind) {
      case StrictOperationKind.replaceSelection:
        if (selection != null) _selection = selection;
      case StrictOperationKind.removeAccountabilityPin:
        _pin = null;
        _failedAttempts = 0;
        _lockedUntil = null;
      case StrictOperationKind.upsertSchedule:
      case StrictOperationKind.deleteSchedule:
      case StrictOperationKind.setStrictMode:
      case StrictOperationKind.setCooldownMinutes:
      case StrictOperationKind.setDenyAppRemoval:
        break;
    }
  }

  @override
  Future<PolicySnapshot> getPolicy() async {
    _maybeFail();
    return _snapshot();
  }

  @override
  Future<PolicyChangeResult> activateProtection(ActivationRequest request) async {
    _maybeFail();
    if (!authorization.isApproved) {
      return PolicyChangeResult(
        outcome: PolicyChangeOutcome.unauthorized,
        policy: _snapshot(),
        message: 'Allow Screen Time access before activating protection.',
      );
    }
    if (_selection.isEmpty) {
      return _rejected('selection_empty', 'Choose at least one app, category or website to block.');
    }
    if (_rules.activated && policyReadable) {
      return _rejected('already_activated', 'Protection is already active.');
    }
    if (request.schedules.isEmpty) {
      return _rejected('no_schedules', 'Add at least one schedule before activating protection.');
    }
    try {
      ScheduleValidator.validatePolicy(request.schedules, cooldownMinutes: request.cooldownMinutes);
    } on ScheduleValidationException catch (error) {
      return _rejected(error.code, error.message);
    }
    _rules = PolicyRules(
      activated: true,
      strictMode: request.strictMode,
      cooldownMinutes: request.cooldownMinutes,
      denyAppRemoval: request.denyAppRemoval,
      schedules: [
        for (final schedule in request.schedules) schedule.copyWith(name: schedule.name.trim()),
      ],
    );
    _pending.clear();
    _activatedAt = _now();
    policyReadable = true;
    _version++;
    return PolicyChangeResult(
      outcome: PolicyChangeOutcome.applied,
      policy: _snapshot(),
      monitoring: await registerSchedules(),
    );
  }

  PolicyChangeResult _rejected(String code, String message) => PolicyChangeResult(
    outcome: PolicyChangeOutcome.rejected,
    policy: _snapshot(),
    errorCode: code,
    message: message,
  );

  @override
  Future<MonitoringReport> registerSchedules() async {
    _maybeFail();
    final count = ActivityPlanner.plan(_rules.schedules).length;
    return MonitoringReport(
      requested: count,
      registered: authorization.isApproved ? count : 0,
      failures: authorization.isApproved
          ? const []
          : const [
              MonitoringFailure(
                activityName: '',
                code: 'unauthorized',
                message: 'Screen Time access is required before schedules can be monitored.',
              ),
            ],
      at: _now(),
    );
  }

  @override
  Future<ProtectionStatus> reconcileProtection() => getProtectionStatus();

  @override
  Future<ProtectionStatus> getProtectionStatus() async {
    _maybeFail();
    _applyDueChanges();
    final now = _now();
    final issues = <String>[];
    ProtectionState state;
    var evaluation = WeekEvaluation.inactive;

    if (!policyReadable) {
      state = ProtectionState.configurationError;
      issues.add('policy_corrupt');
    } else if (!_rules.activated) {
      state = ProtectionState.inactive;
    } else if (!authorization.isApproved) {
      state = ProtectionState.authorizationRequired;
      issues.add('authorization_required');
    } else {
      evaluation = ScheduleEvaluator.evaluate(
        _rules.schedules,
        activated: true,
        minuteOfWeek: ScheduleEvaluator.minuteOfWeek(now),
      );
      if (_selection.isEmpty) {
        state = ProtectionState.degraded;
        issues.add('selection_empty');
      } else if (evaluation.isActive) {
        state = ProtectionState.active;
      } else if (evaluation.minutesUntilNextStart != null) {
        state = ProtectionState.scheduled;
      } else {
        state = ProtectionState.inactive;
      }
    }

    final applied = state == ProtectionState.active ? evaluation.activeKinds : <ScheduleKind>{};
    for (final kind in ScheduleKind.values) {
      if (applied.contains(kind) && !_activeKinds.contains(kind)) {
        _events.add(
          ProtectionEvent(
            id: _nextId('event'),
            at: now,
            type: ProtectionEventType.sessionStarted,
            kind: kind,
          ),
        );
      } else if (!applied.contains(kind) && _activeKinds.contains(kind)) {
        _events.add(
          ProtectionEvent(
            id: _nextId('event'),
            at: now,
            type: ProtectionEventType.sessionEnded,
            kind: kind,
          ),
        );
      }
    }
    _activeKinds = {...applied};

    final release = evaluation.minutesUntilRelease;
    final nextStart = evaluation.minutesUntilNextStart;
    return ProtectionStatus(
      state: state,
      evaluatedAt: now,
      activeKinds: [
        for (final kind in ScheduleKind.values)
          if (applied.contains(kind)) kind,
      ],
      activeScheduleNames: state == ProtectionState.active
          ? evaluation.activeScheduleNames
          : const [],
      isContinuous: evaluation.isContinuous,
      issues: issues,
      policyVersion: _version,
      strictMode: _rules.strictMode,
      applicationCount: _selection.applicationCount,
      categoryCount: _selection.categoryCount,
      webDomainCount: _selection.webDomainCount,
      pendingChangeCount: _pending.length,
      releaseAt: release == null ? null : ScheduleEvaluator.addWallMinutes(now, release),
      nextStartAt: nextStart == null ? null : ScheduleEvaluator.addWallMinutes(now, nextStart),
      nextScheduleName: evaluation.nextScheduleName,
      nextKind: evaluation.nextKind,
    );
  }

  @override
  Future<List<PendingChange>> getPendingChanges() async {
    _maybeFail();
    return _pendingChanges();
  }

  bool _requiresPin(StrictOperation operation, ChangeAssessment assessment) {
    if (_pin == null) return false;
    if (operation.kind == StrictOperationKind.removeAccountabilityPin) {
      return !operation.isPinRecovery;
    }
    return _rules.activated && assessment.isReduction;
  }

  @override
  Future<PolicyChangePreview> previewPolicyChange(PolicyChangeRequest request) async {
    _maybeFail();
    final operation = request.strictOperation;
    try {
      final assessment = StrictPolicy.assess(
        operation,
        _rules,
        selectionReduces: request.kind == PolicyOperationKind.commitSelectionDraft,
      );
      return PolicyChangePreview(
        isValid: true,
        isReduction: assessment.isReduction,
        willBeDelayed: assessment.willBeDelayed,
        requiresPin: _requiresPin(operation, assessment),
        delaySeconds: assessment.delaySeconds,
        reasons: assessment.reasons,
        removedMinutesPerWeek: assessment.removedMinutesPerWeek,
      );
    } on ScheduleValidationException catch (error) {
      return PolicyChangePreview(
        isValid: false,
        isReduction: false,
        willBeDelayed: false,
        requiresPin: false,
        delaySeconds: 0,
        reasons: const [],
        removedMinutesPerWeek: 0,
        errorCode: error.code,
        message: error.message,
      );
    }
  }

  @override
  Future<PolicyChangeResult> requestPolicyChange(PolicyChangeRequest request) async {
    _maybeFail();
    if (!policyReadable) {
      return _rejected('configuration_error', 'The saved configuration could not be read.');
    }
    final operation = request.strictOperation;
    final isSelection = request.kind == PolicyOperationKind.commitSelectionDraft;
    if (isSelection && _selectionDraft == null) {
      return _rejected('no_draft', 'There is no selection waiting for a PIN.');
    }
    if (operation.kind == StrictOperationKind.removeAccountabilityPin && _pin == null) {
      return _rejected('pin_not_set', 'There is no accountability PIN to remove.');
    }

    final ChangeAssessment assessment;
    try {
      assessment = StrictPolicy.assess(operation, _rules, selectionReduces: isSelection);
    } on ScheduleValidationException catch (error) {
      return _rejected(error.code, error.message);
    }

    if (_requiresPin(operation, assessment) || (isSelection && _pin != null)) {
      final pin = request.accountabilityPin;
      if (pin == null || pin.isEmpty) {
        return PolicyChangeResult(
          outcome: PolicyChangeOutcome.pinRequired,
          policy: _snapshot(),
          reasons: assessment.reasons,
          message: 'The accountability PIN is needed for this change.',
        );
      }
      final verification = _verify(pin);
      if (verification.result == PinResult.lockedOut) {
        return PolicyChangeResult(
          outcome: PolicyChangeOutcome.pinLockedOut,
          policy: _snapshot(),
          lockoutSeconds: verification.lockoutSeconds,
          message: verification.message,
        );
      }
      if (!verification.isSuccess) {
        return PolicyChangeResult(
          outcome: PolicyChangeOutcome.pinInvalid,
          policy: _snapshot(),
          message: verification.message,
        );
      }
    }

    final draft = _selectionDraft;
    _pending.removeWhere((pending) => pending.operation.targetKey == operation.targetKey);
    if (assessment.willBeDelayed) {
      final pending = _makePending(
        operation,
        assessment,
        request.kind,
        selection: isSelection ? draft : null,
      );
      _pending.add(pending);
      if (isSelection) _selectionDraft = null;
      _version++;
      return PolicyChangeResult(
        outcome: PolicyChangeOutcome.scheduled,
        policy: _snapshot(),
        reasons: assessment.reasons,
        removedMinutesPerWeek: assessment.removedMinutesPerWeek,
        effectiveAt: pending.change.effectiveAt,
        message: pending.change.summary,
      );
    }

    _rules = StrictPolicy.applying(operation, _rules);
    _applySideEffects(operation, selection: isSelection ? draft : null);
    if (isSelection) _selectionDraft = null;
    _version++;
    return PolicyChangeResult(
      outcome: PolicyChangeOutcome.applied,
      policy: _snapshot(),
      reasons: assessment.reasons,
      removedMinutesPerWeek: assessment.removedMinutesPerWeek,
    );
  }

  @override
  Future<PolicySnapshot> cancelPendingChange(String changeId) async {
    _maybeFail();
    final before = _pending.length;
    _pending.removeWhere((pending) => pending.change.id == changeId);
    if (_pending.length != before) _version++;
    return _snapshot();
  }

  // --- Accountability -------------------------------------------------------
  @override
  Future<AccountabilityStatus> getAccountabilityStatus() async {
    _maybeFail();
    final reset = _pending.where(
      (pending) => pending.operation.kind == StrictOperationKind.removeAccountabilityPin,
    );
    return AccountabilityStatus(
      isPinSet: _pin != null,
      failedAttempts: _failedAttempts,
      lockoutSeconds: _remainingLockout(),
      resetPending: reset.isNotEmpty,
      resetEffectiveAt: reset.isEmpty ? null : reset.first.change.effectiveAt,
    );
  }

  int _remainingLockout() {
    final until = _lockedUntil;
    if (until == null) return 0;
    final remaining = until.difference(_now()).inSeconds;
    return remaining > 0 ? remaining : 0;
  }

  PinOperationResult _verify(String pin) {
    if (_pin == null) return const PinOperationResult(result: PinResult.notSet);
    final lockout = _remainingLockout();
    if (lockout > 0) {
      return PinOperationResult(
        result: PinResult.lockedOut,
        lockoutSeconds: lockout,
        message: 'Too many incorrect attempts. Try again later.',
      );
    }
    if (pin == _pin) {
      _failedAttempts = 0;
      _lockedUntil = null;
      return const PinOperationResult(result: PinResult.success);
    }
    _failedAttempts++;
    if (_failedAttempts >= 3) {
      _lockedUntil = _now().add(const Duration(seconds: 60));
      return const PinOperationResult(
        result: PinResult.lockedOut,
        lockoutSeconds: 60,
        message: 'Too many incorrect attempts. Try again later.',
      );
    }
    return PinOperationResult(
      result: PinResult.incorrect,
      attemptsBeforeLockout: 3 - _failedAttempts,
      message: 'That PIN is not correct.',
    );
  }

  @override
  Future<PinOperationResult> setAccountabilityPin(String newPin, {String? currentPin}) async {
    _maybeFail();
    if (!RegExp(r'^[0-9]{4,8}$').hasMatch(newPin)) {
      return const PinOperationResult(
        result: PinResult.invalidFormat,
        message: 'Use between 4 and 8 digits.',
      );
    }
    if (_pin != null) {
      if (currentPin == null) {
        return const PinOperationResult(
          result: PinResult.currentPinRequired,
          message: 'Enter the current PIN to change it.',
        );
      }
      final verification = _verify(currentPin);
      if (!verification.isSuccess) return verification;
    }
    _pin = newPin;
    _failedAttempts = 0;
    _lockedUntil = null;
    return const PinOperationResult(result: PinResult.success);
  }

  @override
  Future<PinOperationResult> verifyAccountabilityPin(String pin) async {
    _maybeFail();
    return _verify(pin);
  }

  // --- History --------------------------------------------------------------
  void addEvent(ProtectionEvent event) => _events.add(event);

  @override
  Future<List<ProtectionEvent>> getProtectionEvents() async {
    _maybeFail();
    return List.unmodifiable(_events);
  }

  @override
  Future<void> acknowledgeProtectionEvents(List<String> eventIds) async {
    _maybeFail();
    final acknowledged = eventIds.toSet();
    _events.removeWhere((event) => acknowledged.contains(event.id));
  }

  // --- On-device AI ---------------------------------------------------------
  @override
  Future<AIAvailability> getAIAvailability() async {
    _maybeFail();
    if (!_aiEnabled && aiAvailability.isAvailable) {
      return const AIAvailability(
        state: AIAvailabilityState.disabledByUser,
        detail: 'On-device AI features are turned off in Settings.',
      );
    }
    return aiAvailability;
  }

  @override
  Future<void> setAIEnabled({required bool enabled}) async {
    _maybeFail();
    _aiEnabled = enabled;
  }

  @override
  Future<RoutineSuggestion> generateRoutineSuggestion(String routineText) async {
    _maybeFail();
    return nextRoutineSuggestion;
  }

  @override
  Future<GeneratedText> generateLocalInsights({
    required List<InsightFact> facts,
    required String periodLabel,
    String? goal,
  }) async {
    _maybeFail();
    return nextGeneratedText;
  }

  @override
  Future<List<String>> generateEncouragements(String goal) async {
    _maybeFail();
    return nextEncouragements;
  }

  @override
  Future<GeneratedText> askAssistant(String question, List<InsightFact> facts) async {
    _maybeFail();
    return nextGeneratedText;
  }

  @override
  Future<void> setApprovedShieldMessages(List<String> messages) async {
    _maybeFail();
    approvedShieldMessages = List.unmodifiable(messages);
  }

  // --- Environment and diagnostics ------------------------------------------
  @override
  Future<EnvironmentInfo> getEnvironmentInfo() async {
    _maybeFail();
    return EnvironmentInfo(
      osVersion: 'preview',
      appVersion: '0.1.0',
      buildNumber: '1',
      isSimulator: false,
      appGroupAvailable: true,
      protectedDataDirectory: '',
      diagnosticsEnabled: _diagnosticsEnabled,
      reminderMinutes: _reminderMinutes,
      notificationsAuthorized: notificationsAllowed,
      aiEnabled: _aiEnabled,
    );
  }

  @override
  Future<void> setDiagnosticsEnabled({required bool enabled}) async {
    _maybeFail();
    _diagnosticsEnabled = enabled;
    if (!enabled) diagnosticMessages.clear();
  }

  @override
  Future<void> logDiagnostic(DiagnosticLevel level, String category, String message) async {
    if (_diagnosticsEnabled) diagnosticMessages.add('[${level.name}] $category: $message');
  }

  @override
  Future<bool> exportDiagnostics() async {
    _maybeFail();
    exportCount++;
    return true;
  }

  @override
  Future<bool> setReminderMinutes(int minutes) async {
    _maybeFail();
    if (minutes > 0 && !notificationsAllowed) {
      _reminderMinutes = 0;
      return false;
    }
    _reminderMinutes = minutes;
    return true;
  }
}

class _Pending {
  _Pending({required this.operation, required this.change, this.selection});

  final StrictOperation operation;
  final PendingChange change;
  final SelectionSummary? selection;
}
