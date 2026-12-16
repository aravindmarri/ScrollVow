import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../../budgets/domain/budget_models.dart';
import '../../schedules/domain/schedule_models.dart';
import '../../schedules/domain/schedule_validator.dart';
import '../../schedules/domain/week_coverage.dart';
import '../../vows/domain/vow_models.dart';
import 'policy_rules.dart';

export 'policy_rules.dart';

/// Why a change counts as weakening protection.
enum ReductionReason {
  coverageReduced,
  strictModeDisabled,
  cooldownShortened,
  removalGuardDisabled,
  selectionReduced,
  accountabilityPinRemoved,
  commitmentShortened,
  modeWeakened,
  budgetLoosened;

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
    ReductionReason.commitmentShortened => 'shortens a vow',
    ReductionReason.modeWeakened => 'makes a vow gentler',
    ReductionReason.budgetLoosened => 'raises or removes a daily limit',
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
  deleteSelectionList,
  upsertVow,
  commitVow,
  endVow,
  deleteVow,
  upsertBudget,
  deleteBudget;

  static StrictOperationKind fromName(String name) =>
      StrictOperationKind.values.firstWhere((kind) => kind.name == name);

  /// Kinds whose effect can change which minutes are shielded.
  bool get changesTimetable => switch (this) {
    StrictOperationKind.upsertSchedule ||
    StrictOperationKind.deleteSchedule ||
    StrictOperationKind.upsertVow ||
    StrictOperationKind.commitVow ||
    StrictOperationKind.endVow ||
    StrictOperationKind.deleteVow => true,
    _ => false,
  };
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
    this.vow,
    this.vowId,
    this.budget,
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
    vow: json['vow'] == null
        ? null
        : Vow.fromJson((json['vow']! as Map<Object?, Object?>).cast<String, Object?>()),
    vowId: json['vowId'] as String?,
    budget: json['budget'] == null
        ? null
        : UsageBudget.fromJson((json['budget']! as Map<Object?, Object?>).cast<String, Object?>()),
  );

  final StrictOperationKind kind;
  final FocusSchedule? schedule;
  final String? scheduleId;
  final bool? boolValue;

  /// For the selection and list operations: the slot of the blocked list.
  final int? intValue;

  /// For `upsertSelectionList`: the name of the list.
  final String? stringValue;

  /// For `upsertVow`: the vow as the user wants it.
  final Vow? vow;

  /// For `commitVow`, `endVow` and `deleteVow`: which vow.
  final String? vowId;

  /// For `upsertBudget`: the budget. `deleteBudget` names the list in
  /// [intValue].
  final UsageBudget? budget;

  /// The list a budget operation is about.
  int? get budgetSlot => budget?.slot ?? intValue;

  /// The list a selection operation is about. Meaningless for other kinds.
  int get listSlot => intValue ?? SelectionList.mainSlot;

  /// The vow a vow operation is about.
  String? get targetVowId => kind == StrictOperationKind.upsertVow ? vow?.id : vowId;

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
    StrictOperationKind.upsertVow ||
    StrictOperationKind.commitVow ||
    StrictOperationKind.endVow ||
    StrictOperationKind.deleteVow => 'vow:${targetVowId ?? ''}',
    StrictOperationKind.upsertBudget ||
    StrictOperationKind.deleteBudget => 'budget:${budgetSlot ?? ''}',
  };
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

  /// Protected minutes the change would remove in a week. With vows, the
  /// minutes removed in the coming seven days; a change can weaken a vow
  /// beyond them and still be a reduction, which its reasons say.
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
///  3. A change that reduces protection waits for the longest cooldown among
///     the owners whose protection it weakens: the policy's own (strict mode
///     and its change delay) for schedules outside any vow, and each vow's
///     own mode and cooldown for that vow. Nothing skips the wait.
///  4. Forgotten-PIN recovery always waits at least 72 hours once protection
///     is active, and at least as long as any vow still in force.
///
/// [today] is the calendar day (a [LocalDay] number) the change is made on.
/// Only the vow rules read it.
abstract final class StrictPolicy {
  /// The policy that results from [operation]. Throws
  /// [ScheduleValidationException] when the request or its result is invalid.
  static PolicyRules applying(StrictOperation operation, PolicyRules policy, {required int today}) {
    var next = policy;
    switch (operation.kind) {
      case StrictOperationKind.upsertSchedule:
        final proposed = operation.schedule;
        if (proposed == null) throw _missingPayload;
        // The main list is written as "no slot", and the policy's own rules
        // as "no vow".
        final schedule = proposed
            .copyWith(name: proposed.name.trim())
            .onList(proposed.selectionSlot)
            .inVow(proposed.vowId);
        ScheduleValidator.validateSchedule(schedule);
        final vowId = schedule.vowId;
        final owner = vowId == null ? null : policy.vowWithId(vowId);
        if (owner != null && owner.isFinished(today)) throw _vowFinished;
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
        // A paused schedule counts: it could be switched back on. So does a
        // daily budget.
        if (policy.schedules.any((schedule) => schedule.listSlot == slot) ||
            policy.budgetFor(slot) != null) {
          throw const ScheduleValidationException(
            'list_in_use',
            'A schedule or a daily limit still uses this list. Move the schedule, or remove the '
                'limit, first.',
          );
        }
        next = policy.copyWith(
          selectionLists: [
            for (final list in policy.selectionLists)
              if (list.slot != slot) list,
          ],
        );
      case StrictOperationKind.upsertVow:
        final proposed = operation.vow;
        if (proposed == null) throw _missingPayload;
        final vow = proposed.copyWith(
          name: proposed.name.trim(),
          motivation: proposed.motivation.trim(),
        );
        final index = policy.vows.indexWhere((existing) => existing.id == vow.id);
        if (index < 0) {
          // A new vow is always a draft. Making it, ending it and settling it
          // happen through their own operations, never through an edit.
          next = policy.copyWith(
            vows: [
              ...policy.vows,
              vow.copyWith(committedOn: null, endedEarlyOn: null, archivedSchedules: const []),
            ],
          );
        } else {
          final existing = policy.vows[index];
          if (existing.isFinished(today)) throw _vowFinished;
          if (existing.committedOn != null) {
            final movesStart = vow.startDay != existing.startDay;
            if (movesStart && vow.startDay < today) throw _vowStartInPast;
            if (movesStart && vow.startDay > today + PolicyLimits.maxVowLeadDays) {
              throw _vowStartTooFar;
            }
            final last = vow.lastDay;
            if (last != null && last != existing.lastDay && last < today) {
              throw const ScheduleValidationException(
                'vow_end_in_past',
                'A vow cannot end on a day that has passed. To stop it now, end it early.',
              );
            }
          }
          final vows = [...policy.vows];
          vows[index] = existing.copyWith(
            name: vow.name,
            motivation: vow.motivation,
            mode: vow.mode,
            startDay: vow.startDay,
            lastDay: vow.lastDay,
            cooldownMinutes: vow.cooldownMinutes,
          );
          next = policy.copyWith(vows: vows);
        }
      case StrictOperationKind.commitVow:
        final index = _vowIndex(operation, policy);
        final vow = policy.vows[index];
        if (vow.committedOn != null) {
          throw const ScheduleValidationException(
            'vow_not_draft',
            'This vow has already been made.',
          );
        }
        if (!policy.schedules.any((schedule) => schedule.isEnabled && schedule.vowId == vow.id)) {
          throw const ScheduleValidationException(
            'vow_has_no_schedules',
            'Add at least one schedule that is switched on before making the vow.',
          );
        }
        if (vow.startDay < today) throw _vowStartInPast;
        if (vow.startDay > today + PolicyLimits.maxVowLeadDays) throw _vowStartTooFar;
        next = policy.copyWith(
          vows: _replacing(policy.vows, index, vow.copyWith(committedOn: today)),
        );
      case StrictOperationKind.endVow:
        final index = _vowIndex(operation, policy);
        final vow = policy.vows[index];
        if (vow.committedOn == null) {
          throw const ScheduleValidationException(
            'vow_not_committed',
            'This vow is still a draft. Delete it instead.',
          );
        }
        if (vow.isFinished(today)) throw _vowFinished;
        next = policy.copyWith(
          vows: _replacing(policy.vows, index, vow.copyWith(endedEarlyOn: today)),
        );
      case StrictOperationKind.deleteVow:
        final index = _vowIndex(operation, policy);
        final vow = policy.vows[index];
        if (vow.committedOn != null && !vow.isFinished(today)) {
          throw const ScheduleValidationException(
            'vow_in_force',
            'This vow is still in force. End it early first; it is deleted once it has finished.',
          );
        }
        next = policy.copyWith(
          vows: [
            for (final other in policy.vows)
              if (other.id != vow.id) other,
          ],
          schedules: [
            for (final schedule in policy.schedules)
              if (schedule.vowId != vow.id) schedule,
          ],
        );
      case StrictOperationKind.upsertBudget:
        final budget = operation.budget;
        if (budget == null) throw _missingPayload;
        final exists = policy.budgetFor(budget.slot) != null;
        next = policy.copyWith(
          budgets: exists
              ? [
                  for (final existing in policy.budgets)
                    existing.slot == budget.slot ? budget : existing,
                ]
              : [...policy.budgets, budget],
        );
      case StrictOperationKind.deleteBudget:
        final slot = operation.intValue;
        if (slot == null) throw _missingPayload;
        if (policy.budgetFor(slot) == null) {
          throw const ScheduleValidationException(
            'budget_not_found',
            'That list has no daily limit.',
          );
        }
        next = policy.copyWith(
          budgets: [
            for (final budget in policy.budgets)
              if (budget.slot != slot) budget,
          ],
        );
    }
    ScheduleValidator.validatePolicy(
      next.schedules,
      cooldownMinutes: next.cooldownMinutes,
      lists: next.selectionLists,
      vows: next.vows,
      budgets: next.budgets,
    );
    return next;
  }

