import 'package:meta/meta.dart';

import '../../schedules/domain/schedule_models.dart';
import '../../schedules/domain/schedule_validator.dart';
import '../../schedules/domain/week_coverage.dart';

/// Why a change counts as weakening protection.
enum ReductionReason {
  coverageReduced,
  strictModeDisabled,
  cooldownShortened,
  removalGuardDisabled,
  selectionReduced,
  accountabilityPinRemoved;

  static ReductionReason fromName(String name) =>
      ReductionReason.values.firstWhere((reason) => reason.name == name);

  /// A sentence fragment for "This change waits because it ...".
  String get explanation => switch (this) {
    ReductionReason.coverageReduced => 'removes protected time',
    ReductionReason.strictModeDisabled => 'turns off strict mode',
    ReductionReason.cooldownShortened => 'shortens the change delay',
    ReductionReason.removalGuardDisabled => 'allows app removal during protected hours',
    ReductionReason.selectionReduced => 'removes items from the blocked list',
    ReductionReason.accountabilityPinRemoved => 'removes the accountability PIN',
  };
}

/// The operations the strict-mode rules are defined over. These are the same
/// kinds as the native `PolicyOperation.Kind`.
enum StrictOperationKind {
  upsertSchedule,
  deleteSchedule,
  setStrictMode,
  setCooldownMinutes,
  setDenyAppRemoval,
  replaceSelection,
  removeAccountabilityPin;

  static StrictOperationKind fromName(String name) =>
      StrictOperationKind.values.firstWhere((kind) => kind.name == name);
}

@immutable
class StrictOperation {
  const StrictOperation({
    required this.kind,
    this.schedule,
    this.scheduleId,
    this.boolValue,
    this.intValue,
  });

  factory StrictOperation.fromJson(Map<String, Object?> json) => StrictOperation(
    kind: StrictOperationKind.fromName(json['kind']! as String),
    schedule: json['schedule'] == null
        ? null
        : FocusSchedule.fromJson(
            (json['schedule']! as Map<Object?, Object?>).cast<String, Object?>(),
          ),
    scheduleId: json['scheduleId'] as String?,
    boolValue: json['boolValue'] as bool?,
    intValue: json['intValue'] as int?,
  );

  final StrictOperationKind kind;
  final FocusSchedule? schedule;
  final String? scheduleId;
  final bool? boolValue;
  final int? intValue;

  /// Forgotten-PIN recovery: no PIN needed, always delayed.
  bool get isPinRecovery =>
      kind == StrictOperationKind.removeAccountabilityPin && boolValue == true;

  /// At most one change may wait per target.
  String get targetKey => switch (kind) {
    StrictOperationKind.upsertSchedule ||
    StrictOperationKind.deleteSchedule => 'schedule:${scheduleId ?? schedule?.id ?? ''}',
    StrictOperationKind.setStrictMode => 'strictMode',
    StrictOperationKind.setCooldownMinutes => 'cooldown',
    StrictOperationKind.setDenyAppRemoval => 'denyAppRemoval',
    StrictOperationKind.replaceSelection => 'selection',
    StrictOperationKind.removeAccountabilityPin => 'accountabilityPin',
  };
}

/// The part of the policy the strict-mode rules read.
@immutable
class PolicyRules {
  const PolicyRules({
    required this.activated,
    required this.strictMode,
    required this.cooldownMinutes,
    required this.denyAppRemoval,
    required this.schedules,
  });

  factory PolicyRules.fromJson(Map<String, Object?> json) => PolicyRules(
    activated: json['activated']! as bool,
    strictMode: json['strictMode']! as bool,
    cooldownMinutes: json['cooldownMinutes']! as int,
    denyAppRemoval: json['denyAppRemoval']! as bool,
    schedules: [
      for (final schedule in json['schedules']! as List<Object?>)
        FocusSchedule.fromJson((schedule! as Map<Object?, Object?>).cast<String, Object?>()),
    ],
  );

  final bool activated;
  final bool strictMode;
  final int cooldownMinutes;
  final bool denyAppRemoval;
  final List<FocusSchedule> schedules;

  PolicyRules copyWith({
    bool? activated,
    bool? strictMode,
    int? cooldownMinutes,
    bool? denyAppRemoval,
    List<FocusSchedule>? schedules,
  }) => PolicyRules(
    activated: activated ?? this.activated,
    strictMode: strictMode ?? this.strictMode,
    cooldownMinutes: cooldownMinutes ?? this.cooldownMinutes,
    denyAppRemoval: denyAppRemoval ?? this.denyAppRemoval,
    schedules: schedules ?? this.schedules,
  );
}

@immutable
class ChangeAssessment {
  const ChangeAssessment({
    required this.reasons,
    required this.removedMinutesPerWeek,
    required this.delaySeconds,
  });

  /// Empty when the change keeps or increases protection.
  final List<ReductionReason> reasons;
  final int removedMinutesPerWeek;

  /// Zero means the change applies immediately.
  final int delaySeconds;

  bool get isReduction => reasons.isNotEmpty;
  bool get willBeDelayed => delaySeconds > 0;
}

