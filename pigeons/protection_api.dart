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
}

class SelectionSummaryDto {
  SelectionSummaryDto({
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
  });

  String id;
  String name;
  ScheduleKindDto kind;
  bool isEnabled;
  List<ScheduleWindowDto> windows;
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
  commitSelectionDraft,

  /// Remove the accountability PIN (requires the current PIN).
  removeAccountabilityPin,

  /// Forgotten-PIN recovery: no PIN needed, always delayed.
  resetAccountabilityPin,
}

enum ReductionReasonDto {
  coverageReduced,
  strictModeDisabled,
  cooldownShortened,
  removalGuardDisabled,
  selectionReduced,
  accountabilityPinRemoved,
}

class PolicyChangeRequestDto {
  PolicyChangeRequestDto({
    required this.kind,
    this.schedule,
    this.scheduleId,
    this.boolValue,
    this.intValue,
    this.accountabilityPin,
  });

  PolicyOperationKindDto kind;
  ScheduleDto? schedule;
  String? scheduleId;
  bool? boolValue;
  int? intValue;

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
  MonitoringFailureDto({
    required this.activityName,
    required this.code,
    required this.message,
  });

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
  });

  List<ScheduleDto> schedules;
  bool strictMode;
  int cooldownMinutes;
  bool denyAppRemoval;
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
    required this.evaluatedAtMs,
    this.releaseAtMs,
    this.nextStartAtMs,
    this.nextScheduleName,
    this.nextKind,
  });

  ProtectionStateDto state;
  List<ScheduleKindDto> activeKinds;
  List<String> activeScheduleNames;

  /// Protection never ends within the coming week.
  bool isContinuous;

  /// Machine readable issue codes, e.g. `selection_empty`, `monitoring_failed`.
  List<String> issues;

  /// Shields are being held only because of clock or time-zone caution.
  bool conservativeHold;

  /// The ManagedSettings stores were read back and match what we expect.
  bool shieldsVerified;
  int policyVersion;
  bool strictMode;
  int applicationCount;
  int categoryCount;
  int webDomainCount;
  int pendingChangeCount;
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
    this.resetEffectiveAtMs,
  });

  bool isPinSet;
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
  /// Presents Apple's FamilyActivityPicker. Additions apply immediately;
  /// removals follow the strict-mode policy.
  @async
  SelectionSummaryDto presentActivityPicker();

  @async
  SelectionSummaryDto getSelectionSummary();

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

  // Accountability -----------------------------------------------------------
  @async
  AccountabilityStatusDto getAccountabilityStatus();

  @async
  PinOperationResultDto setAccountabilityPin(String newPin, String? currentPin);

  @async
  PinOperationResultDto verifyAccountabilityPin(String pin);

  // History ------------------------------------------------------------------
  @async
  List<ProtectionEventDto> getProtectionEvents();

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

  /// Messages the user approved for display on the shield. No inference runs
  /// when a blocked app is opened.
  @async
  void setApprovedShieldMessages(List<String> messages);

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
}
