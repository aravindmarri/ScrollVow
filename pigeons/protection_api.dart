// Pigeon definition of the bridge between the Flutter UI and the native Swift
// protection engine.
//
// Generate with:  dart run pigeon --input pigeons/protection_api.dart
// (tool/bootstrap does this for you.)
//
// Design rules for this file:
//  * Application / category / web-domain tokens never cross this bridge. They
//    are opaque to us and stay in Swift; Dart only ever sees counts.
//  * There is deliberately NO "clear all shields" call. Every change that can
//    weaken protection goes through `requestPolicyChange`, which is validated
//    by the native strict-mode engine.
//  * Every host method is `@async`. That keeps the generated Swift protocol
//    entirely `async throws`, so the main-actor bridge class can implement it
//    without isolation mismatches.
//  * Timestamps are milliseconds since the Unix epoch (UTC).
//  * Do not name a field `description`: the generated Swift structs conform to
//    CustomStringConvertible.
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/core/platform/generated/protection_api.g.dart',
    dartOptions: DartOptions(),
    swiftOut: 'ios/Runner/Bridge/ProtectionApi.g.swift',
    swiftOptions: SwiftOptions(),
    dartPackageName: 'scrollvow',
  ),
)
// ---------------------------------------------------------------------------
// Authorization
// ---------------------------------------------------------------------------
enum AuthorizationStateDto {
  /// The user has not been asked yet.
  notDetermined,

  /// Screen Time access is granted.
  approved,

  /// The user declined or cancelled the request.
  denied,

  /// Access was granted earlier and has since been taken away.
  revoked,

  /// Screen Time is restricted on this device (for example by a parent or MDM).
  restricted,

  /// The system reported that Family Controls is unavailable.
  unavailable,

  /// The build is missing the Family Controls entitlement.
  missingEntitlement,

  /// The environment cannot enforce shields (for example the iOS Simulator).
  unsupportedEnvironment,
}

class AuthorizationStatusDto {
  AuthorizationStatusDto({required this.state, required this.canRequest, this.detail});

  AuthorizationStateDto state;

  /// Whether calling `requestAuthorization` can plausibly change the state.
  bool canRequest;

  /// Human readable explanation. Never contains personal data.
  String? detail;
}

// ---------------------------------------------------------------------------
// Selection (counts only - tokens stay native)
// ---------------------------------------------------------------------------
enum SelectionOutcomeDto {
  unchanged,
  applied,

  /// Additions were applied; removals are waiting for the cooldown.
  reductionScheduled,

  /// Removals need the accountability PIN before they can be scheduled.
  pinRequired,
  cancelled,

  /// More tokens than iOS can shield at once.
  limitExceeded,
  unauthorized,
  failed,

  /// A VowKey must be shown before items can be taken off a list in use.
  vowKeyRequired,
}

class SelectionSummaryDto {
  SelectionSummaryDto({
    required this.slot,
    required this.applicationCount,
    required this.categoryCount,
    required this.webDomainCount,
    required this.hasPendingReduction,
    required this.hasDraft,
    required this.voidedByRevocation,
    required this.outcome,
    this.pendingEffectiveAtMs,
    this.message,
  });

  /// The blocked list this is about. 0 is the main list.
  int slot;
  int applicationCount;
  int categoryCount;
  int webDomainCount;
  bool hasPendingReduction;

  /// A proposed selection is parked until the accountability PIN is supplied.
  bool hasDraft;

  /// iOS voids tokens when authorization is revoked; the user must pick again.
  bool voidedByRevocation;
  SelectionOutcomeDto outcome;
  int? pendingEffectiveAtMs;
  String? message;
}

/// A named blocked list other than the main one. Counts only, as always.
class SelectionListDto {
  SelectionListDto({
    required this.slot,
    required this.name,
    required this.applicationCount,
    required this.categoryCount,
    required this.webDomainCount,
  });

  /// 1...8. Slot 0, the main list, always exists and is not listed.
  int slot;
  String name;
  int applicationCount;
  int categoryCount;
  int webDomainCount;
}

// ---------------------------------------------------------------------------
// Schedules
// ---------------------------------------------------------------------------
enum ScheduleKindDto { office, sleep, study, gym, custom }

class ScheduleWindowDto {
  ScheduleWindowDto({
    required this.weekdayMask,
    required this.startMinute,
    required this.endMinute,
  });

  /// Bit 0 = Monday ... bit 6 = Sunday. The weekday is the day the window STARTS.
  int weekdayMask;

