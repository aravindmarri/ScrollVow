import 'package:meta/meta.dart';

import '../../features/budgets/domain/budget_models.dart';
import '../../features/protection/domain/integrity.dart';
import '../../features/protection/domain/strict_policy.dart';
import '../../features/schedules/domain/schedule_models.dart';
import '../../features/vows/domain/vow_models.dart';

export '../../features/budgets/domain/budget_models.dart' show UsageBudget;
export '../../features/lifesync/domain/calendar_models.dart'
    show CalendarAccess, CalendarOccurrence, DeviceCalendar;
export '../../features/protection/domain/integrity.dart'
    show
        EvidenceLevel,
        FindingAction,
        FindingSeverity,
        IntegrityCode,
        IntegrityFinding,
        IntegrityReport,
        IntegrityState,
        ObservedState;
export '../../features/protection/domain/policy_simulator.dart'
    show
        PolicySimulation,
        SimulatedDay,
        SimulationMarker,
        SimulationNote,
        SimulationNoteCode,
        SimulationSegment;
export '../../features/protection/domain/strict_policy.dart' show ReductionReason;
export '../../features/schedules/domain/schedule_models.dart' show SelectionList;
export '../../features/vows/domain/vow_models.dart' show LocalDay, Vow, VowMode, VowState;

// Domain models for everything that crosses the native bridge. The generated
// Pigeon DTOs are converted to and from these in exactly one file
// (pigeon_protection_gateway.dart); the rest of the app never sees a DTO.
//
// There is no type here that can hold an application token. Dart only ever
// receives counts.

// ---------------------------------------------------------------------------
// Authorization
// ---------------------------------------------------------------------------
enum AuthorizationState {
  notDetermined,
  approved,
  denied,
  revoked,
  restricted,
  unavailable,
  missingEntitlement,
  unsupportedEnvironment,
}

@immutable
class AuthorizationStatus {
  const AuthorizationStatus({required this.state, required this.canRequest, this.detail});

  static const AuthorizationStatus approved = AuthorizationStatus(
    state: AuthorizationState.approved,
    canRequest: false,
  );

  final AuthorizationState state;
  final bool canRequest;
  final String? detail;

  bool get isApproved => state == AuthorizationState.approved;
}

// ---------------------------------------------------------------------------
// Selection
// ---------------------------------------------------------------------------
enum SelectionOutcome {
  unchanged,
  applied,
  reductionScheduled,
  pinRequired,
  cancelled,
  limitExceeded,
  unauthorized,
  failed,

  /// A VowKey must be shown before items can be taken off a list in use.
  vowKeyRequired,
}

@immutable
class SelectionSummary {
  const SelectionSummary({
    required this.applicationCount,
    required this.categoryCount,
    required this.webDomainCount,
    this.hasPendingReduction = false,
    this.hasDraft = false,
    this.voidedByRevocation = false,
    this.outcome = SelectionOutcome.unchanged,
    this.pendingEffectiveAt,
    this.message,
    this.slot = SelectionList.mainSlot,
  });

  static const SelectionSummary empty = SelectionSummary(
    applicationCount: 0,
    categoryCount: 0,
    webDomainCount: 0,
  );

  /// The blocked list this is about. 0 is the main list.
  final int slot;
  final int applicationCount;
  final int categoryCount;
  final int webDomainCount;
  final bool hasPendingReduction;
  final bool hasDraft;
  final bool voidedByRevocation;
  final SelectionOutcome outcome;
  final DateTime? pendingEffectiveAt;
  final String? message;

  int get total => applicationCount + categoryCount + webDomainCount;
  bool get isEmpty => total == 0;

  /// "3 apps, 1 category, 2 websites", or "Nothing selected".
  String get description {
    if (isEmpty) return 'Nothing selected';
    return [
      if (applicationCount > 0) _plural(applicationCount, 'app', 'apps'),
      if (categoryCount > 0) _plural(categoryCount, 'category', 'categories'),
      if (webDomainCount > 0) _plural(webDomainCount, 'website', 'websites'),
    ].join(', ');
  }

  static String _plural(int count, String one, String many) => '$count ${count == 1 ? one : many}';
}