  static int _vowIndex(StrictOperation operation, PolicyRules policy) {
    final identifier = operation.vowId;
    if (identifier == null) throw _missingPayload;
    final index = policy.vows.indexWhere((vow) => vow.id == identifier);
    if (index < 0) {
      throw const ScheduleValidationException('vow_not_found', 'That vow no longer exists.');
    }
    return index;
  }

  static List<Vow> _replacing(List<Vow> vows, int index, Vow vow) => [
    for (final (position, existing) in vows.indexed) position == index ? vow : existing,
  ];

  // --- Owners ---------------------------------------------------------------

  /// Minutes a change must wait if it weakens what [owner] protects: the
  /// policy's own schedules (owner "") or a vow.
  static int cooldownMinutesOf(String owner, PolicyRules policy) {
    if (owner.isEmpty) return policy.strictMode ? policy.cooldownMinutes : 0;
    final vow = policy.vowWithId(owner);
    if (vow == null || vow.committedOn == null || vow.mode == VowMode.mindful) return 0;
    return vow.cooldownMinutes;
  }

  /// Vows that are made and have days still to come.
  static List<Vow> liveVows(PolicyRules policy, int today) => [
    for (final vow in policy.vows)
      if (vow.committedOn != null && !vow.isFinished(today)) vow,
  ];