  /// Local wall-clock minute of day, 0...1439.
  int startMinute;

  /// Local wall-clock minute of day, 0...1439. A value less than or equal to
  /// `startMinute` means the window ends on the following day; equal means a
  /// full 24 hours.
  int endMinute;
}

class ScheduleDto {
  ScheduleDto({
    required this.id,
    required this.name,
    required this.kind,
    required this.isEnabled,
    required this.windows,
    this.selectionSlot,
    this.vowId,
  });

  String id;
  String name;
  ScheduleKindDto kind;
  bool isEnabled;
  List<ScheduleWindowDto> windows;

  /// The blocked list this schedule shields. `null` is the main list.
  int? selectionSlot;

  /// The vow this schedule belongs to. `null` follows the policy's own rules.
  String? vowId;
}

// ---------------------------------------------------------------------------
// Vows
// ---------------------------------------------------------------------------

/// How a vow treats a change that would weaken it, from gentlest to strictest.
enum VowModeDto { mindful, focus, vow }

/// Where a vow stands, worked out by the native engine for today.
enum VowStateDto {
  draft,
  scheduled,
  active,
  changePending,
  completed,
  recoveryPending,
  interrupted,
}

/// A commitment. Days are numbers: days since 1 January 1970.
///
/// When sent with `upsertVow` only the name, motivation, mode, days and
/// cooldown are read. Being made, ending early and the state are the engine's
/// to set.
class VowDto {
  VowDto({
    required this.id,
    required this.name,
    required this.motivation,
    required this.mode,
    required this.startDay,
    required this.cooldownMinutes,
    required this.state,
    required this.archivedSchedules,
    this.lastDay,
    this.committedOn,
    this.endedEarlyOn,
  });

  String id;
  String name;

  /// The user's own reason. Private: never logged by either side.
  String motivation;
  VowModeDto mode;
  int startDay;
  int cooldownMinutes;
  VowStateDto state;

  /// Schedules filed away after the vow finished, for its history.
  List<ScheduleDto> archivedSchedules;

  /// Inclusive. `null` is open-ended.
  int? lastDay;

  /// `null` for a draft.
  int? committedOn;
  int? endedEarlyOn;
}

// ---------------------------------------------------------------------------
// Policy and strict mode
// ---------------------------------------------------------------------------
enum PolicyOperationKindDto {
  upsertSchedule,
  deleteSchedule,
  setStrictMode,
  setCooldownMinutes,
  setDenyAppRemoval,

  /// Schedule the selection draft that `presentActivityPicker` parked.
  /// `intValue` is the slot of the list; `null` is the main list.
  commitSelectionDraft,

  /// Remove the accountability PIN (requires the current PIN).
  removeAccountabilityPin,

  /// Forgotten-PIN recovery: no PIN needed, always delayed.
  resetAccountabilityPin,

  /// Create a blocked list (`intValue == null`) or rename the one in slot
  /// `intValue`. `stringValue` is the name.
  upsertSelectionList,

  /// Delete the blocked list in slot `intValue`. Refused while a schedule
  /// uses it.
  deleteSelectionList,

  /// Create a draft vow, or edit one. The payload is `vow`.
  upsertVow,

  /// Make the draft vow `vowId`.
  commitVow,

  /// End the vow `vowId` early. Waits for the vow's cooldown.
  endVow,

  /// Delete the vow `vowId`: a draft, or a vow that has finished.
  deleteVow,

  /// Set the daily budget of a list. The payload is `budget`.
  upsertBudget,

  /// Remove the daily budget of the list in slot `intValue`.
  deleteBudget,
}

enum ReductionReasonDto {
  coverageReduced,
  strictModeDisabled,
  cooldownShortened,
  removalGuardDisabled,
  selectionReduced,
  accountabilityPinRemoved,
  commitmentShortened,
  modeWeakened,
  budgetLoosened,
}