// ---------------------------------------------------------------------------
// Policy
// ---------------------------------------------------------------------------
enum PolicyOperationKind {
  upsertSchedule,
  deleteSchedule,
  setStrictMode,
  setCooldownMinutes,
  setDenyAppRemoval,
  commitSelectionDraft,
  removeAccountabilityPin,
  resetAccountabilityPin,
  upsertSelectionList,
  deleteSelectionList,
  upsertVow,
  commitVow,
  endVow,
  deleteVow,
  upsertBudget,
  deleteBudget,
}

@immutable
class PolicyChangeRequest {
  const PolicyChangeRequest._({
    required this.kind,
    this.schedule,
    this.scheduleId,
    this.boolValue,
    this.intValue,
    this.stringValue,
    this.vow,
    this.vowId,
    this.budget,
    this.accountabilityPin,
  });

  const PolicyChangeRequest.upsertSchedule(FocusSchedule schedule)
    : this._(kind: PolicyOperationKind.upsertSchedule, schedule: schedule);

  const PolicyChangeRequest.deleteSchedule(String scheduleId)
    : this._(kind: PolicyOperationKind.deleteSchedule, scheduleId: scheduleId);

  const PolicyChangeRequest.setStrictMode({required bool enabled})
    : this._(kind: PolicyOperationKind.setStrictMode, boolValue: enabled);

  const PolicyChangeRequest.setCooldownMinutes(int minutes)
    : this._(kind: PolicyOperationKind.setCooldownMinutes, intValue: minutes);

  const PolicyChangeRequest.setDenyAppRemoval({required bool enabled})
    : this._(kind: PolicyOperationKind.setDenyAppRemoval, boolValue: enabled);

  /// Schedules the selection draft parked for the list in [slot].
  const PolicyChangeRequest.commitSelectionDraft({int slot = SelectionList.mainSlot})
    : this._(
        kind: PolicyOperationKind.commitSelectionDraft,
        intValue: slot == SelectionList.mainSlot ? null : slot,
      );

  const PolicyChangeRequest.removeAccountabilityPin()
    : this._(kind: PolicyOperationKind.removeAccountabilityPin);

  const PolicyChangeRequest.resetAccountabilityPin()
    : this._(kind: PolicyOperationKind.resetAccountabilityPin);

  /// Creates a blocked list. The engine picks its slot.
  const PolicyChangeRequest.createSelectionList(String name)
    : this._(kind: PolicyOperationKind.upsertSelectionList, stringValue: name);

  const PolicyChangeRequest.renameSelectionList(int slot, String name)
    : this._(kind: PolicyOperationKind.upsertSelectionList, intValue: slot, stringValue: name);

  /// Refused by the engine while any schedule uses the list.
  const PolicyChangeRequest.deleteSelectionList(int slot)
    : this._(kind: PolicyOperationKind.deleteSelectionList, intValue: slot);

  /// Creates a draft vow, or edits one. Only the name, motivation, mode,
  /// days and change delay are read.
  const PolicyChangeRequest.upsertVow(Vow vow)
    : this._(kind: PolicyOperationKind.upsertVow, vow: vow);

  /// Makes the draft vow [vowId]. From then on weakening it waits.
  const PolicyChangeRequest.commitVow(String vowId)
    : this._(kind: PolicyOperationKind.commitVow, vowId: vowId);

  /// Ends the vow [vowId] early. Waits for the vow's change delay.
  const PolicyChangeRequest.endVow(String vowId)
    : this._(kind: PolicyOperationKind.endVow, vowId: vowId);

  /// Deletes a draft, or a vow that has finished, with its schedules.
  const PolicyChangeRequest.deleteVow(String vowId)
    : this._(kind: PolicyOperationKind.deleteVow, vowId: vowId);

  /// Sets the daily limit of a list. A new or lower limit applies at once;
  /// a higher one waits like any other weakening change.
  const PolicyChangeRequest.upsertBudget(UsageBudget budget)
    : this._(kind: PolicyOperationKind.upsertBudget, intValue: null, budget: budget);

  /// Removes the daily limit of the list in [slot]. Waits.
  const PolicyChangeRequest.deleteBudget(int slot)
    : this._(kind: PolicyOperationKind.deleteBudget, intValue: slot);