  /// Cooldowns that a change to something every vow relies on must honour:
  /// the removal guard and the accountability PIN.
  static List<int> sharedCooldowns(PolicyRules policy, int today) => [
    cooldownMinutesOf('', policy),
    for (final vow in liveVows(policy, today)) cooldownMinutesOf(vow.id, policy),
  ];

  /// The vow's days from today on, as (first, last); last `null` is open-ended.
  static (int, int?) _remainingPeriod(Vow vow, int today) {
    var last = vow.lastDay;
    final ended = vow.endedEarlyOn;
    if (ended != null && (last == null || ended - 1 < last)) last = ended - 1;
    return (vow.startDay > today ? vow.startDay : today, last);
  }

  /// Whether a day the vow covered, today or later, is no longer covered.
  static bool periodShortened(Vow before, Vow after, int today) {
    final (wasFirst, wasLast) = _remainingPeriod(before, today);
    if (wasLast != null && wasLast < wasFirst) return false;
    final (nowFirst, nowLast) = _remainingPeriod(after, today);
    if (nowFirst > wasFirst) return true;
    return nowLast != null && (wasLast == null || nowLast < wasLast);
  }

  /// Protection that [before] gives and [after] does not, by owner: the
  /// policy's own schedules (owner "") and each vow.
  ///
  /// Protection is a set of (minute, list) pairs on the calendar, from the
  /// start of today until a week after the last vow ends. A pair an owner
  /// protected stays protected if [after] covers that minute with the same
  /// list, or one [supersets] says contains it, through the same owner or
  /// one whose changes wait at least as long. Without that last condition a
  /// schedule could move from a strict vow into a gentle one, keep every
  /// minute, and let the next change through at once.
  ///
  /// Returns the removed pairs for each owner that lost any, and the number
  /// of minutes, on any list, removed in the coming seven days.
  static ({Map<String, int> owners, int minutesThisWeek}) removedByOwner(
    PolicyRules before,
    PolicyRules after, {
    required List<List<int>> supersets,
    required int today,
  }) {
    bool contains(int larger, int smaller) =>
        larger == smaller ||
        supersets.any((pair) => pair.length == 2 && pair[0] == smaller && pair[1] == larger);

    var lastDay = today;
    for (final bounded in [before.maxBoundedDay, after.maxBoundedDay]) {
      if (bounded != null && bounded > lastDay) lastDay = bounded;
    }
    lastDay += 7;
    if (lastDay > today + PolicyLimits.horizonDays) lastDay = today + PolicyLimits.horizonDays;
    const perDay = WeekCoverage.minutesPerDay;
    final lo = today * perDay;
    final hi = (lastDay + 1) * perDay;
    final span = hi - lo;

    Uint8List bitsOf(PolicyRules policy, (int, String) source) => policy.calendarBits(
      policy.schedules.where(
        (schedule) => schedule.listSlot == source.$1 && schedule.owner == source.$2,
      ),
      firstDay: today - 1,
      lastDay: lastDay,
      lo: lo,
      hi: hi,
    );

    final afterBits = {
      for (final source in {
        for (final schedule in after.schedules) (schedule.listSlot, schedule.owner),
      })
        source: bitsOf(after, source),
    };

    final owners = <String, int>{};
    final week = Uint8List(7 * perDay);
    for (final source in {
      for (final schedule in before.schedules) (schedule.listSlot, schedule.owner),
    }) {
      final (slot, owner) = source;
      final required = cooldownMinutesOf(owner, before);
      final still = Uint8List(span);
      for (final MapEntry(key: (otherSlot, otherOwner), value: bits) in afterBits.entries) {
        if (!contains(otherSlot, slot)) continue;
        if (otherOwner != owner && cooldownMinutesOf(otherOwner, after) < required) continue;
        for (var index = 0; index < span; index++) {
          if (bits[index] == 1) still[index] = 1;
        }
      }
      final was = bitsOf(before, source);
      var count = 0;
      for (var index = 0; index < span; index++) {
        if (was[index] == 1 && still[index] == 0) {
          count++;
          if (index < week.length) week[index] = 1;
        }
      }
      if (count > 0) owners[owner] = (owners[owner] ?? 0) + count;
    }
    var minutesThisWeek = 0;
    for (final minute in week) {
      minutesThisWeek += minute;
    }
    return (owners: owners, minutesThisWeek: minutesThisWeek);
  }