class PolicyChangeRequestDto {
  PolicyChangeRequestDto({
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

  PolicyOperationKindDto kind;
  ScheduleDto? schedule;
  String? scheduleId;
  bool? boolValue;
  int? intValue;
  String? stringValue;
  VowDto? vow;
  String? vowId;
  BudgetDto? budget;

  /// Only read when a PIN is configured and the change reduces protection.
  /// Never logged, never persisted.
  String? accountabilityPin;
}

class PendingChangeDto {
  PendingChangeDto({
    required this.id,
    required this.kind,
    required this.targetKey,
    required this.summary,
    required this.createdAtMs,
    required this.effectiveAtMs,
    required this.requiredSeconds,
    required this.creditedSeconds,
    required this.reasons,
    required this.isReady,
  });

  String id;
  PolicyOperationKindDto kind;
  String targetKey;
  String summary;
  int createdAtMs;

  /// Earliest wall-clock time the change may apply.
  int effectiveAtMs;

  /// Monotonic seconds that must be observed before the change may apply.
  int requiredSeconds;

  /// Monotonic seconds observed so far. Clock changes cannot inflate this.
  int creditedSeconds;
  List<ReductionReasonDto> reasons;
  bool isReady;
}

class MonitoringFailureDto {
  MonitoringFailureDto({required this.activityName, required this.code, required this.message});

  String activityName;
  String code;
  String message;
}

class MonitoringReportDto {
  MonitoringReportDto({
    required this.requested,
    required this.registered,
    required this.failures,
    required this.atMs,
  });

  int requested;
  int registered;
  List<MonitoringFailureDto> failures;
  int atMs;
}

class PolicySnapshotDto {
  PolicySnapshotDto({
    required this.version,
    required this.isActivated,
    required this.strictMode,
    required this.cooldownMinutes,
    required this.denyAppRemoval,
    required this.schedules,
    required this.pendingChanges,
    required this.selectionLists,
    required this.vows,
    required this.today,
    required this.budgets,
    required this.applicationCount,
    required this.categoryCount,
    required this.webDomainCount,
    required this.isReadable,
    this.activatedAtMs,
    this.loadIssue,
  });

  int version;
  bool isActivated;
  bool strictMode;
  int cooldownMinutes;
  bool denyAppRemoval;
  List<ScheduleDto> schedules;
  List<PendingChangeDto> pendingChanges;

  /// The blocked lists besides the main one, in slot order.
  List<SelectionListDto> selectionLists;

  /// Vows, drafts included, with the state each is in today.
  List<VowDto> vows;

  /// The day number the engine took to be today when it worked out the
  /// states. The Flutter side counts a vow's days from it.
  int today;

  /// Daily usage budgets, one per list at most, in slot order.
  List<BudgetDto> budgets;

  /// Counts of the main list.
  int applicationCount;
  int categoryCount;
  int webDomainCount;

  /// False when the native policy file is missing or corrupt.
  bool isReadable;
  int? activatedAtMs;
  String? loadIssue;
}

enum PolicyChangeOutcomeDto {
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

class PolicyChangeResultDto {
  PolicyChangeResultDto({
    required this.outcome,
    required this.reasons,
    required this.removedMinutesPerWeek,
    required this.policy,
    this.message,
    this.errorCode,
    this.effectiveAtMs,
    this.lockoutSeconds,
    this.monitoring,
  });

  PolicyChangeOutcomeDto outcome;
  List<ReductionReasonDto> reasons;
  int removedMinutesPerWeek;
  PolicySnapshotDto policy;
  String? message;
  String? errorCode;
  int? effectiveAtMs;
  int? lockoutSeconds;
  MonitoringReportDto? monitoring;
}

class PolicyChangePreviewDto {
  PolicyChangePreviewDto({
    required this.isValid,
    required this.isReduction,
    required this.willBeDelayed,
    required this.requiresPin,
    required this.requiresVowKey,
    required this.delaySeconds,
    required this.reasons,
    required this.removedMinutesPerWeek,
    this.errorCode,
    this.message,
  });

  bool isValid;
  bool isReduction;
  bool willBeDelayed;
  bool requiresPin;
  bool requiresVowKey;
  int delaySeconds;
  List<ReductionReasonDto> reasons;
  int removedMinutesPerWeek;
  String? errorCode;
  String? message;
}

class ActivationRequestDto {
  ActivationRequestDto({
    required this.schedules,
    required this.strictMode,
    required this.cooldownMinutes,
    required this.denyAppRemoval,
    this.selectionLists,
    this.vows,
    this.budgets,
  });

  List<ScheduleDto> schedules;
  bool strictMode;
  int cooldownMinutes;
  bool denyAppRemoval;

  /// Only when a configuration is being restored: the names of its blocked
  /// lists. The tokens are still in the native token store; counts are ignored.
  List<SelectionListDto>? selectionLists;

  /// Only when a configuration is being restored: its vows as they were,
  /// made or not, so that a restore never loosens a commitment. States are
  /// ignored and worked out again.
  List<VowDto>? vows;

  /// Only when a configuration is being restored: its daily budgets.
  List<BudgetDto>? budgets;
}

/// A daily usage budget for one blocked list. iOS reports when the list's
/// combined use reaches it; the minutes used are never known.
class BudgetDto {
  BudgetDto({required this.slot, required this.minutesPerDay});

  int slot;
  int minutesPerDay;
}

// ---------------------------------------------------------------------------
// Protection integrity (VowGuard)
// ---------------------------------------------------------------------------
enum IntegrityStateDto {
  active,
  scheduled,
  idle,
  notConfigured,
  awaitingAuthorization,
  degraded,
  recoveryRequired,
  unavailable,
}

/// Whether what the app can read back matches the plan.
enum ObservedStateDto { match, mismatch, unknown }

/// Whether iOS has been seen to draw a shield. The only evidence of
/// enforcement an app can have.
enum EvidenceLevelDto { seenThisWindow, seenEarlier, never, notApplicable }

enum FindingSeverityDto { info, warning, critical }

enum FindingActionDto {
  noAction,
  authorize,
  chooseApps,
  reregister,
  restore,
  reconcile,
  openSettings,
  exportDiagnostics,
}

class IntegrityFindingDto {
  IntegrityFindingDto({
    required this.code,
    required this.severity,
    required this.action,
    this.slot,
  });

  /// Stable machine readable code, e.g. `selection_empty`.
  String code;
  FindingSeverityDto severity;
  FindingActionDto action;

  /// The blocked list the finding is about, when it is about one.
  int? slot;
}

class IntegrityReportDto {
  IntegrityReportDto({
    required this.state,
    required this.intended,
    required this.observed,
    required this.evidence,
    required this.findings,
    required this.shieldsSeenCount,
    required this.missedBoundaries,
    this.lastShieldSeenAtMs,
    this.protectedSinceMs,
    this.lastExtensionRunAtMs,
  });

  IntegrityStateDto state;

  /// The plan says something should be shielded now.
  bool intended;
  ObservedStateDto observed;
  EvidenceLevelDto evidence;
  List<IntegrityFindingDto> findings;

  /// How many times iOS has asked the shield extension to draw a shield.
  int shieldsSeenCount;

  /// Schedule boundaries in a row at which the monitor extension was not
  /// seen to run.
  int missedBoundaries;
  int? lastShieldSeenAtMs;
  int? protectedSinceMs;
  int? lastExtensionRunAtMs;
}

// ---------------------------------------------------------------------------
// Policy simulator
// ---------------------------------------------------------------------------
class SimulationRequestDto {
  SimulationRequestDto({required this.dayCount, this.draftSchedules});

  int dayCount;

  /// When given, these are simulated in place of the schedules in force and
  /// pending changes are left out: a preview of an edit not yet submitted.
  List<ScheduleDto>? draftSchedules;
}

class SimulationSegmentDto {
  SimulationSegmentDto({
    required this.startMinute,
    required this.endMinute,
    required this.scheduleIds,
    required this.kinds,
    required this.slots,
  });

  int startMinute;
  int endMinute;
  List<String> scheduleIds;
  List<ScheduleKindDto> kinds;
  List<int> slots;
}

class SimulatedDayDto {
  SimulatedDayDto({
    required this.weekday,
    required this.lengthMinutes,
    required this.protectedMinutes,
    required this.segments,
    this.skippedFrom,
    this.skippedTo,
    this.repeatedFrom,
    this.repeatedTo,
  });

  /// Monday-based, 0...6.
  int weekday;
  int lengthMinutes;
  int protectedMinutes;
  List<SimulationSegmentDto> segments;

  /// Wall-clock minutes that do not happen (clocks go forward).
  int? skippedFrom;
  int? skippedTo;

  /// Wall-clock minutes that happen twice (clocks go back).
  int? repeatedFrom;
  int? repeatedTo;
}

class SimulationMarkerDto {
  SimulationMarkerDto({
    required this.changeId,
    required this.dayIndex,
    required this.minuteOfDay,
    required this.altersTimeline,
    required this.summary,
  });

  String changeId;
  int dayIndex;
  int minuteOfDay;
  bool altersTimeline;
  String summary;
}

/// A fact about the simulated policy. The sentence is composed in Dart.
class SimulationNoteDto {
  SimulationNoteDto({
    required this.code,
    this.dayIndex,
    this.minuteOfDay,
    this.endMinute,
    this.untilDayIndex,
    this.untilMinute,
    this.minutes,
    this.count,
    this.scheduleId,
    this.continuing,
    this.sameList,
    this.slot,
    this.changeId,
    this.vowId,
  });

  String code;
  int? dayIndex;
  int? minuteOfDay;
  int? endMinute;
  int? untilDayIndex;
  int? untilMinute;
  int? minutes;
  int? count;
  String? scheduleId;
  List<String>? continuing;
  bool? sameList;
  int? slot;
  String? changeId;
  String? vowId;
}

class SimulationDto {
  SimulationDto({
    required this.startOfFirstDayMs,
    required this.days,
    required this.totalProtectedMinutes,
    required this.totalMinutes,
    required this.changes,
    required this.notes,
    required this.activitiesRequired,
    required this.activityLimit,
  });

  /// Local midnight of the first simulated day.
  int startOfFirstDayMs;
  List<SimulatedDayDto> days;
  int totalProtectedMinutes;
  int totalMinutes;
  List<SimulationMarkerDto> changes;
  List<SimulationNoteDto> notes;
  int activitiesRequired;
  int activityLimit;
}

// ---------------------------------------------------------------------------
// Live protection status
// ---------------------------------------------------------------------------
enum ProtectionStateDto {
  active,
  scheduled,
  inactive,
  authorizationRequired,
  degraded,
  configurationError,
}

class ProtectionStatusDto {
  ProtectionStatusDto({
    required this.state,
    required this.activeKinds,
    required this.activeScheduleNames,
    required this.isContinuous,
    required this.issues,
    required this.conservativeHold,
    required this.shieldsVerified,
    required this.policyVersion,
    required this.strictMode,
    required this.applicationCount,
    required this.categoryCount,
    required this.webDomainCount,
    required this.pendingChangeCount,
    required this.budgetSlots,
    required this.evaluatedAtMs,
    required this.integrity,
    this.releaseAtMs,
    this.nextStartAtMs,
    this.nextScheduleName,
    this.nextKind,
  });

  ProtectionStateDto state;

  /// Protection health in full. `state` above is a coarser view of the same
  /// judgement, kept for the places that only need one word.
  IntegrityReportDto integrity;
  List<ScheduleKindDto> activeKinds;
  List<String> activeScheduleNames;

  /// Protection never ends within the coming week.
  bool isContinuous;

  /// Machine readable issue codes, e.g. `selection_empty`, `monitoring_failed`.
  List<String> issues;

  /// Shields are being held only because of clock or time-zone caution.
  bool conservativeHold;

  /// The app's own stores and registrations read back as the plan intends.
  /// This is not evidence that iOS is shielding anything.
  bool shieldsVerified;
  int policyVersion;
  bool strictMode;
  int applicationCount;
  int categoryCount;
  int webDomainCount;
  int pendingChangeCount;

  /// Lists shielded today because their daily budget was reached.
  List<int> budgetSlots;
  int evaluatedAtMs;
  int? releaseAtMs;
  int? nextStartAtMs;
  String? nextScheduleName;
  ScheduleKindDto? nextKind;
}

// ---------------------------------------------------------------------------
// Accountability PIN
// ---------------------------------------------------------------------------
class AccountabilityStatusDto {
  AccountabilityStatusDto({
    required this.isPinSet,
    required this.failedAttempts,
    required this.lockoutSeconds,
    required this.resetPending,
    required this.usesPartnerCodes,
    this.resetEffectiveAtMs,
  });

  bool isPinSet;

  /// The partner approves with codes from their authenticator app rather
  /// than a PIN typed on this iPhone.
  bool usesPartnerCodes;
  int failedAttempts;
  int lockoutSeconds;
  bool resetPending;
  int? resetEffectiveAtMs;
}

enum PinResultDto {
  success,
  invalidFormat,
  incorrect,
  lockedOut,
  notSet,
  currentPinRequired,
  failed,
  cancelled,
}

class PinOperationResultDto {
  PinOperationResultDto({
    required this.result,
    required this.lockoutSeconds,
    required this.attemptsBeforeLockout,
    this.message,
  });

  PinResultDto result;
  int lockoutSeconds;
  int attemptsBeforeLockout;
  String? message;
}

enum PartnerApprovalResultDto { approved, refused, lockedOut }

/// One time the partner's approval was asked for. No PIN, code or secret.
class PartnerApprovalDto {
  PartnerApprovalDto({required this.atMs, required this.result, required this.byCode, this.kind});

  int atMs;
  PartnerApprovalResultDto result;
  bool byCode;
  PolicyOperationKindDto? kind;
}

// ---------------------------------------------------------------------------
// Encrypted backup
// ---------------------------------------------------------------------------

enum BackupOpenOutcomeDto { opened, noFile, notABackup, cannotOpen }

/// The result of opening the backup file picked last. `contents` is set only
/// when it opened.
class BackupOpenResultDto {
  BackupOpenResultDto({required this.outcome, this.contents});

  BackupOpenOutcomeDto outcome;
  String? contents;
}

// ---------------------------------------------------------------------------
// VowKey: NFC tags and QR codes as friction
// ---------------------------------------------------------------------------
enum VowKeyKindDto { nfc, qr }

class VowKeyDto {
  VowKeyDto({required this.id, required this.name, required this.kind, required this.addedAtMs});

  String id;
  String name;
  VowKeyKindDto kind;
  int addedAtMs;
}

class VowKeyStatusDto {
  VowKeyStatusDto({
    required this.keys,
    required this.nfcAvailable,
    required this.cameraAvailable,
    this.resetDueAtMs,
  });

  /// Names and kinds only: what a tag or code holds never crosses the bridge.
  List<VowKeyDto> keys;
  bool nfcAvailable;
  bool cameraAvailable;

  /// When "I lost my VowKeys" forgets every key. `null` without a request.
  int? resetDueAtMs;
}

enum VowKeyOutcomeDto { done, cancelled, unavailable, notRecognised, rejected }

class VowKeyResultDto {
  VowKeyResultDto({required this.outcome, required this.status, this.message});

  VowKeyOutcomeDto outcome;
  VowKeyStatusDto status;
  String? message;
}

// ---------------------------------------------------------------------------
// Protection history (observed by the native engine and its extensions)
// ---------------------------------------------------------------------------
enum ProtectionEventTypeDto {
  sessionStarted,
  sessionEnded,
  shieldDismissed,
  authorizationLost,
  authorizationRestored,
  policyChanged,
  pendingApplied,
  clockSuspicious,
  configurationError,
  monitoringFailed,
}

/// A line the user approved for the shield. With [vowId], it is shown while
/// that vow's schedules are shielding.
class ShieldMessageDto {
  ShieldMessageDto({required this.text, this.vowId});

  String text;
  String? vowId;
}

/// What happened to a change to the policy.
enum ChangeEventDto { applied, scheduled, cancelled, appliedAfterWait, dropped, activated }

/// One entry in the local change history.
class ChangeRecordDto {
  ChangeRecordDto({
    required this.id,
    required this.atMs,
    required this.event,
    required this.summary,
    required this.reasons,
    required this.delaySeconds,
    this.kind,
    this.targetKey,
  });

  String id;
  int atMs;
  ChangeEventDto event;

  /// May name a schedule, a list or a vow. Never logged.
  String summary;
  List<ReductionReasonDto> reasons;
  int delaySeconds;

  /// `null` for activation.
  PolicyOperationKindDto? kind;
  String? targetKey;
}

class ProtectionEventDto {
  ProtectionEventDto({
    required this.id,
    required this.atMs,
    required this.eventType,
    this.kind,
    this.detail,
  });

  String id;
  int atMs;
  ProtectionEventTypeDto eventType;
  ScheduleKindDto? kind;
  String? detail;
}

// ---------------------------------------------------------------------------
// On-device AI (Apple Foundation Models, optional)
// ---------------------------------------------------------------------------
enum AIAvailabilityStateDto {
  available,
  disabledByUser,
  unsupportedOS,
  deviceNotEligible,
  appleIntelligenceNotEnabled,
  modelNotReady,
  unsupportedLocale,
  unavailable,
}

class AIAvailabilityDto {
  AIAvailabilityDto({required this.state, this.detail});

  AIAvailabilityStateDto state;
  String? detail;
}

class RoutineSuggestionDto {
  RoutineSuggestionDto({
    required this.success,
    required this.schedules,
    required this.notes,
    this.errorCode,
    this.message,
  });

  bool success;

  /// Already validated by deterministic native code. Never auto-activated.
  List<ScheduleDto> schedules;

  /// What the validator dropped or adjusted, for the review screen.
  List<String> notes;
  String? errorCode;
  String? message;
}

class InsightFactDto {
  InsightFactDto({required this.label, required this.value});

  String label;
  String value;
}

class InsightRequestDto {
  InsightRequestDto({required this.facts, required this.periodLabel, this.goal});

  /// The only data the model receives. Every number in the answer must come
  /// from here or the answer is discarded.
  List<InsightFactDto> facts;
  String periodLabel;
  String? goal;
}

class GeneratedTextDto {
  GeneratedTextDto({required this.success, required this.text, this.errorCode, this.message});

  bool success;
  String text;
  String? errorCode;
  String? message;
}

// ---------------------------------------------------------------------------
// LifeSync: calendars, read only
// ---------------------------------------------------------------------------
/// What iOS allows ScrollVow to do with calendars.
enum CalendarAccessDto {
  /// The user has not been asked yet.
  notDetermined,

  /// Calendar access is restricted on this device, for example by device
  /// management. The user cannot grant it.
  restricted,

  /// The user declined, or turned access off later in Settings.
  denied,

  /// ScrollVow can read events.
  fullAccess,

  /// ScrollVow could add events but not read them. LifeSync cannot use this.
  writeOnly,
}

/// A calendar on the device.
class CalendarDto {
  CalendarDto({required this.id, required this.title, required this.source});

  String id;
  String title;

  /// The account the calendar belongs to, such as "iCloud".
  String source;
}

/// One occurrence of an event. Each occurrence of a repeating event is its
/// own, with its own [key].
class CalendarEventDto {
  CalendarEventDto({
    required this.key,
    required this.calendarId,
    required this.title,
    required this.startMillis,
    required this.endMillis,
    required this.isAllDay,
    required this.isRecurring,
  });

  /// The event identifier and the occurrence's start.
  String key;
  String calendarId;
  String title;
  int startMillis;
  int endMillis;
  bool isAllDay;
  bool isRecurring;
}

// ---------------------------------------------------------------------------
// Environment and diagnostics
// ---------------------------------------------------------------------------
class EnvironmentInfoDto {
  EnvironmentInfoDto({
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

  String osVersion;
  String appVersion;
  String buildNumber;
  bool isSimulator;
  bool appGroupAvailable;

  /// Directory excluded from backup where the Flutter database lives.
  String protectedDataDirectory;
  bool diagnosticsEnabled;
  int reminderMinutes;
  bool notificationsAuthorized;
  bool aiEnabled;
}

enum DiagnosticLevelDto { debug, info, notice, warning, error }

class DiagnosticEntryDto {
  DiagnosticEntryDto({required this.level, required this.category, required this.message});

  DiagnosticLevelDto level;
  String category;
  String message;
}

// ---------------------------------------------------------------------------
// Host API (implemented in Swift by ProtectionBridge)
// ---------------------------------------------------------------------------
@HostApi()
abstract class ProtectionHostApi {
  // Authorization ------------------------------------------------------------
  @async
  AuthorizationStatusDto requestAuthorization();

  @async
  AuthorizationStatusDto getAuthorizationStatus();

  // Selection ----------------------------------------------------------------
  /// Presents Apple's FamilyActivityPicker for the blocked list in `slot`
  /// (0 is the main list). Additions apply immediately; removals follow the
  /// strict-mode policy.
  @async
  SelectionSummaryDto presentActivityPicker(int slot);

  @async
  SelectionSummaryDto getSelectionSummary(int slot);

  // Policy -------------------------------------------------------------------
  @async
  PolicySnapshotDto getPolicy();

  /// Called once at the end of onboarding, after explicit user confirmation.
  @async
  PolicyChangeResultDto activateProtection(ActivationRequestDto request);

  /// Re-registers DeviceActivity monitoring for the current policy. Idempotent.
  @async
  MonitoringReportDto registerSchedules();

  /// Applies due pending changes, re-evaluates the policy and brings the
  /// ManagedSettings stores in line with it.
  @async
  ProtectionStatusDto reconcileProtection();

  @async
  ProtectionStatusDto getProtectionStatus();

  @async
  List<PendingChangeDto> getPendingChanges();

  @async
  PolicyChangePreviewDto previewPolicyChange(PolicyChangeRequestDto request);

  @async
  PolicyChangeResultDto requestPolicyChange(PolicyChangeRequestDto request);

  /// Cancelling a pending reduction keeps protection, so it is always allowed.
  @async
  PolicySnapshotDto cancelPendingChange(String changeId);

  /// What the policy is expected to do over the coming days, computed by the
  /// same rules that enforce it. A preview, not a report: nothing here says
  /// what the device is actually doing.
  @async
  SimulationDto simulatePolicy(SimulationRequestDto request);

  // Accountability -----------------------------------------------------------
  @async
  AccountabilityStatusDto getAccountabilityStatus();

  @async
  PinOperationResultDto setAccountabilityPin(String newPin, String? currentPin);

  @async
  PinOperationResultDto verifyAccountabilityPin(String pin);

  /// Shows the partner a new secret for their authenticator app (natively;
  /// it never crosses the bridge) and switches to codes once their app's
  /// code matches. Replacing a PIN or codes needs the current one.
  @async
  PinOperationResultDto setUpPartnerCodes(String? currentPin);

  /// Every time the partner's approval was asked for, newest first.
  @async
  List<PartnerApprovalDto> getPartnerApprovals();

  // Encrypted backup ---------------------------------------------------------
  /// Seals `contents` with the passphrase (AES-256-GCM, PBKDF2) and offers
  /// the file through the share sheet. False if the passphrase is too short,
  /// sealing failed, or the user did not keep the file.
  @async
  bool exportBackup(String contents, String passphrase);

  /// Lets the user pick a backup file in Files and holds it in memory for
  /// `openBackup`. False if they cancelled or the file is too large.
  @async
  bool pickBackup();

  /// Opens the file picked last. Only reads: restoring is an activation the
  /// Flutter side asks for separately, so it goes through the usual checks.
  @async
  BackupOpenResultDto openBackup(String passphrase);

  // VowKey -------------------------------------------------------------------
  @async
  VowKeyStatusDto getVowKeyStatus();

  /// Scans a new key and registers it. Adding friction never waits.
  @async
  VowKeyResultDto registerVowKey(VowKeyKindDto kind, String name);

  /// Scans a key; a registered one counts for the next weakening change,
  /// once, within two minutes.
  @async
  VowKeyResultDto presentVowKey(VowKeyKindDto kind);

  /// Needs a key shown first, like any weakening change.
  @async
  VowKeyResultDto removeVowKey(String id);

  /// "I lost my VowKeys": every key is forgotten after 72 hours.
  @async
  VowKeyResultDto requestVowKeyReset();

  @async
  VowKeyResultDto cancelVowKeyReset();

  // History ------------------------------------------------------------------
  @async
  List<ProtectionEventDto> getProtectionEvents();

  /// The local change history, newest first. Read only: nothing on this side
  /// can add to it or remove from it.
  @async
  List<ChangeRecordDto> getChangeHistory();

  @async
  void acknowledgeProtectionEvents(List<String> eventIds);

  // On-device AI -------------------------------------------------------------
  @async
  AIAvailabilityDto getAIAvailability();

  @async
  void setAIEnabled(bool enabled);

  @async
  RoutineSuggestionDto generateRoutineSuggestion(String routineText);

  @async
  GeneratedTextDto generateLocalInsights(InsightRequestDto request);

  @async
  List<String> generateEncouragements(String goal);

  @async
  GeneratedTextDto askAssistant(String question, List<InsightFactDto> facts);

  /// Messages the user approved for display on the shield, each for any time
  /// or for one vow. No inference runs when a blocked app is opened.
  @async
  void setApprovedShieldMessages(List<ShieldMessageDto> messages);

  // LifeSync -----------------------------------------------------------------
  // Read only: ScrollVow never writes to a calendar, and nothing read here is
  // kept by the native side, logged or sent anywhere.
  @async
  CalendarAccessDto getCalendarAccess();

  @async
  CalendarAccessDto requestCalendarAccess();

  @async
  List<CalendarDto> listCalendars();

  /// Occurrences in the named calendars from `fromMillis` for `days` days
  /// (at most 14), sorted by start, at most 300. Cancelled events are left
  /// out. Empty without full access.
  @async
  List<CalendarEventDto> listCalendarEvents(List<String> calendarIds, int fromMillis, int days);

  // Environment and diagnostics -----------------------------------------------
  @async
  EnvironmentInfoDto getEnvironmentInfo();

  @async
  void setDiagnosticsEnabled(bool enabled);

  @async
  void logDiagnostic(DiagnosticEntryDto entry);

  /// Presents the native share sheet with a sanitized diagnostics file.
  /// Nothing is ever transmitted automatically.
  @async
  bool exportDiagnostics();

  /// 0 turns reminders off. Returns false when notifications are not allowed.
  @async
  bool setReminderMinutes(int minutes);

  /// Opens ScrollVow's page in the Settings app. Returns false when iOS
  /// refused to open it.
  @async
  bool openSystemSettings();
}