  final PolicyOperationKind kind;
  final FocusSchedule? schedule;
  final String? scheduleId;
  final bool? boolValue;
  final int? intValue;
  final String? stringValue;
  final Vow? vow;
  final String? vowId;
  final UsageBudget? budget;

  /// Held only for the duration of one bridge call. Never logged or stored.
  final String? accountabilityPin;

  PolicyChangeRequest withPin(String pin) => PolicyChangeRequest._(
    kind: kind,
    schedule: schedule,
    scheduleId: scheduleId,
    boolValue: boolValue,
    intValue: intValue,
    stringValue: stringValue,
    vow: vow,
    vowId: vowId,
    budget: budget,
    accountabilityPin: pin,
  );

  /// The same request expressed for the strict-mode rules.
  StrictOperation get strictOperation => switch (kind) {
    PolicyOperationKind.upsertSchedule => StrictOperation(
      kind: StrictOperationKind.upsertSchedule,
      schedule: schedule,
      scheduleId: schedule?.id,
    ),
    PolicyOperationKind.deleteSchedule => StrictOperation(
      kind: StrictOperationKind.deleteSchedule,
      scheduleId: scheduleId,
    ),
    PolicyOperationKind.setStrictMode => StrictOperation(
      kind: StrictOperationKind.setStrictMode,
      boolValue: boolValue,
    ),
    PolicyOperationKind.setCooldownMinutes => StrictOperation(
      kind: StrictOperationKind.setCooldownMinutes,
      intValue: intValue,
    ),
    PolicyOperationKind.setDenyAppRemoval => StrictOperation(
      kind: StrictOperationKind.setDenyAppRemoval,
      boolValue: boolValue,
    ),
    PolicyOperationKind.commitSelectionDraft => StrictOperation(
      kind: StrictOperationKind.replaceSelection,
      intValue: intValue,
    ),
    PolicyOperationKind.removeAccountabilityPin => const StrictOperation(
      kind: StrictOperationKind.removeAccountabilityPin,
      boolValue: false,
    ),
    PolicyOperationKind.resetAccountabilityPin => const StrictOperation(
      kind: StrictOperationKind.removeAccountabilityPin,
      boolValue: true,
    ),
    PolicyOperationKind.upsertSelectionList => StrictOperation(
      kind: StrictOperationKind.upsertSelectionList,
      intValue: intValue,
      stringValue: stringValue,
    ),
    PolicyOperationKind.deleteSelectionList => StrictOperation(
      kind: StrictOperationKind.deleteSelectionList,
      intValue: intValue,
    ),
    PolicyOperationKind.upsertVow => StrictOperation(kind: StrictOperationKind.upsertVow, vow: vow),
    PolicyOperationKind.commitVow => StrictOperation(
      kind: StrictOperationKind.commitVow,
      vowId: vowId,
    ),
    PolicyOperationKind.endVow => StrictOperation(kind: StrictOperationKind.endVow, vowId: vowId),
    PolicyOperationKind.deleteVow => StrictOperation(
      kind: StrictOperationKind.deleteVow,
      vowId: vowId,
    ),
    PolicyOperationKind.upsertBudget => StrictOperation(
      kind: StrictOperationKind.upsertBudget,
      intValue: budget?.slot,
      budget: budget,
    ),
    PolicyOperationKind.deleteBudget => StrictOperation(
      kind: StrictOperationKind.deleteBudget,
      intValue: intValue,
    ),
  };
}

@immutable
class PendingChange {
  const PendingChange({
    required this.id,
    required this.kind,
    required this.targetKey,
    required this.summary,
    required this.createdAt,
    required this.effectiveAt,
    required this.requiredSeconds,
    required this.creditedSeconds,
    required this.reasons,
    required this.isReady,
  });

  final String id;
  final PolicyOperationKind kind;
  final String targetKey;
  final String summary;
  final DateTime createdAt;

  /// Earliest wall-clock time the change may apply.
  final DateTime effectiveAt;

  /// Monotonic seconds that must be observed before the change may apply.
  final int requiredSeconds;

  /// Monotonic seconds observed so far. Moving the device clock cannot
  /// increase this.
  final int creditedSeconds;
  final List<ReductionReason> reasons;
  final bool isReady;

  double get progress =>
      requiredSeconds <= 0 ? 1 : (creditedSeconds / requiredSeconds).clamp(0, 1).toDouble();
}

