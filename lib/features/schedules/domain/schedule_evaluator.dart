import 'package:meta/meta.dart';

import '../../protection/domain/policy_rules.dart';
import '../../vows/domain/vow_models.dart';
import 'schedule_models.dart';
import 'schedule_validator.dart';
import 'week_coverage.dart';

/// What a set of schedules says about one minute of the week. Mirrors the
/// native `WeekEvaluation`, field for field.
@immutable
class WeekEvaluation {
  const WeekEvaluation({
    required this.activeKinds,
    required this.activeScheduleNames,
    required this.minutesUntilRelease,
    required this.isContinuous,
    required this.minutesUntilNextStart,
    required this.nextScheduleName,
    required this.nextKind,
  });

  static const WeekEvaluation inactive = WeekEvaluation(
    activeKinds: {},
    activeScheduleNames: [],
    minutesUntilRelease: null,
    isContinuous: false,
    minutesUntilNextStart: null,
    nextScheduleName: null,
    nextKind: null,
  );

  final Set<ScheduleKind> activeKinds;
  final List<String> activeScheduleNames;

  /// Minutes until the uninterrupted protected stretch ends.
  final int? minutesUntilRelease;

  /// Every minute of the week is covered.
  final bool isContinuous;
  final int? minutesUntilNextStart;
  final String? nextScheduleName;
  final ScheduleKind? nextKind;

  bool get isActive => activeKinds.isNotEmpty;
}

/// Pure schedule evaluation in the Dart layer.
///
/// The app never uses this to decide whether something is blocked - that is
/// the native engine's job, and the dashboard shows the native status. This
/// exists for previews (the onboarding review, the editor) and for the debug
/// bridge used in widget tests.
abstract final class ScheduleEvaluator {
  /// Monday-based minute of the week of a local date and time.
  static int minuteOfWeek(DateTime local) =>
      (local.weekday - 1) * WeekCoverage.minutesPerDay + local.hour * 60 + local.minute;

  /// The calendar day and the minute of that day a local date and time
  /// falls on.
  static (int day, int minuteOfDay) calendarPosition(DateTime local) =>
      (LocalDay.of(local), local.hour * 60 + local.minute);

  /// The moment the local wall clock reads "the current minute plus
  /// [minutes]". Building the date from components keeps it right across
  /// daylight-saving changes.
  static DateTime addWallMinutes(DateTime local, int minutes) =>
      DateTime(local.year, local.month, local.day, local.hour, local.minute + minutes);

  /// The blocked lists that should be shielded at a minute of the week, in
  /// order. Empty until protection has been activated.
  static List<int> activeSlots(
    List<FocusSchedule> schedules, {
    required bool activated,
    required int minuteOfWeek,
  }) {
    if (!activated) return const [];
    final minute = WeekCoverage.normalize(minuteOfWeek);
    final slots = <int>{};
    for (final schedule in schedules) {
      if (!schedule.isEnabled || slots.contains(schedule.listSlot)) continue;
      if (WeekCoverage.ofWindows(schedule.windows).contains(minute)) slots.add(schedule.listSlot);
    }
    return slots.toList()..sort();
  }

  /// The blocked lists that should be shielded at a minute of a calendar
  /// day, in order. A vow's schedules count only within the vow's period.
  /// For a policy without vows this is [activeSlots] at the matching minute
  /// of the week.
  static List<int> activeSlotsOn(PolicyRules policy, {required int day, required int minuteOfDay}) {
    if (!policy.activated) return const [];
    final slots = <int>{};
    for (final schedule in policy.schedules) {
      if (slots.contains(schedule.listSlot)) continue;
      if (policy.covers(schedule, day, minuteOfDay)) slots.add(schedule.listSlot);
    }
    return slots.toList()..sort();
  }

