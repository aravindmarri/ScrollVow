import 'package:meta/meta.dart';

import 'schedule_models.dart';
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