@immutable
class MonitoringFailure {
  const MonitoringFailure({required this.activityName, required this.code, required this.message});

  final String activityName;
  final String code;
  final String message;
}

@immutable
class MonitoringReport {
  const MonitoringReport({
    required this.requested,
    required this.registered,
    required this.failures,
    required this.at,
  });

  final int requested;
  final int registered;
  final List<MonitoringFailure> failures;
  final DateTime at;

  bool get isHealthy => failures.isEmpty && registered == requested;
}

@immutable
class PolicySnapshot {
  const PolicySnapshot({
    required this.version,
    required this.isActivated,
    required this.strictMode,
    required this.cooldownMinutes,
    required this.denyAppRemoval,
    required this.schedules,
    required this.pendingChanges,
    required this.applicationCount,
    required this.categoryCount,
    required this.webDomainCount,
    required this.isReadable,
    this.selectionLists = const [],
    this.vows = const [],
    this.vowStates = const {},
    this.today = 0,
    this.budgets = const [],
    this.activatedAt,
    this.loadIssue,
  });

  /// What a fresh install looks like before onboarding.
  static const PolicySnapshot initial = PolicySnapshot(
    version: 0,
    isActivated: false,
    strictMode: true,
    cooldownMinutes: 1440,
    denyAppRemoval: false,
    schedules: [],
    pendingChanges: [],
    applicationCount: 0,
    categoryCount: 0,
    webDomainCount: 0,
    isReadable: true,
  );

  final int version;
  final bool isActivated;
  final bool strictMode;
  final int cooldownMinutes;
  final bool denyAppRemoval;
  final List<FocusSchedule> schedules;
  final List<PendingChange> pendingChanges;

  /// The blocked lists besides the main one, in slot order.
  final List<SelectionList> selectionLists;

  /// Vows, drafts included.
  final List<Vow> vows;

  /// The state of each vow by id, worked out by the engine for [today].
  final Map<String, VowState> vowStates;

  /// The day the engine took to be today, as a [LocalDay] number. A vow's
  /// days are counted from it. Earlier than the device's day while the
  /// clock looks tampered with.
  final int today;

  /// Daily usage budgets, in slot order.
  final List<UsageBudget> budgets;

  /// Counts of the main list.
  final int applicationCount;
  final int categoryCount;
  final int webDomainCount;

  /// False when the native policy file is missing or corrupt.
  final bool isReadable;
  final DateTime? activatedAt;
  final String? loadIssue;

  PolicyRules get rules => PolicyRules(
    activated: isActivated,
    strictMode: strictMode,
    cooldownMinutes: cooldownMinutes,
    denyAppRemoval: denyAppRemoval,
    schedules: schedules,
    selectionLists: selectionLists,
    mainItemCount: applicationCount + categoryCount + webDomainCount,
    vows: vows,
    budgets: budgets,
  );

  Vow? vowWithId(String identifier) => rules.vowWithId(identifier);

  /// The engine's state for [vow]. A vow the engine did not report on is
  /// treated as a draft, which shields nothing.
  VowState stateOf(Vow vow) => vowStates[vow.id] ?? VowState.draft;

  /// The schedules that belong to the vow [vowId], switched on or not.
  List<FocusSchedule> schedulesOf(String vowId) => [
    for (final schedule in schedules)
      if (schedule.vowId == vowId) schedule,
  ];

  SelectionSummary get selection => SelectionSummary(
    applicationCount: applicationCount,
    categoryCount: categoryCount,
    webDomainCount: webDomainCount,
  );

  /// The name of the list in [slot]: "Main list", or the name it was given.
  String listName(int slot) => rules.listName(slot);

  /// How many schedules, switched on or not, shield the list in [slot].
  int schedulesUsing(int slot) => schedules.where((schedule) => schedule.listSlot == slot).length;

  PendingChange? pendingFor(String targetKey) {
    for (final change in pendingChanges) {
      if (change.targetKey == targetKey) return change;
    }
    return null;
  }
}

enum PolicyChangeOutcome {
  applied,
  scheduled,
  rejected,
  pinRequired,
  pinInvalid,
  pinLockedOut,
  unauthorized,

  /// A VowKey must be shown before this change.
  vowKeyRequired,
}

