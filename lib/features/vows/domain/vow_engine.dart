import '../../protection/domain/strict_policy.dart';
import 'vow_models.dart';

/// The vow lifecycle, mirrored from the native `VowEngine`.
///
/// On an iPhone the states shown are worked out natively and arrive with the
/// policy. This copy backs the simulated engine used in tests and previews,
/// and the two are held together by `test_vectors/vow_cases.json`.
abstract final class VowEngine {
  /// The state of [vow] on [today]. [pending] are the waiting changes, each
  /// as its target key and the kind of its operation.
  static VowState state(
    Vow vow,
    PolicyRules policy, {
    required int today,
    Iterable<(String targetKey, StrictOperationKind kind)> pending = const [],
  }) {
    if (vow.committedOn == null) return VowState.draft;
    if (vow.endedEarlyOn != null) return VowState.interrupted;
    final last = vow.lastDay;
    if (last != null && today > last) return VowState.completed;
    final key = 'vow:${vow.id}';
    if (pending.any((change) => change.$1 == key && change.$2 == StrictOperationKind.endVow)) {
      return VowState.recoveryPending;
    }
    final mine = {
      for (final schedule in policy.schedules)
        if (schedule.vowId == vow.id) 'schedule:${schedule.id}',
    };
    if (pending.any((change) => change.$1 == key || mine.contains(change.$1))) {
      return VowState.changePending;
    }
    if (today < vow.startDay) return VowState.scheduled;
    return VowState.active;
  }

  /// Files away the schedules of vows that can no longer shield anything.
  ///
  /// A window belongs to the day it starts and lasts at most a day, so two
  /// days after a vow's last day nothing of it can still be running. Until
  /// then its schedules stay where the evaluator sees them. Returns `null`
  /// when there is nothing to settle.
  static PolicyRules? settling(PolicyRules policy, {required int today}) {
    var schedules = policy.schedules;
    var changed = false;
    final vows = <Vow>[];
    for (final vow in policy.vows) {
      final last = vow.lastInForceDay;
      final moved = [
        for (final schedule in schedules)
          if (schedule.vowId == vow.id) schedule,
      ];
      if (vow.committedOn == null || last == null || today < last + 2 || moved.isEmpty) {
        vows.add(vow);
        continue;
      }
      vows.add(vow.copyWith(archivedSchedules: [...vow.archivedSchedules, ...moved]));
      schedules = [
        for (final schedule in schedules)
          if (schedule.vowId != vow.id) schedule,
      ];
      changed = true;
    }
    return changed ? policy.copyWith(schedules: schedules, vows: vows) : null;
  }

  /// How far into its period a vow is on [today]: day 1 is its first day.
  /// `null` before it starts. Past the end, or past an early end, the count
  /// stops.
  static int? dayNumber(Vow vow, int today) {
    if (today < vow.startDay) return null;
    final number = today - vow.startDay + 1;
    final last = vow.lastInForceDay;
    if (last == null) return number;
    final cap = last - vow.startDay + 1;
    return number < cap ? number : cap;
  }
}
