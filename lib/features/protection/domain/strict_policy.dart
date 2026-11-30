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
  removeAccountabilityPin,
  upsertSelectionList,
  deleteSelectionList;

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
    this.stringValue,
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
    stringValue: json['stringValue'] as String?,
  );

  final StrictOperationKind kind;
  final FocusSchedule? schedule;
  final String? scheduleId;
  final bool? boolValue;

  /// For the selection and list operations: the slot of the blocked list.
  final int? intValue;

  /// For `upsertSelectionList`: the name of the list.
  final String? stringValue;

  /// The list a selection operation is about. Meaningless for other kinds.
  int get listSlot => intValue ?? SelectionList.mainSlot;

  /// The blocked list a waiting change refers to, if it refers to one.
  int? get referencedSlot => switch (kind) {
    StrictOperationKind.replaceSelection => listSlot,
    StrictOperationKind.upsertSchedule => schedule?.listSlot,
    _ => null,
  };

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
    // The main list keeps the key it had before lists existed.
    StrictOperationKind.replaceSelection =>
      listSlot == SelectionList.mainSlot ? 'selection' : 'selection:$listSlot',
    StrictOperationKind.removeAccountabilityPin => 'accountabilityPin',
    StrictOperationKind.upsertSelectionList ||
    StrictOperationKind.deleteSelectionList => intValue == null ? 'list:new' : 'list:$intValue',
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
    this.selectionLists = const [],
    this.mainItemCount = 0,
  });

  factory PolicyRules.fromJson(Map<String, Object?> json) {
    final mainCounts = (json['selectionCounts'] as Map<Object?, Object?>?)?.cast<String, Object?>();
    var mainItems = 0;
    for (final count in mainCounts?.values ?? const <Object?>[]) {
      mainItems += count! as int;
    }
    return PolicyRules(
      activated: json['activated']! as bool,
      strictMode: json['strictMode']! as bool,
      cooldownMinutes: json['cooldownMinutes']! as int,
      denyAppRemoval: json['denyAppRemoval']! as bool,
      schedules: [
        for (final schedule in json['schedules']! as List<Object?>)
          FocusSchedule.fromJson((schedule! as Map<Object?, Object?>).cast<String, Object?>()),
      ],
      selectionLists: [
        for (final list in (json['selectionLists'] as List<Object?>?) ?? const <Object?>[])
          SelectionList.fromJson((list! as Map<Object?, Object?>).cast<String, Object?>()),
      ],
      mainItemCount: mainItems,
    );
  }

  final bool activated;
  final bool strictMode;
  final int cooldownMinutes;
  final bool denyAppRemoval;
  final List<FocusSchedule> schedules;

  /// The custom blocked lists. The main list is not among them.
  final List<SelectionList> selectionLists;

  /// Items in the main list. Only the simulator reads this.
  final int mainItemCount;

  bool hasList(int slot) =>
      slot == SelectionList.mainSlot || selectionLists.any((list) => list.slot == slot);

  /// Number of items in a list. Zero for a slot that holds no list.
  int itemCount(int slot) {
    if (slot == SelectionList.mainSlot) return mainItemCount;
    for (final list in selectionLists) {
      if (list.slot == slot) return list.itemCount;
    }
    return 0;
  }

  /// "Main list", or the name given to a custom list.
  String listName(int slot) {
    if (slot == SelectionList.mainSlot) return SelectionList.mainName;
    for (final list in selectionLists) {
      if (list.slot == slot) return list.name;
    }
    return 'List $slot';
  }

  PolicyRules copyWith({
    bool? activated,
    bool? strictMode,
    int? cooldownMinutes,
    bool? denyAppRemoval,
    List<FocusSchedule>? schedules,
    List<SelectionList>? selectionLists,
  }) => PolicyRules(
    activated: activated ?? this.activated,
    strictMode: strictMode ?? this.strictMode,
    cooldownMinutes: cooldownMinutes ?? this.cooldownMinutes,
    denyAppRemoval: denyAppRemoval ?? this.denyAppRemoval,
    schedules: schedules ?? this.schedules,
    selectionLists: selectionLists ?? this.selectionLists,
    mainItemCount: mainItemCount,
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
        // The main list is written as "no slot".
        final schedule = proposed
            .copyWith(name: proposed.name.trim())
            .onList(proposed.selectionSlot);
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
        // The effect lives in the native token store. Here only the list has
        // to exist.
        if (!policy.hasList(operation.listSlot)) throw _unknownList;
      case StrictOperationKind.removeAccountabilityPin:
        // The effect lives in the Keychain.
        break;
      case StrictOperationKind.upsertSelectionList:
        final rawName = operation.stringValue;
        if (rawName == null) throw _missingPayload;
        final name = rawName.trim();
        final slot = operation.intValue;
        if (slot == null) {
          // A new list takes the lowest free slot.
          final used = {for (final list in policy.selectionLists) list.slot};
          int? free;
          for (var candidate = 1; candidate <= PolicyLimits.maxCustomLists; candidate++) {
            if (!used.contains(candidate)) {
              free = candidate;
              break;
            }
          }
          if (free == null) throw _tooManyLists;
          next = policy.copyWith(
            selectionLists: [
              ...policy.selectionLists,
              SelectionList(slot: free, name: name),
            ],
          );
        } else {
          if (!policy.selectionLists.any((list) => list.slot == slot)) throw _unknownList;
          next = policy.copyWith(
            selectionLists: [
              for (final list in policy.selectionLists)
                list.slot == slot ? list.copyWith(name: name) : list,
            ],
          );
        }
      case StrictOperationKind.deleteSelectionList:
        final slot = operation.intValue;
        if (slot == null) throw _missingPayload;
        if (!policy.selectionLists.any((list) => list.slot == slot)) throw _unknownList;
        // A paused schedule counts: it could be switched back on.
        if (policy.schedules.any((schedule) => schedule.listSlot == slot)) {
          throw const ScheduleValidationException(
            'list_in_use',
            'A schedule still uses this list. Move the schedule to another list first.',
          );
        }
        next = policy.copyWith(
          selectionLists: [
            for (final list in policy.selectionLists)
              if (list.slot != slot) list,
          ],
        );
    }
    ScheduleValidator.validatePolicy(
      next.schedules,
      cooldownMinutes: next.cooldownMinutes,
      lists: next.selectionLists,
    );
    return next;
  }

  /// Classifies a change without applying it.
  ///
  /// [selectionReduces] says, for a selection change, whether items are being
  /// taken off the list. [listSupersets] says which blocked lists are known
  /// to contain which, as `[smaller, larger]` pairs. Both are facts about the
  /// opaque tokens, which only the native side can look at.
  static ChangeAssessment assess(
    StrictOperation operation,
    PolicyRules policy, {
    bool selectionReduces = false,
    List<List<int>> listSupersets = const [],
  }) {
    final next = applying(operation, policy);
    final reasons = <ReductionReason>[];
    var removedMinutes = 0;

    switch (operation.kind) {
      case StrictOperationKind.upsertSchedule:
      case StrictOperationKind.deleteSchedule:
        // Protection is a set of (minute, list) pairs. Comparing minutes
        // alone would let a schedule with a short list stand in for one with
        // a long list.
        removedMinutes = WeekCoverage.minutesRemoved(
          policy.schedules,
          next.schedules,
          supersets: listSupersets,
        );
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
        // Taking items off a list only weakens anything if a schedule that is
        // switched on uses the list.
        if (selectionReduces &&
            WeekCoverage.slotsInUse(policy.schedules).contains(operation.listSlot)) {
          reasons.add(ReductionReason.selectionReduced);
        }
      case StrictOperationKind.removeAccountabilityPin:
        reasons.add(ReductionReason.accountabilityPinRemoved);
      case StrictOperationKind.upsertSelectionList:
      case StrictOperationKind.deleteSelectionList:
        // Naming a list shields nothing, and a list can only be deleted when
        // no schedule uses it.
        break;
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

  static const ScheduleValidationException _unknownList = ScheduleValidationException(
    'unknown_selection_list',
    'That blocked list no longer exists.',
  );

  static const ScheduleValidationException _tooManyLists = ScheduleValidationException(
    'too_many_lists',
    'You can have at most ${PolicyLimits.maxCustomLists} blocked lists besides the main one.',
  );
}