@immutable
class PolicyChangeResult {
  const PolicyChangeResult({
    required this.outcome,
    required this.policy,
    this.reasons = const [],
    this.removedMinutesPerWeek = 0,
    this.message,
    this.errorCode,
    this.effectiveAt,
    this.lockoutSeconds,
    this.monitoring,
  });

  final PolicyChangeOutcome outcome;
  final PolicySnapshot policy;
  final List<ReductionReason> reasons;
  final int removedMinutesPerWeek;
  final String? message;
  final String? errorCode;
  final DateTime? effectiveAt;
  final int? lockoutSeconds;
  final MonitoringReport? monitoring;

  bool get succeeded =>
      outcome == PolicyChangeOutcome.applied || outcome == PolicyChangeOutcome.scheduled;
}

@immutable
class PolicyChangePreview {
  const PolicyChangePreview({
    required this.isValid,
    required this.isReduction,
    required this.willBeDelayed,
    required this.requiresPin,
    this.requiresVowKey = false,
    required this.delaySeconds,
    required this.reasons,
    required this.removedMinutesPerWeek,
    this.errorCode,
    this.message,
  });

  final bool isValid;
  final bool isReduction;
  final bool willBeDelayed;
  final bool requiresPin;

  /// A VowKey must be shown before this change is submitted.
  final bool requiresVowKey;
  final int delaySeconds;
  final List<ReductionReason> reasons;
  final int removedMinutesPerWeek;
  final String? errorCode;
  final String? message;
}

@immutable
class ActivationRequest {
  const ActivationRequest({
    required this.schedules,
    required this.strictMode,
    required this.cooldownMinutes,
    required this.denyAppRemoval,
    this.selectionLists,
    this.vows,
    this.budgets,
  });

  final List<FocusSchedule> schedules;
  final bool strictMode;
  final int cooldownMinutes;
  final bool denyAppRemoval;

  /// Only when a configuration is being restored: its blocked lists. Their
  /// tokens are still held natively; only the names travel.
  final List<SelectionList>? selectionLists;

  /// Only when a configuration is being restored: its vows as they were,
  /// made or not, so that a restore never loosens a commitment.
  final List<Vow>? vows;

  /// Only when a configuration is being restored: its daily budgets.
  final List<UsageBudget>? budgets;
}

// ---------------------------------------------------------------------------
// Live status
// ---------------------------------------------------------------------------
enum ProtectionState {
  active,
  scheduled,
  inactive,
  authorizationRequired,
  degraded,
  configurationError,
}

@immutable
class ProtectionStatus {
  const ProtectionStatus({
    required this.state,
    required this.evaluatedAt,
    this.activeKinds = const [],
    this.activeScheduleNames = const [],
    this.isContinuous = false,
    this.issues = const [],
    this.conservativeHold = false,
    this.shieldsVerified = false,
    this.policyVersion = 0,
    this.strictMode = false,
    this.applicationCount = 0,
    this.categoryCount = 0,
    this.webDomainCount = 0,
    this.pendingChangeCount = 0,
    this.budgetSlots = const [],
    this.releaseAt,
    this.nextStartAt,
    this.nextScheduleName,
    this.nextKind,
    this.integrity = IntegrityReport.unknown,
  });

  final ProtectionState state;

  /// Protection health in full. [state] is a coarser view of the same
  /// judgement.
  final IntegrityReport integrity;
  final DateTime evaluatedAt;
  final List<ScheduleKind> activeKinds;
  final List<String> activeScheduleNames;
  final bool isContinuous;

  /// Machine readable issue codes, such as `selection_empty`.
  final List<String> issues;

  /// Shields are held only because of clock or time-zone caution.
  final bool conservativeHold;

  /// The engine read back its own stores and registrations and they match
  /// the plan. This is not evidence that iOS is shielding anything.
  final bool shieldsVerified;
  final int policyVersion;
  final bool strictMode;
  final int applicationCount;
  final int categoryCount;
  final int webDomainCount;
  final int pendingChangeCount;

  /// Lists blocked today because their daily limit was reached.
  final List<int> budgetSlots;
  final DateTime? releaseAt;
  final DateTime? nextStartAt;
  final String? nextScheduleName;
  final ScheduleKind? nextKind;

