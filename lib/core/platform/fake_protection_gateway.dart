import '../../features/protection/domain/integrity.dart';
import '../../features/protection/domain/policy_simulator.dart';
import '../../features/protection/domain/strict_policy.dart';
import '../../features/schedules/domain/schedule_evaluator.dart';
import '../../features/schedules/domain/schedule_models.dart';
import '../../features/schedules/domain/schedule_validator.dart';
import '../../features/schedules/domain/week_coverage.dart';
import '../../features/vows/domain/vow_engine.dart';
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
/// It follows the same rules as the native engine by using the Dart mirrors
/// of them ([StrictPolicy], [PolicySimulator], [IntegrityMonitor]), so flows
/// such as "this change will wait 24 hours" behave the same way in tests as
/// on a device.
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

  /// What is "known" about which blocked lists contain which, as
  /// `[smaller, larger]` pairs. The real engine compares tokens; the fake has
  /// none, so a test states the relation it wants.
  List<List<int>> listSupersets = const [];

  /// When the simulated shield extension last "drew" a shield, and how often
  /// it has. See [recordShieldSeen].
  DateTime? lastShieldSeenAt;
  int shieldsSeenCount = 0;

  /// Schedule boundaries in a row the simulated monitor extension "missed".
  int missedBoundaries = 0;
  int systemSettingsOpened = 0;

  /// What the shield extension records when iOS asks it to draw a shield.
  void recordShieldSeen() {
    lastShieldSeenAt = _now();
    shieldsSeenCount++;
  }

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

  /// Counts of the custom lists, by slot. The main list is [_selection].
  final Map<int, SelectionSummary> _listCounts = {};

  /// Selections parked until the PIN is supplied, by slot.
  final Map<int, SelectionSummary> _selectionDrafts = {};
  final List<_Pending> _pending = [];

  /// The simulated change history, oldest first, kept to the native limit.
  final List<ChangeRecord> _history = [];
  static const int _historyLimit = 200;
  DateTime? _protectedSince;
  final List<ProtectionEvent> _events = [];
  Set<ScheduleKind> _activeKinds = {};
  String? _pin;
  int _failedAttempts = 0;
  DateTime? _lockedUntil;
  int _sequence = 0;
  bool _diagnosticsEnabled = false;
  bool _aiEnabled = false;
  int _reminderMinutes = 0;
  List<ShieldMessage> approvedShieldMessages = const [];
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
    List<SelectionList> lists = const [],
    List<Vow> vows = const [],
    List<UsageBudget> budgets = const [],
  }) {
    authorization = AuthorizationStatus.approved;
    _selection = selection;
    _listCounts
      ..clear()
      ..addAll({
        for (final list in lists)
          list.slot: SelectionSummary(
            applicationCount: list.applicationCount,
            categoryCount: list.categoryCount,
            webDomainCount: list.webDomainCount,
            slot: list.slot,
          ),
      });
    _rules = PolicyRules(
      activated: true,
      strictMode: strictMode,
      cooldownMinutes: cooldownMinutes,
      denyAppRemoval: denyAppRemoval,
      schedules: schedules,
      selectionLists: lists,
      vows: vows,
      budgets: budgets,
    );
    _activatedAt = _now();
    _version++;
  }

  /// The day each list's budget was last reported as reached, by slot.
  final Map<int, int> _budgetsReached = {};

  /// What the monitor extension records when iOS says a list's daily budget
  /// has been used. A test calls this in place of iOS.
  void reachBudget(int slot) => _budgetsReached[slot] = _today();

  /// Lists whose budget exists and was reached today.
  List<int> _reachedBudgetSlots() => [
    for (final budget in _rules.budgets)
      if (_rules.activated && _budgetsReached[budget.slot] == _today()) budget.slot,
  ]..sort();

  /// The calendar day the simulated engine takes to be today. The fake has
  /// no monotonic clock, so it believes the clock it was given.
  int _today() => LocalDay.of(_now());

  SelectionSummary _counts(int slot) =>
      slot == SelectionList.mainSlot ? _selection : (_listCounts[slot] ?? SelectionSummary.empty);

  void _setCounts(int slot, SelectionSummary counts) {
    if (slot == SelectionList.mainSlot) {
      _selection = counts;
    } else {
      _listCounts[slot] = counts;
    }
  }

  /// The custom lists with their current counts, in slot order.
  List<SelectionList> _lists() => [
    for (final list in _rules.selectionLists)
      list.copyWith(
        applicationCount: _counts(list.slot).applicationCount,
        categoryCount: _counts(list.slot).categoryCount,
        webDomainCount: _counts(list.slot).webDomainCount,
      ),
  ]..sort((a, b) => a.slot.compareTo(b.slot));

  /// The rules together with the counts the simulator reads.
  PolicyRules _rulesWithCounts() => PolicyRules(
    activated: _rules.activated,
    strictMode: _rules.strictMode,
    cooldownMinutes: _rules.cooldownMinutes,
    denyAppRemoval: _rules.denyAppRemoval,
    schedules: _rules.schedules,
    selectionLists: _lists(),
    mainItemCount: _selection.total,
    vows: _rules.vows,
    budgets: _rules.budgets,
  );

  void seedPin(String pin) => _pin = pin;

  void _maybeFail() {
    final failure = failNextCallWith;
    if (failure != null) {
      failNextCallWith = null;
      throw failure;
    }
  }

  String _nextId(String prefix) => '$prefix-${++_sequence}';

  void _recordChange(
    ChangeEvent event,
    String summary, {
    PolicyOperationKind? kind,
    List<ReductionReason> reasons = const [],
    int delaySeconds = 0,
    String? targetKey,
  }) {
    _history.add(
      ChangeRecord(
        id: _nextId('record'),
        at: _now(),
        event: event,
        summary: summary,
        reasons: reasons,
        delaySeconds: delaySeconds,
        kind: kind,
        targetKey: targetKey,
      ),
    );
    if (_history.length > _historyLimit) _history.removeAt(0);
  }

  void _recordResolved(_Pending pending, ChangeEvent event) => _recordChange(
    event,
    pending.change.summary,
    kind: pending.change.kind,
    reasons: pending.change.reasons,
    delaySeconds: pending.change.requiredSeconds,
    targetKey: pending.change.targetKey,
  );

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
  static StrictOperation _selectionOperation(int slot) => StrictOperation(
    kind: StrictOperationKind.replaceSelection,
    intValue: slot == SelectionList.mainSlot ? null : slot,
  );

  bool _isSelectionChangeFor(_Pending change, int slot) =>
      change.operation.kind == StrictOperationKind.replaceSelection &&
      change.operation.listSlot == slot;

  SelectionSummary _summary({
    int slot = SelectionList.mainSlot,
    SelectionOutcome outcome = SelectionOutcome.unchanged,
    String? message,
  }) {
    final pending = _pending.where((change) => _isSelectionChangeFor(change, slot));
    final counts = _counts(slot);
    return SelectionSummary(
      slot: slot,
      applicationCount: counts.applicationCount,
      categoryCount: counts.categoryCount,
      webDomainCount: counts.webDomainCount,
      hasPendingReduction: pending.isNotEmpty,
      hasDraft: _selectionDrafts.containsKey(slot),
      outcome: outcome,
      pendingEffectiveAt: pending.isEmpty ? null : pending.first.change.effectiveAt,
      message: message,
    );
  }

  @override
  Future<SelectionSummary> getSelectionSummary({int slot = SelectionList.mainSlot}) async {
    _maybeFail();
    return _summary(slot: slot);
  }

  @override
  Future<SelectionSummary> presentActivityPicker({int slot = SelectionList.mainSlot}) async {
    _maybeFail();
    if (!_rules.hasList(slot)) {
      return _summary(
        slot: slot,
        outcome: SelectionOutcome.failed,
        message: 'That blocked list no longer exists.',
      );
    }
    if (!authorization.isApproved) {
      return _summary(
        slot: slot,
        outcome: SelectionOutcome.unauthorized,
        message: authorization.detail,
      );
    }
    final proposed = nextPickerSelection;
    if (proposed == null) return _summary(slot: slot, outcome: SelectionOutcome.cancelled);
    if (proposed.applicationCount > 50 ||
        proposed.categoryCount > 50 ||
        proposed.webDomainCount > 50) {
      return _summary(
        slot: slot,
        outcome: SelectionOutcome.limitExceeded,
        message: 'iOS can shield at most 50 apps, 50 categories and 50 websites at once.',
      );
    }

    // Tokens are opaque, so the fake compares counts.
    final current = _counts(slot);
    final removesItems =
        proposed.applicationCount < current.applicationCount ||
        proposed.categoryCount < current.categoryCount ||
        proposed.webDomainCount < current.webDomainCount;
    final unchanged =
        proposed.applicationCount == current.applicationCount &&
        proposed.categoryCount == current.categoryCount &&
        proposed.webDomainCount == current.webDomainCount;
    // Removals only wait when a schedule with days to come shields the list.
    final mustWait =
        removesItems &&
        _rules.activated &&
        StrictPolicy.assess(
          _selectionOperation(slot),
          _rules,
          today: _today(),
          selectionReduces: true,
        ).isReduction;

    if (!mustWait) {
      if (unchanged && !_selectionDrafts.containsKey(slot)) return _summary(slot: slot);
      _setCounts(slot, proposed);
      _selectionDrafts.remove(slot);
      _pending.removeWhere((change) => _isSelectionChangeFor(change, slot));
      _version++;
      return _summary(slot: slot, outcome: SelectionOutcome.applied);
    }

    // Additions apply now; removals follow the strict-mode rules.
    _setCounts(
      slot,
      SelectionSummary(
        applicationCount: _max(current.applicationCount, proposed.applicationCount),
        categoryCount: _max(current.categoryCount, proposed.categoryCount),
        webDomainCount: _max(current.webDomainCount, proposed.webDomainCount),
      ),
    );
    if (_pin != null) {
      _selectionDrafts[slot] = proposed;
      return _summary(slot: slot, outcome: SelectionOutcome.pinRequired);
    }
    return _scheduleSelection(slot, proposed);
  }

  static int _max(int a, int b) => a > b ? a : b;

  SelectionSummary _scheduleSelection(int slot, SelectionSummary proposed) {
    final operation = _selectionOperation(slot);
    final assessment = StrictPolicy.assess(
      operation,
      _rules,
      today: _today(),
      selectionReduces: true,
    );
    if (_requiresVowKey(assessment) && !_consumeVowKey()) {
      return _summary(slot: slot, outcome: SelectionOutcome.vowKeyRequired);
    }
    _pending.removeWhere((change) => _isSelectionChangeFor(change, slot));
    if (!assessment.willBeDelayed) {
      _setCounts(slot, proposed);
      _version++;
      return _summary(slot: slot, outcome: SelectionOutcome.applied);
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
    return _summary(slot: slot, outcome: SelectionOutcome.reductionScheduled);
  }

  // --- Policy ---------------------------------------------------------------
  PolicySnapshot _snapshot() {
    final today = _today();
    final pending = [
      for (final change in _pending) (change.change.targetKey, change.operation.kind),
    ];
    return PolicySnapshot(
      version: _version,
      isActivated: _rules.activated,
      strictMode: _rules.strictMode,
      cooldownMinutes: _rules.cooldownMinutes,
      denyAppRemoval: _rules.denyAppRemoval,
      schedules: List.unmodifiable(_rules.schedules),
      pendingChanges: _pendingChanges(),
      selectionLists: List.unmodifiable(_lists()),
      vows: List.unmodifiable(_rules.vows),
      budgets: List.unmodifiable(_rules.budgets),
      vowStates: {
        for (final vow in _rules.vows)
          vow.id: VowEngine.state(vow, _rules, today: today, pending: pending),
      },
      today: today,
      applicationCount: _selection.applicationCount,
      categoryCount: _selection.categoryCount,
      webDomainCount: _selection.webDomainCount,
      isReadable: policyReadable,
      activatedAt: _activatedAt,
      loadIssue: policyReadable ? null : 'checksum_mismatch',
    );
  }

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
    StrictOperationKind.replaceSelection =>
      operation.listSlot == SelectionList.mainSlot
          ? 'Remove items from the blocked list'
          : 'Remove items from “${_rules.listName(operation.listSlot)}”',
    StrictOperationKind.removeAccountabilityPin =>
      operation.isPinRecovery
          ? 'Reset the forgotten accountability PIN'
          : 'Remove the accountability PIN',
    StrictOperationKind.upsertSelectionList => 'Name a blocked list',
    StrictOperationKind.deleteSelectionList => 'Delete a blocked list',
    StrictOperationKind.upsertVow => 'Change the vow “${operation.vow?.name ?? 'vow'}”',
    StrictOperationKind.commitVow => 'Make the vow “${_vowName(operation)}”',
    StrictOperationKind.endVow => 'End the vow “${_vowName(operation)}” early',
    StrictOperationKind.deleteVow => 'Delete the vow “${_vowName(operation)}”',
    StrictOperationKind.upsertBudget =>
      '${_rules.budgetFor(operation.budgetSlot ?? 0) == null ? 'Limit' : 'Change the daily limit of'} '
          '“${_rules.listName(operation.budgetSlot ?? 0)}” to ${operation.budget?.minutesPerDay} '
          'minutes a day',
    StrictOperationKind.deleteBudget =>
      'Remove the daily limit of “${_rules.listName(operation.budgetSlot ?? 0)}”',
  };

  String _vowName(StrictOperation operation) {
    final identifier = operation.targetVowId;
    return (identifier == null ? null : _rules.vowWithId(identifier)?.name) ?? 'vow';
  }

  void _applyDueChanges() {
    final now = _now();
    final today = _today();
    final due = _pending.where((pending) => !now.isBefore(pending.change.effectiveAt)).toList();
    for (final pending in due) {
      _pending.remove(pending);
      try {
        _rules = StrictPolicy.applying(pending.operation, _rules, today: today);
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
        _recordResolved(pending, ChangeEvent.appliedAfterWait);
      } on ScheduleValidationException {
        // The change no longer applies (for example its schedule is gone),
        // and the history says so.
        _recordResolved(pending, ChangeEvent.dropped);
      }
    }
    // Schedules of vows that can no longer shield anything are filed away.
    final settled = VowEngine.settling(_rules, today: today);
    if (settled != null) {
      _rules = settled;
      _version++;
    }
  }

  void _applySideEffects(StrictOperation operation, {SelectionSummary? selection}) {
    switch (operation.kind) {
      case StrictOperationKind.replaceSelection:
        if (selection != null) _setCounts(operation.listSlot, selection);
      case StrictOperationKind.removeAccountabilityPin:
        _pin = null;
        _usesPartnerCodes = false;
        _failedAttempts = 0;
        _lockedUntil = null;
      case StrictOperationKind.deleteSelectionList:
        // The stored selection goes with the list, and so does anything
        // that was waiting to change it.
        final slot = operation.intValue;
        _listCounts.remove(slot);
        _selectionDrafts.remove(slot);
        _pending.removeWhere((pending) => pending.operation.referencedSlot == slot);
      case StrictOperationKind.upsertSchedule:
      case StrictOperationKind.deleteSchedule:
      case StrictOperationKind.setStrictMode:
      case StrictOperationKind.setCooldownMinutes:
      case StrictOperationKind.setDenyAppRemoval:
      case StrictOperationKind.upsertSelectionList:
      case StrictOperationKind.upsertVow:
      case StrictOperationKind.commitVow:
      case StrictOperationKind.endVow:
      case StrictOperationKind.deleteVow:
      case StrictOperationKind.upsertBudget:
      case StrictOperationKind.deleteBudget:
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
    final usesMainList = request.schedules.any(
      (schedule) => schedule.listSlot == SelectionList.mainSlot,
    );
    if (usesMainList && _selection.isEmpty) {
      return _rejected('selection_empty', 'Choose at least one app, category or website to block.');
    }
    if (_rules.activated && policyReadable) {
      return _rejected('already_activated', 'Protection is already active.');
    }
    if (request.schedules.isEmpty) {
      return _rejected('no_schedules', 'Add at least one schedule before activating protection.');
    }
    // A restored configuration brings its lists; otherwise they stay.
    final lists = [
      for (final list in request.selectionLists ?? _rules.selectionLists)
        list.copyWith(name: list.name.trim()),
    ];
    // A restored configuration brings its vows back as they were.
    final vows = [
      for (final vow in request.vows ?? _rules.vows)
        vow.copyWith(name: vow.name.trim(), motivation: vow.motivation.trim()),
    ];
    final budgets = request.budgets ?? _rules.budgets;
    try {
      ScheduleValidator.validatePolicy(
        request.schedules,
        cooldownMinutes: request.cooldownMinutes,
        lists: lists,
        vows: vows,
        budgets: budgets,
      );
    } on ScheduleValidationException catch (error) {
      return _rejected(error.code, error.message);
    }
    _rules = PolicyRules(
      activated: true,
      strictMode: request.strictMode,
      cooldownMinutes: request.cooldownMinutes,
      denyAppRemoval: request.denyAppRemoval,
      schedules: [
        for (final schedule in request.schedules)
          schedule.copyWith(name: schedule.name.trim()).onList(schedule.selectionSlot),
      ],
      selectionLists: lists,
      vows: vows,
      budgets: budgets,
    );
    final restoring = !policyReadable;
    _pending.clear();
    _activatedAt = _now();
    policyReadable = true;
    _version++;
    _recordChange(
      ChangeEvent.activated,
      restoring ? 'Configuration restored' : 'Protection activated',
    );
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
    final count = ActivityPlanner.activityNames(
      _rules.liveSchedules,
      hasBudgets: _rules.budgets.isNotEmpty,
    ).length;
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

  /// The facts the simulated engine can "observe" about itself. They are
  /// judged by the same [IntegrityMonitor] rules the native engine uses.
  IntegrityFacts _facts(DateTime now) {
    final readable = policyReadable;
    final approved = authorization.isApproved;
    final judged = readable && _rules.activated && approved;
    final (day, minute) = ScheduleEvaluator.calendarPosition(now);
    final intended = readable
        ? ({
            ...ScheduleEvaluator.activeSlotsOn(_rules, day: day, minuteOfDay: minute),
            ..._reachedBudgetSlots(),
          }.toList()..sort())
        : const <int>[];
    final live = _rules.liveSchedules;
    final inUse = {
      ...WeekCoverage.slotsInUse(live),
      for (final budget in _rules.budgets) budget.slot,
    };
    final planned = _rules.activated
        ? ActivityPlanner.activityNames(live, hasBudgets: _rules.budgets.isNotEmpty)
        : const <String>[];
    final evaluation = ScheduleEvaluator.evaluateOn(_rules, day: day, minuteOfDay: minute);
    final shielding = judged && intended.any((slot) => _counts(slot).total > 0);
    if (!shielding) {
      _protectedSince = null;
    } else {
      _protectedSince ??= now;
    }
    final seen = lastShieldSeenAt;
    final since = _protectedSince;
    return IntegrityFacts(
      authorization: authorization.state.name,
      policy: readable ? 'loaded' : 'corrupt',
      activated: readable && _rules.activated,
      intendedSlots: intended,
      // From the calendar evaluation, so that a vow that has finished no
      // longer counts as something coming.
      nextStartKnown: evaluation.isActive || evaluation.minutesUntilNextStart != null,
      slots: [
        for (final slot in [
          SelectionList.mainSlot,
          for (final list in _rules.selectionLists) list.slot,
        ])
          SlotFact(
            slot: slot,
            referenced: inUse.contains(slot),
            items: _counts(slot).total,
            // The fake "applies" a shield whenever one is called for.
            shieldApplied: judged && intended.contains(slot) && _counts(slot).total > 0,
          ),
      ],
      monitoringPlanned: planned,
      monitoringRegistered: approved ? planned : const [],
      missedBoundaries: missedBoundaries,
      secondsSinceShieldSeen: seen == null ? null : now.difference(seen).inSeconds,
      secondsSinceWindowStart: since == null ? null : now.difference(since).inSeconds,
    );
  }

  static ProtectionState _stateFor(IntegrityState state) => switch (state) {
    IntegrityState.active => ProtectionState.active,
    IntegrityState.scheduled => ProtectionState.scheduled,
    IntegrityState.idle || IntegrityState.notConfigured => ProtectionState.inactive,
    IntegrityState.awaitingAuthorization => ProtectionState.authorizationRequired,
    IntegrityState.degraded || IntegrityState.unavailable => ProtectionState.degraded,
    IntegrityState.recoveryRequired => ProtectionState.configurationError,
  };

  @override
  Future<ProtectionStatus> getProtectionStatus() async {
    _maybeFail();
    _applyDueChanges();
    final now = _now();
    final report = IntegrityMonitor.assess(_facts(now)).copyWith(
      shieldsSeenCount: shieldsSeenCount,
      missedBoundaries: missedBoundaries,
      lastShieldSeenAt: lastShieldSeenAt,
      protectedSince: _protectedSince,
    );
    final state = _stateFor(report.state);
    final issues = [for (final finding in report.findings) finding.code];
    final (day, minute) = ScheduleEvaluator.calendarPosition(now);
    final evaluation = policyReadable && _rules.activated && authorization.isApproved
        ? ScheduleEvaluator.evaluateOn(_rules, day: day, minuteOfDay: minute)
        : WeekEvaluation.inactive;

    // The fake "applies" a budget's shield whenever one is called for and
    // the list has something on it, as it does for schedules.
    final budgetSlots = state == ProtectionState.active
        ? [
            for (final slot in _reachedBudgetSlots())
              if (_counts(slot).total > 0) slot,
          ]
        : const <int>[];
    final applied = state == ProtectionState.active
        ? {...evaluation.activeKinds, if (budgetSlots.isNotEmpty) ScheduleKind.custom}
        : <ScheduleKind>{};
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
      shieldsVerified: report.observed == ObservedState.match,
      integrity: report,
      policyVersion: _version,
      strictMode: _rules.strictMode,
      applicationCount: _selection.applicationCount,
      categoryCount: _selection.categoryCount,
      webDomainCount: _selection.webDomainCount,
      pendingChangeCount: _pending.length,
      budgetSlots: budgetSlots,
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

  bool _requiresVowKey(ChangeAssessment assessment) =>
      _vowKeys.isNotEmpty && _rules.activated && assessment.isReduction;

  /// Uses up a presented key; true when one was there and still fresh.
  bool _consumeVowKey() {
    final at = _vowKeyPresentedAt;
    _vowKeyPresentedAt = null;
    if (at == null) return false;
    final elapsed = _now().difference(at);
    return !elapsed.isNegative && elapsed <= vowKeyWindow;
  }

  @override
  Future<PolicyChangePreview> previewPolicyChange(PolicyChangeRequest request) async {
    _maybeFail();
    final operation = request.strictOperation;
    try {
      final assessment = StrictPolicy.assess(
        operation,
        _rules,
        today: _today(),
        selectionReduces: request.kind == PolicyOperationKind.commitSelectionDraft,
        listSupersets: listSupersets,
      );
      return PolicyChangePreview(
        isValid: true,
        isReduction: assessment.isReduction,
        willBeDelayed: assessment.willBeDelayed,
        requiresPin: _requiresPin(operation, assessment),
        requiresVowKey: _requiresVowKey(assessment),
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
    final draft = isSelection ? _selectionDrafts[operation.listSlot] : null;
    if (isSelection && draft == null) {
      return _rejected('no_draft', 'There is no selection waiting for a PIN.');
    }
    if (operation.kind == StrictOperationKind.removeAccountabilityPin && _pin == null) {
      return _rejected('pin_not_set', 'There is no accountability PIN to remove.');
    }

    final today = _today();
    final ChangeAssessment assessment;
    try {
      assessment = StrictPolicy.assess(
        operation,
        _rules,
        today: today,
        selectionReduces: isSelection,
        listSupersets: listSupersets,
      );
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

    if (_requiresVowKey(assessment) && !_consumeVowKey()) {
      return PolicyChangeResult(
        outcome: PolicyChangeOutcome.vowKeyRequired,
        policy: _snapshot(),
        reasons: assessment.reasons,
        message: 'Show one of your VowKeys to make this change.',
      );
    }

    _pending.removeWhere((pending) => pending.operation.targetKey == operation.targetKey);
    if (operation.kind == StrictOperationKind.deleteVow) {
      // Nothing may wait on the schedules that go with the vow.
      final keys = {
        for (final schedule in _rules.schedules)
          if (schedule.vowId == operation.vowId) 'schedule:${schedule.id}',
      };
      _pending.removeWhere((pending) => keys.contains(pending.change.targetKey));
    }
    _recordChange(
      assessment.willBeDelayed ? ChangeEvent.scheduled : ChangeEvent.applied,
      _summaryFor(operation),
      kind: request.kind,
      reasons: assessment.reasons,
      delaySeconds: assessment.delaySeconds,
      targetKey: operation.targetKey,
    );
    if (assessment.willBeDelayed) {
      final pending = _makePending(operation, assessment, request.kind, selection: draft);
      _pending.add(pending);
      if (isSelection) _selectionDrafts.remove(operation.listSlot);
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

    _rules = StrictPolicy.applying(operation, _rules, today: today);
    _applySideEffects(operation, selection: draft);
    if (isSelection) _selectionDrafts.remove(operation.listSlot);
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
    final cancelled = _pending.where((pending) => pending.change.id == changeId).toList();
    for (final pending in cancelled) {
      _pending.remove(pending);
      _recordResolved(pending, ChangeEvent.cancelled);
    }
    if (cancelled.isNotEmpty) _version++;
    return _snapshot();
  }

  @override
  Future<PolicySimulation> simulatePolicy({
    List<FocusSchedule>? draftSchedules,
    int dayCount = 7,
  }) async {
    _maybeFail();
    final now = _now();
    final count = dayCount < 1 ? 1 : (dayCount > 14 ? 14 : dayCount);
    final days = PolicySimulator.ordinaryDays(now, count: count);
    final rules = _rulesWithCounts();
    final PolicySimulation simulation;
    if (draftSchedules != null) {
      simulation = PolicySimulator.simulate(
        rules.copyWith(schedules: draftSchedules),
        days,
        const [],
      );
    } else {
      final changes = <SimulationChange>[];
      for (final pending in _pending) {
        final position = PolicySimulator.position(
          pending.change.effectiveAt,
          now,
          dayCount: days.length,
        );
        if (position == null) continue;
        final touchesPolicy =
            pending.operation.kind != StrictOperationKind.replaceSelection &&
            pending.operation.kind != StrictOperationKind.removeAccountabilityPin;
        changes.add(
          SimulationChange(
            id: pending.change.id,
            dayIndex: position.$1,
            minuteOfDay: position.$2,
            operation: touchesPolicy ? pending.operation : null,
            summary: pending.change.summary,
          ),
        );
      }
      simulation = PolicySimulator.simulate(rules, days, changes);
    }
    return simulation.startingAt(DateTime(now.year, now.month, now.day));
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
      usesPartnerCodes: _usesPartnerCodes,
      resetEffectiveAt: reset.isEmpty ? null : reset.first.change.effectiveAt,
    );
  }

  bool _usesPartnerCodes = false;
  final Set<String> _usedPartnerCodes = {};
  final List<PartnerApproval> _approvals = [];

  /// The code the simulated partner's authenticator app shows during setup,
  /// and afterwards accepts once. `null` makes setup cancel.
  String? partnerAppCode = '135790';

  void _recordApproval(PinOperationResult verification) {
    final result = switch (verification.result) {
      PinResult.success => PartnerApprovalResult.approved,
      PinResult.incorrect => PartnerApprovalResult.refused,
      PinResult.lockedOut => PartnerApprovalResult.lockedOut,
      _ => null,
    };
    if (result == null) return;
    _approvals.add(PartnerApproval(at: _now(), result: result, byCode: _usesPartnerCodes));
  }

  @override
  Future<PinOperationResult> setUpPartnerCodes({String? currentPin}) async {
    _maybeFail();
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
    final code = partnerAppCode;
    if (code == null) return const PinOperationResult(result: PinResult.cancelled);
    _pin = code;
    _usesPartnerCodes = true;
    // The confirmation code cannot be used again.
    _usedPartnerCodes
      ..clear()
      ..add(code);
    _failedAttempts = 0;
    _lockedUntil = null;
    return const PinOperationResult(result: PinResult.success);
  }

  // --- Encrypted backup ----------------------------------------------------
  // Sealing is only imitated: the file keeps its passphrase beside it.

  /// The last file kept through the share sheet, as (contents, passphrase).
  (String, String)? exportedBackup;

  /// What the Files picker returns next: a file as (contents, passphrase),
  /// or `null` for a file that is not a backup. Unset means cancelled.
  (String, String)? nextPickedBackup;
  bool pickReturnsFile = false;
  (String, String)? _picked;
  bool _pickedIsFile = false;

  @override
  Future<bool> exportBackup(String contents, String passphrase) async {
    _maybeFail();
    if (passphrase.length < 8) return false;
    exportedBackup = (contents, passphrase);
    return true;
  }

  @override
  Future<bool> pickBackup() async {
    _maybeFail();
    _picked = nextPickedBackup;
    _pickedIsFile = pickReturnsFile;
    return pickReturnsFile;
  }

  @override
  Future<BackupOpenResult> openBackup(String passphrase) async {
    _maybeFail();
    if (!_pickedIsFile) return const BackupOpenResult(BackupOpenOutcome.noFile);
    final picked = _picked;
    if (picked == null) {
      _pickedIsFile = false;
      return const BackupOpenResult(BackupOpenOutcome.notABackup);
    }
    if (picked.$2 != passphrase) return const BackupOpenResult(BackupOpenOutcome.cannotOpen);
    _pickedIsFile = false;
    return BackupOpenResult(BackupOpenOutcome.opened, picked.$1);
  }

  @override
  Future<List<PartnerApproval>> getPartnerApprovals() async {
    _maybeFail();
    return List.unmodifiable(_approvals.reversed);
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
    final reused = _usesPartnerCodes && _usedPartnerCodes.contains(pin);
    if (pin == _pin && !reused) {
      _failedAttempts = 0;
      _lockedUntil = null;
      if (_usesPartnerCodes) _usedPartnerCodes.add(pin);
      return _approved(const PinOperationResult(result: PinResult.success));
    }
    _failedAttempts++;
    if (_failedAttempts >= 3) {
      _lockedUntil = _now().add(const Duration(seconds: 60));
      return _approved(
        const PinOperationResult(
          result: PinResult.lockedOut,
          lockoutSeconds: 60,
          message: 'Too many incorrect attempts. Try again later.',
        ),
      );
    }
    return _approved(
      PinOperationResult(
        result: PinResult.incorrect,
        attemptsBeforeLockout: 3 - _failedAttempts,
        message: _usesPartnerCodes ? 'That code is not correct.' : 'That PIN is not correct.',
      ),
    );
  }

  PinOperationResult _approved(PinOperationResult verification) {
    _recordApproval(verification);
    return verification;
  }

  /// A new code from the simulated partner's app, as after 30 seconds.
  void nextPartnerCode(String code) {
    _pin = code;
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
    _usesPartnerCodes = false;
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
  Future<List<ChangeRecord>> getChangeHistory() async {
    _maybeFail();
    return List.unmodifiable(_history.reversed);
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
  Future<void> setApprovedShieldMessages(List<ShieldMessage> messages) async {
    _maybeFail();
    approvedShieldMessages = List.unmodifiable(messages);
  }

  // --- LifeSync ---------------------------------------------------------------
  // --- VowKey ---------------------------------------------------------------

  /// How long a presented key counts for, as in the native engine.
  static const Duration vowKeyWindow = Duration(minutes: 2);
  static const Duration vowKeyResetDelay = Duration(hours: 72);

  final List<VowKey> _vowKeys = [];
  DateTime? _vowKeyPresentedAt;
  DateTime? _vowKeyResetDueAt;
  int _nextVowKey = 1;

  /// What the next simulated scan reads: the id of a registered key, or a
  /// new payload. `null` means the user cancels.
  String? nextScan = 'payload-1';

  /// Which payload each key was registered with.
  final Map<String, String> _vowKeyPayloads = {};

  bool nfcAvailable = true;
  bool cameraAvailable = true;

  VowKeyStatus _vowKeyStatus() {
    final due = _vowKeyResetDueAt;
    if (due != null && !_now().isBefore(due)) {
      _vowKeys.clear();
      _vowKeyPayloads.clear();
      _vowKeyResetDueAt = null;
      _vowKeyPresentedAt = null;
    }
    return VowKeyStatus(
      keys: List.unmodifiable(_vowKeys),
      nfcAvailable: nfcAvailable,
      cameraAvailable: cameraAvailable,
      resetDueAt: _vowKeyResetDueAt,
    );
  }

  VowKeyResult _vowKeyResult(VowKeyOutcome outcome, [String? message]) =>
      VowKeyResult(outcome: outcome, status: _vowKeyStatus(), message: message);

  @override
  Future<VowKeyStatus> getVowKeyStatus() async {
    _maybeFail();
    return _vowKeyStatus();
  }

  @override
  Future<VowKeyResult> registerVowKey(VowKeyKind kind, String name) async {
    _maybeFail();
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed.length > 40) {
      return _vowKeyResult(VowKeyOutcome.rejected, 'Give the key a name of 1 to 40 characters.');
    }
    if (_vowKeys.length >= 3) {
      return _vowKeyResult(VowKeyOutcome.rejected, 'There can be at most 3 VowKeys.');
    }
    final payload = nextScan;
    if (payload == null) return _vowKeyResult(VowKeyOutcome.cancelled);
    if (_vowKeyPayloads.containsValue(payload)) {
      return _vowKeyResult(VowKeyOutcome.rejected, 'That tag or code is already a VowKey.');
    }
    final id = 'key-${_nextVowKey++}';
    _vowKeys.add(VowKey(id: id, name: trimmed, kind: kind, addedAt: _now()));
    _vowKeyPayloads[id] = payload;
    _vowKeyResetDueAt = null;
    return _vowKeyResult(VowKeyOutcome.done);
  }

  @override
  Future<VowKeyResult> presentVowKey(VowKeyKind kind) async {
    _maybeFail();
    if (_vowKeyStatus().keys.isEmpty) {
      return _vowKeyResult(VowKeyOutcome.rejected, 'There is no VowKey to show.');
    }
    final payload = nextScan;
    if (payload == null) return _vowKeyResult(VowKeyOutcome.cancelled);
    if (!_vowKeyPayloads.containsValue(payload)) {
      _vowKeyPresentedAt = null;
      return _vowKeyResult(VowKeyOutcome.notRecognised, 'That is not one of your VowKeys.');
    }
    _vowKeyPresentedAt = _now();
    return _vowKeyResult(VowKeyOutcome.done);
  }

  @override
  Future<VowKeyResult> removeVowKey(String id) async {
    _maybeFail();
    if (!_consumeVowKey()) {
      return _vowKeyResult(VowKeyOutcome.rejected, 'Show one of your VowKeys first.');
    }
    if (!_vowKeys.any((key) => key.id == id)) {
      return _vowKeyResult(VowKeyOutcome.rejected, 'That VowKey no longer exists.');
    }
    _vowKeys.removeWhere((key) => key.id == id);
    _vowKeyPayloads.remove(id);
    return _vowKeyResult(VowKeyOutcome.done);
  }

  @override
  Future<VowKeyResult> requestVowKeyReset() async {
    _maybeFail();
    if (_vowKeys.isEmpty) {
      return _vowKeyResult(VowKeyOutcome.rejected, 'There is no VowKey to forget.');
    }
    _vowKeyResetDueAt ??= _now().add(vowKeyResetDelay);
    return _vowKeyResult(VowKeyOutcome.done);
  }

  @override
  Future<VowKeyResult> cancelVowKeyReset() async {
    _maybeFail();
    _vowKeyResetDueAt = null;
    return _vowKeyResult(VowKeyOutcome.done);
  }

  /// Calendar access as iOS would report it.
  CalendarAccess calendarAccess = CalendarAccess.notDetermined;

  /// What [requestCalendarAccess] changes [calendarAccess] to.
  CalendarAccess calendarAccessAfterRequest = CalendarAccess.fullAccess;

  /// The calendars on the simulated device.
  List<DeviceCalendar> calendars = const [];

  /// Every occurrence in every calendar; [listCalendarEvents] filters them.
  List<CalendarOccurrence> calendarEvents = const [];

  @override
  Future<CalendarAccess> getCalendarAccess() async {
    _maybeFail();
    return calendarAccess;
  }

  @override
  Future<CalendarAccess> requestCalendarAccess() async {
    _maybeFail();
    if (calendarAccess.canAsk) calendarAccess = calendarAccessAfterRequest;
    return calendarAccess;
  }

  @override
  Future<List<DeviceCalendar>> listCalendars() async {
    _maybeFail();
    return calendarAccess.canRead ? List.unmodifiable(calendars) : const [];
  }

  @override
  Future<List<CalendarOccurrence>> listCalendarEvents({
    required List<String> calendarIds,
    required DateTime from,
    required int days,
  }) async {
    _maybeFail();
    if (!calendarAccess.canRead) return const [];
    final span = days < 1 ? 1 : (days > 14 ? 14 : days);
    final until = DateTime(from.year, from.month, from.day + span, from.hour, from.minute);
    // Like EventKit: anything that overlaps the span.
    return [
      for (final event in calendarEvents)
        if (calendarIds.contains(event.calendarId) &&
            event.end.isAfter(from) &&
            event.start.isBefore(until))
          event,
    ]..sort((a, b) => a.start.compareTo(b.start));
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

  @override
  Future<bool> openSystemSettings() async {
    _maybeFail();
    systemSettingsOpened++;
    return true;
  }
}

class _Pending {
  _Pending({required this.operation, required this.change, this.selection});

  final StrictOperation operation;
  final PendingChange change;
  final SelectionSummary? selection;
}