  // --- Assessing ------------------------------------------------------------

  /// Classifies a change without applying it.
  ///
  /// [selectionReduces] says, for a selection change, whether items are being
  /// taken off the list. [listSupersets] says which blocked lists are known
  /// to contain which, as `[smaller, larger]` pairs. Both are facts about the
  /// opaque tokens, which only the native side can look at.
  static ChangeAssessment assess(
    StrictOperation operation,
    PolicyRules policy, {
    required int today,
    bool selectionReduces = false,
    List<List<int>> listSupersets = const [],
  }) {
    final next = applying(operation, policy, today: today);
    final reasons = <ReductionReason>[];
    final cooldowns = <int>[];
    var removedMinutes = 0;

    switch (operation.kind) {
      case StrictOperationKind.upsertSchedule:
      case StrictOperationKind.deleteSchedule:
      case StrictOperationKind.upsertVow:
      case StrictOperationKind.commitVow:
      case StrictOperationKind.endVow:
      case StrictOperationKind.deleteVow:
        if (policy.vows.isEmpty && next.vows.isEmpty) {
          // Without vows protection is the same every week, and this is the
          // comparison the app has always made. Protection is a set of
          // (minute, list) pairs: comparing minutes alone would let a
          // schedule with a short list stand in for one with a long list.
          removedMinutes = WeekCoverage.minutesRemoved(
            policy.schedules,
            next.schedules,
            supersets: listSupersets,
          );
          if (removedMinutes > 0) {
            reasons.add(ReductionReason.coverageReduced);
            cooldowns.add(cooldownMinutesOf('', policy));
          }
        } else {
          final removal = removedByOwner(policy, next, supersets: listSupersets, today: today);
          removedMinutes = removal.minutesThisWeek;
          if (removal.owners.isNotEmpty) {
            reasons.add(ReductionReason.coverageReduced);
            cooldowns.addAll(removal.owners.keys.map((owner) => cooldownMinutesOf(owner, policy)));
          }
        }
        final identifier = operation.targetVowId;
        final reshapesVow =
            operation.kind == StrictOperationKind.upsertVow ||
            operation.kind == StrictOperationKind.endVow;
        final before = reshapesVow && identifier != null ? policy.vowWithId(identifier) : null;
        final after = before == null ? null : next.vowWithId(before.id);
        if (before != null && before.committedOn != null && after != null) {
          final structural = [
            if (periodShortened(before, after, today)) ReductionReason.commitmentShortened,
            if (after.mode.index < before.mode.index) ReductionReason.modeWeakened,
            if (after.cooldownMinutes < before.cooldownMinutes) ReductionReason.cooldownShortened,
          ];
          if (structural.isNotEmpty) {
            reasons.addAll(structural);
            cooldowns.add(cooldownMinutesOf(before.id, policy));
          }
        }
      case StrictOperationKind.setStrictMode:
        if (policy.strictMode && !next.strictMode) {
          reasons.add(ReductionReason.strictModeDisabled);
          cooldowns.add(cooldownMinutesOf('', policy));
        }
      case StrictOperationKind.setCooldownMinutes:
        if (next.cooldownMinutes < policy.cooldownMinutes) {
          reasons.add(ReductionReason.cooldownShortened);
          cooldowns.add(cooldownMinutesOf('', policy));
        }
      case StrictOperationKind.setDenyAppRemoval:
        if (policy.denyAppRemoval && !next.denyAppRemoval) {
          reasons.add(ReductionReason.removalGuardDisabled);
          cooldowns.addAll(sharedCooldowns(policy, today));
        }
      case StrictOperationKind.replaceSelection:
        // Taking items off a list only weakens anything if a schedule that
        // still has days to come uses the list.
        final users = {
          for (final schedule in policy.liveSchedules)
            if (schedule.listSlot == operation.listSlot &&
                (schedule.vowId == null ||
                    !(policy.vowWithId(schedule.owner)?.isFinished(today) ?? true)))
              schedule.owner,
        };
        if (policy.budgetFor(operation.listSlot) != null) {
          // A budget limits everything on its list; taking items off the
          // list frees them from it.
          users.add('');
        }
        if (selectionReduces && users.isNotEmpty) {
          reasons.add(ReductionReason.selectionReduced);
          cooldowns.addAll(users.map((owner) => cooldownMinutesOf(owner, policy)));
        }
      case StrictOperationKind.removeAccountabilityPin:
        reasons.add(ReductionReason.accountabilityPinRemoved);
        cooldowns.addAll(sharedCooldowns(policy, today));
      case StrictOperationKind.upsertSelectionList:
      case StrictOperationKind.deleteSelectionList:
        // Naming a list shields nothing, and a list can only be deleted when
        // no schedule uses it.
        break;
      case StrictOperationKind.upsertBudget:
        // A new or lower budget only adds shielding.
        final budget = operation.budget!;
        final before = policy.budgetFor(budget.slot);
        if (before != null && budget.minutesPerDay > before.minutesPerDay) {
          reasons.add(ReductionReason.budgetLoosened);
          cooldowns.add(cooldownMinutesOf('', policy));
        }
      case StrictOperationKind.deleteBudget:
        reasons.add(ReductionReason.budgetLoosened);
        cooldowns.add(cooldownMinutesOf('', policy));
    }

    return ChangeAssessment(
      reasons: reasons,
      removedMinutesPerWeek: removedMinutes,
      delaySeconds: delaySeconds(operation, reasons, cooldowns, policy, today: today),
    );
  }