  int get blockedItemCount => applicationCount + categoryCount + webDomainCount;
}

// ---------------------------------------------------------------------------
// Accountability
// ---------------------------------------------------------------------------
@immutable
class AccountabilityStatus {
  const AccountabilityStatus({
    required this.isPinSet,
    this.failedAttempts = 0,
    this.lockoutSeconds = 0,
    this.resetPending = false,
    this.usesPartnerCodes = false,
    this.resetEffectiveAt,
  });

  final bool isPinSet;

  /// The partner approves with codes from their authenticator app.
  final bool usesPartnerCodes;
  final int failedAttempts;
  final int lockoutSeconds;
  final bool resetPending;
  final DateTime? resetEffectiveAt;
}

enum PinResult {
  success,
  invalidFormat,
  incorrect,
  lockedOut,
  notSet,
  currentPinRequired,
  failed,
  cancelled,
}

@immutable
class PinOperationResult {
  const PinOperationResult({
    required this.result,
    this.lockoutSeconds = 0,
    this.attemptsBeforeLockout = 0,
    this.message,
  });

  final PinResult result;
  final int lockoutSeconds;
  final int attemptsBeforeLockout;
  final String? message;

  bool get isSuccess => result == PinResult.success;
}

// ---------------------------------------------------------------------------
// History
// ---------------------------------------------------------------------------
enum ProtectionEventType {
  sessionStarted,
  sessionEnded,
  shieldDismissed,
  authorizationLost,
  authorizationRestored,
  policyChanged,
  pendingApplied,
  clockSuspicious,
  configurationError,
  monitoringFailed;

  static ProtectionEventType? fromName(String name) {
    for (final type in ProtectionEventType.values) {
      if (type.name == name) return type;
    }
    return null;
  }
}

@immutable
class ProtectionEvent {
  const ProtectionEvent({
    required this.id,
    required this.at,
    required this.type,
    this.kind,
    this.detail,
  });

  final String id;
  final DateTime at;
  final ProtectionEventType type;
  final ScheduleKind? kind;
  final String? detail;
}

/// What happened to a change to the policy. The same names, in the same
/// order, as the native `ChangeEvent`.
enum ChangeEvent {
  applied,
  scheduled,
  cancelled,
  appliedAfterWait,
  dropped,
  activated;

  /// A few words for the history list.
  String get label => switch (this) {
    ChangeEvent.applied => 'Applied',
    ChangeEvent.scheduled => 'Requested, waiting',
    ChangeEvent.cancelled => 'Cancelled',
    ChangeEvent.appliedAfterWait => 'Applied after the wait',
    ChangeEvent.dropped => 'Dropped',
    ChangeEvent.activated => 'Activated',
  };
}

/// One entry in the native engine's local change history. Read only on this
/// side.
@immutable
class ChangeRecord {
  const ChangeRecord({
    required this.id,
    required this.at,
    required this.event,
    required this.summary,
    this.reasons = const [],
    this.delaySeconds = 0,
    this.kind,
    this.targetKey,
  });

  final String id;
  final DateTime at;
  final ChangeEvent event;

  /// May name a schedule, a list or a vow. Never logged.
  final String summary;
  final List<ReductionReason> reasons;

  /// How long the change had to wait. Zero when it applied at once.
  final int delaySeconds;

  /// `null` for activation.
  final PolicyOperationKind? kind;
  final String? targetKey;
}

// ---------------------------------------------------------------------------
// On-device AI
// ---------------------------------------------------------------------------
enum AIAvailabilityState {
  available,
  disabledByUser,
  unsupportedOS,
  deviceNotEligible,
  appleIntelligenceNotEnabled,
  modelNotReady,
  unsupportedLocale,
  unavailable,
}

@immutable
class AIAvailability {
  const AIAvailability({required this.state, this.detail});

  final AIAvailabilityState state;
  final String? detail;

  bool get isAvailable => state == AIAvailabilityState.available;
}

@immutable
class RoutineSuggestion {
  const RoutineSuggestion({
    required this.success,
    this.schedules = const [],
    this.notes = const [],
    this.errorCode,
    this.message,
  });

  final bool success;

  /// Validated by deterministic native code, and still only a proposal.
  final List<FocusSchedule> schedules;
  final List<String> notes;
  final String? errorCode;
  final String? message;
}