/// The strict-mode rules, mirrored from the native `StrictModeEngine`.
///
/// The native engine is the one that decides. This copy lets the UI explain a
/// change before it is submitted and backs the debug bridge used in tests; the
/// two are held together by the vectors in `test_vectors/strict_cases.json`.
///
/// The rules:
///  1. Before protection is activated every change applies immediately.
///  2. A change that keeps or increases protection applies immediately.
///  3. With strict mode on, a change that reduces protection waits for the
///     change delay. Nothing skips the wait.
///  4. Forgotten-PIN recovery always waits at least 72 hours once protection
///     is active.
abstract final class StrictPolicy {
  /// The policy that results from [operation]. Throws
  /// [ScheduleValidationException] when the request or its result is invalid.
  static PolicyRules applying(StrictOperation operation, PolicyRules policy) {
    var next = policy;
    switch (operation.kind) {
      case StrictOperationKind.upsertSchedule:
        final proposed = operation.schedule;
        if (proposed == null) throw _missingPayload;
        final schedule = proposed.copyWith(name: proposed.name.trim());
        ScheduleValidator.validateSchedule(schedule);
        final schedules = [...policy.schedules];
        final index = schedules.indexWhere((existing) => existing.id == schedule.id);
        if (index >= 0) {
          schedules[index] = schedule;
        } else {
          schedules.add(schedule);
        }
        next = policy.copyWith(schedules: schedules);
      case StrictOperationKind.deleteSchedule:
        final identifier = operation.scheduleId;
        if (identifier == null) throw _missingPayload;
        if (!policy.schedules.any((schedule) => schedule.id == identifier)) {
          throw const ScheduleValidationException(
            'schedule_not_found',
            'That schedule no longer exists.',
          );
        }
        next = policy.copyWith(
          schedules: [
            for (final schedule in policy.schedules)
              if (schedule.id != identifier) schedule,
          ],
        );
      case StrictOperationKind.setStrictMode:
        final enabled = operation.boolValue;
        if (enabled == null) throw _missingPayload;
        next = policy.copyWith(strictMode: enabled);
      case StrictOperationKind.setCooldownMinutes:
        final minutes = operation.intValue;
        if (minutes == null) throw _missingPayload;
        ScheduleValidator.validateCooldown(minutes);
        next = policy.copyWith(cooldownMinutes: minutes);
      case StrictOperationKind.setDenyAppRemoval:
        final enabled = operation.boolValue;
        if (enabled == null) throw _missingPayload;
        next = policy.copyWith(denyAppRemoval: enabled);
      case StrictOperationKind.replaceSelection:
      case StrictOperationKind.removeAccountabilityPin:
        // The effect lives outside the policy (token store, Keychain).
        break;
    }
    ScheduleValidator.validatePolicy(next.schedules, cooldownMinutes: next.cooldownMinutes);
    return next;
  }

  /// Classifies a change without applying it.
  static ChangeAssessment assess(
    StrictOperation operation,
    PolicyRules policy, {
    bool selectionReduces = false,
  }) {
    final next = applying(operation, policy);
    final reasons = <ReductionReason>[];
    var removedMinutes = 0;

    switch (operation.kind) {
      case StrictOperationKind.upsertSchedule:
      case StrictOperationKind.deleteSchedule:
        removedMinutes = WeekCoverage.ofSchedules(next.schedules)
            .minutesMissingFrom(WeekCoverage.ofSchedules(policy.schedules));
        if (removedMinutes > 0) reasons.add(ReductionReason.coverageReduced);
      case StrictOperationKind.setStrictMode:
        if (policy.strictMode && !next.strictMode) reasons.add(ReductionReason.strictModeDisabled);
      case StrictOperationKind.setCooldownMinutes:
        if (next.cooldownMinutes < policy.cooldownMinutes) {
          reasons.add(ReductionReason.cooldownShortened);
        }
      case StrictOperationKind.setDenyAppRemoval:
        if (policy.denyAppRemoval && !next.denyAppRemoval) {
          reasons.add(ReductionReason.removalGuardDisabled);
        }
      case StrictOperationKind.replaceSelection:
        if (selectionReduces) reasons.add(ReductionReason.selectionReduced);
      case StrictOperationKind.removeAccountabilityPin:
        reasons.add(ReductionReason.accountabilityPinRemoved);
    }

    return ChangeAssessment(
      reasons: reasons,
      removedMinutesPerWeek: removedMinutes,
      delaySeconds: delaySeconds(operation, reasons, policy),
    );
  }

  static int delaySeconds(
    StrictOperation operation,
    List<ReductionReason> reasons,
    PolicyRules policy,
  ) {
    if (!policy.activated) return 0;
    if (operation.isPinRecovery) {
      final minutes = policy.cooldownMinutes > PolicyLimits.pinRecoveryMinimumMinutes
          ? policy.cooldownMinutes
          : PolicyLimits.pinRecoveryMinimumMinutes;
      return minutes * 60;
    }
    if (reasons.isEmpty || !policy.strictMode) return 0;
    return policy.cooldownMinutes * 60;
  }

  static const ScheduleValidationException _missingPayload = ScheduleValidationException(
    'missing_payload',
    'The request is missing required information.',
  );
}