  static int delaySeconds(
    StrictOperation operation,
    List<ReductionReason> reasons,
    List<int> cooldowns,
    PolicyRules policy, {
    required int today,
  }) {
    if (!policy.activated) return 0;
    if (operation.isPinRecovery) {
      var minutes = policy.cooldownMinutes > PolicyLimits.pinRecoveryMinimumMinutes
          ? policy.cooldownMinutes
          : PolicyLimits.pinRecoveryMinimumMinutes;
      for (final vow in liveVows(policy, today)) {
        final cooldown = cooldownMinutesOf(vow.id, policy);
        if (cooldown > minutes) minutes = cooldown;
      }
      return minutes * 60;
    }
    if (reasons.isEmpty) return 0;
    var longest = 0;
    for (final cooldown in cooldowns) {
      if (cooldown > longest) longest = cooldown;
    }
    return longest * 60;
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

  static const ScheduleValidationException _vowFinished = ScheduleValidationException(
    'vow_finished',
    'This vow has finished and can no longer be changed.',
  );

  static const ScheduleValidationException _vowStartInPast = ScheduleValidationException(
    'vow_start_in_past',
    'A vow cannot start on a day that has passed. Choose today or a later day.',
  );

  static const ScheduleValidationException _vowStartTooFar = ScheduleValidationException(
    'vow_start_too_far',
    'A vow can start at most ${PolicyLimits.maxVowLeadDays} days from today.',
  );
}