@immutable
class InsightFact {
  const InsightFact(this.label, this.value);

  final String label;
  final String value;

  @override
  String toString() => '$label: $value';
}

/// A line the user approved for the shield. With [vowId] it belongs to that
/// vow and is shown while the vow's schedules are shielding; without, at any
/// time.
@immutable
class ShieldMessage {
  const ShieldMessage(this.text, {this.vowId});

  final String text;
  final String? vowId;

  @override
  bool operator ==(Object other) =>
      other is ShieldMessage && other.text == text && other.vowId == vowId;

  @override
  int get hashCode => Object.hash(text, vowId);

  @override
  String toString() => 'ShieldMessage(${vowId ?? 'any time'})';
}

@immutable
class GeneratedText {
  const GeneratedText({required this.success, this.text = '', this.errorCode, this.message});

  final bool success;
  final String text;
  final String? errorCode;
  final String? message;
}

// ---------------------------------------------------------------------------
// Environment and diagnostics
// ---------------------------------------------------------------------------
@immutable
class EnvironmentInfo {
  const EnvironmentInfo({
    required this.osVersion,
    required this.appVersion,
    required this.buildNumber,
    required this.isSimulator,
    required this.appGroupAvailable,
    required this.protectedDataDirectory,
    required this.diagnosticsEnabled,
    required this.reminderMinutes,
    required this.notificationsAuthorized,
    required this.aiEnabled,
  });

  final String osVersion;
  final String appVersion;
  final String buildNumber;
  final bool isSimulator;
  final bool appGroupAvailable;

  /// Directory excluded from backup where the database lives. Empty when the
  /// bridge has no file system (tests and the debug bridge).
  final String protectedDataDirectory;
  final bool diagnosticsEnabled;
  final int reminderMinutes;
  final bool notificationsAuthorized;
  final bool aiEnabled;
}

enum DiagnosticLevel { debug, info, notice, warning, error }

// ---------------------------------------------------------------------------
// VowKey
// ---------------------------------------------------------------------------
enum VowKeyKind { nfc, qr }

/// A registered NFC tag or QR code. What it holds never leaves the native
/// side: only a salted digest is kept there.
@immutable
class VowKey {
  const VowKey({required this.id, required this.name, required this.kind, required this.addedAt});

  final String id;
  final String name;
  final VowKeyKind kind;
  final DateTime addedAt;
}

@immutable
class VowKeyStatus {
  const VowKeyStatus({
    required this.keys,
    required this.nfcAvailable,
    required this.cameraAvailable,
    this.resetDueAt,
  });

  static const VowKeyStatus none = VowKeyStatus(
    keys: [],
    nfcAvailable: false,
    cameraAvailable: false,
  );

  final List<VowKey> keys;
  final bool nfcAvailable;
  final bool cameraAvailable;

  /// When "I lost my VowKeys" forgets every key.
  final DateTime? resetDueAt;

  bool get hasKeys => keys.isNotEmpty;
}

enum VowKeyOutcome { done, cancelled, unavailable, notRecognised, rejected }

@immutable
class VowKeyResult {
  const VowKeyResult({required this.outcome, required this.status, this.message});

  final VowKeyOutcome outcome;
  final VowKeyStatus status;
  final String? message;
}

// ---------------------------------------------------------------------------
// Encrypted backup
// ---------------------------------------------------------------------------
enum BackupOpenOutcome { opened, noFile, notABackup, cannotOpen }

/// The result of opening the backup file picked last.
@immutable
class BackupOpenResult {
  const BackupOpenResult(this.outcome, [this.contents]);

  final BackupOpenOutcome outcome;

  /// The backup's JSON, only when it opened.
  final String? contents;
}

// ---------------------------------------------------------------------------
// VowPartner approval history
// ---------------------------------------------------------------------------
enum PartnerApprovalResult { approved, refused, lockedOut }

/// One time the partner's approval was asked for. Holds no PIN or code.
@immutable
class PartnerApproval {
  const PartnerApproval({required this.at, required this.result, required this.byCode, this.kind});

  final DateTime at;
  final PartnerApprovalResult result;
  final bool byCode;

  /// The kind of change it was for, when there was one.
  final PolicyOperationKind? kind;
}