  /// The same answer as [evaluate], on a calendar day. This is what the
  /// native engine enforces with.
  ///
  /// For a policy without vows the two agree. With vows the search looks far
  /// enough ahead to see the last vow end and a week beyond it, so "until"
  /// and "next" are real dates rather than a weekly pattern.
  static WeekEvaluation evaluateOn(
    PolicyRules policy, {
    required int day,
    required int minuteOfDay,
  }) {
    if (!policy.activated) return WeekEvaluation.inactive;

    const perDay = WeekCoverage.minutesPerDay;
    final now = day * perDay + minuteOfDay;
    final activeKinds = <ScheduleKind>{};
    final activeNames = <String>[];
    for (final schedule in policy.schedules) {
      if (policy.covers(schedule, day, minuteOfDay)) {
        activeKinds.add(schedule.kind);
        activeNames.add(schedule.name);
      }
    }

    var end = now + WeekCoverage.minutesPerWeek;
    final bounded = policy.maxBoundedDay;
    if (bounded != null) {
      final last = bounded < day + PolicyLimits.horizonDays
          ? bounded
          : day + PolicyLimits.horizonDays;
      final reach = (last + 1) * perDay + WeekCoverage.minutesPerWeek;
      if (reach > end) end = reach;
    }
    final limit = now + PolicyLimits.horizonDays * perDay;
    if (end > limit) end = limit;
    // Index i is minute now + 1 + i.
    final bits = policy.calendarBits(
      policy.schedules,
      firstDay: day - 1,
      lastDay: end ~/ perDay,
      lo: now + 1,
      hi: end + 1,
    );

    if (activeKinds.isNotEmpty) {
      final index = bits.indexOf(0);
      final untilRelease = index < 0 ? null : index + 1;
      return WeekEvaluation(
        activeKinds: activeKinds,
        activeScheduleNames: activeNames,
        minutesUntilRelease: untilRelease,
        isContinuous: untilRelease == null,
        minutesUntilNextStart: null,
        nextScheduleName: null,
        nextKind: null,
      );
    }

    final index = bits.indexOf(1);
    if (index < 0) return WeekEvaluation.inactive;
    final untilStart = index + 1;
    final start = now + untilStart;
    FocusSchedule? next;
    for (final schedule in policy.schedules) {
      if (policy.covers(schedule, start ~/ perDay, start % perDay)) {
        next = schedule;
        break;
      }
    }
    return WeekEvaluation(
      activeKinds: const {},
      activeScheduleNames: const [],
      minutesUntilRelease: null,
      isContinuous: false,
      minutesUntilNextStart: untilStart,
      nextScheduleName: next?.name,
      nextKind: next?.kind,
    );
  }

  static WeekEvaluation evaluate(
    List<FocusSchedule> schedules, {
    required bool activated,
    required int minuteOfWeek,
  }) {
    if (!activated) return WeekEvaluation.inactive;

    final minute = WeekCoverage.normalize(minuteOfWeek);
    final enabled = [
      for (final schedule in schedules)
        if (schedule.isEnabled) schedule,
    ];
    final coverages = [for (final schedule in enabled) WeekCoverage.ofWindows(schedule.windows)];
    final union = WeekCoverage.ofSchedules(enabled);

    final activeKinds = <ScheduleKind>{};
    final activeNames = <String>[];
    for (var index = 0; index < enabled.length; index++) {
      if (coverages[index].contains(minute)) {
        activeKinds.add(enabled[index].kind);
        activeNames.add(enabled[index].name);
      }
    }

    if (activeKinds.isNotEmpty) {
      final untilRelease = union.minutesUntilChange(minute);
      return WeekEvaluation(
        activeKinds: activeKinds,
        activeScheduleNames: activeNames,
        minutesUntilRelease: untilRelease,
        isContinuous: untilRelease == null,
        minutesUntilNextStart: null,
        nextScheduleName: null,
        nextKind: null,
      );
    }

    final untilStart = union.minutesUntilChange(minute);
    if (untilStart == null) return WeekEvaluation.inactive;

    final startMinute = WeekCoverage.normalize(minute + untilStart);
    FocusSchedule? next;
    for (var index = 0; index < enabled.length; index++) {
      if (coverages[index].contains(startMinute)) {
        next = enabled[index];
        break;
      }
    }
    return WeekEvaluation(
      activeKinds: const {},
      activeScheduleNames: const [],
      minutesUntilRelease: null,
      isContinuous: false,
      minutesUntilNextStart: untilStart,
      nextScheduleName: next?.name,
      nextKind: next?.kind,
    );
  }
}
