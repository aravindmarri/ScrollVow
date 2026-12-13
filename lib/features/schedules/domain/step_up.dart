import 'dart:convert';
import 'dart:math' as math;

import 'package:meta/meta.dart';

import 'schedule_models.dart';

/// Which end of each window grows.
enum StepUpEdge {
  /// The window starts earlier. Never moved past midnight, because a
  /// window's days are the days it starts on.
  earlier,

  /// The window ends later.
  later,
}

/// Growing a schedule a little each week instead of all at once: a few
/// minutes more protection every seven days until a length the user chose.
///
/// Each step only adds protected time, which ScrollVow applies at once, so
/// the plan never needs the delay or a partner. Steps are applied when the
/// app is opened (iOS gives an app no dependable way to change its shields on
/// a schedule of its own while it is closed); steps owed since are caught up
/// then, on the same weekly cadence.
@immutable
class StepUpPlan {
  const StepUpPlan({
    required this.scheduleId,
    required this.stepMinutes,
    required this.edge,
    required this.targetMinutes,
    required this.lastStepOn,
  });

  factory StepUpPlan.fromJson(Map<String, Object?> json) => StepUpPlan(
    scheduleId: json['scheduleId']! as String,
    stepMinutes: json['stepMinutes']! as int,
    edge: StepUpEdge.values.byName(json['edge']! as String),
    targetMinutes: json['targetMinutes']! as int,
    lastStepOn: json['lastStepOn']! as int,
  );

  final String scheduleId;
  final int stepMinutes;
  final StepUpEdge edge;

  /// The length each window grows to, in minutes.
  final int targetMinutes;

  /// The local day of the last step, or of the start. The next step is due
  /// seven days later.
  final int lastStepOn;

  static const List<int> stepChoices = [10, 15, 30];
  static const int maxTargetMinutes = 12 * 60;

  int get nextStepOn => lastStepOn + StepUp.daysBetweenSteps;

  StepUpPlan afterSteps(int count) => StepUpPlan(
    scheduleId: scheduleId,
    stepMinutes: stepMinutes,
    edge: edge,
    targetMinutes: targetMinutes,
    lastStepOn: lastStepOn + count * StepUp.daysBetweenSteps,
  );

  Map<String, Object?> toJson() => {
    'scheduleId': scheduleId,
    'stepMinutes': stepMinutes,
    'edge': edge.name,
    'targetMinutes': targetMinutes,
    'lastStepOn': lastStepOn,
  };

  @override
  bool operator ==(Object other) =>
      other is StepUpPlan &&
      other.scheduleId == scheduleId &&
      other.stepMinutes == stepMinutes &&
      other.edge == edge &&
      other.targetMinutes == targetMinutes &&
      other.lastStepOn == lastStepOn;

  @override
  int get hashCode => Object.hash(scheduleId, stepMinutes, edge, targetMinutes, lastStepOn);
}

/// What catching up a plan comes to on a given day.
@immutable
class StepUpOutcome {
  const StepUpOutcome({required this.schedule, required this.steps});

  /// The grown schedule, or `null` when nothing changes.
  final FocusSchedule? schedule;

  /// The steps it accounts for, including any that found the windows
  /// already at their length.
  final int steps;
}

abstract final class StepUp {
  static const int daysBetweenSteps = 7;
  static const int _day = ScheduleWindow.minutesPerDay;

  static int lengthOf(ScheduleWindow window) {
    final length = (window.endMinute - window.startMinute) % _day;
    return length == 0 ? _day : length;
  }

  /// The window one step longer, or `null` when it has reached the target or
  /// cannot grow on that side.
  static ScheduleWindow? stepWindow(ScheduleWindow window, StepUpPlan plan) {
    final length = lengthOf(window);
    if (length >= plan.targetMinutes) return null;
    final add = math.min(plan.stepMinutes, plan.targetMinutes - length);
    switch (plan.edge) {
      case StepUpEdge.earlier:
        final start = window.startMinute - add;
        if (start < 0) return null;
        return window.copyWith(startMinute: start);
      case StepUpEdge.later:
        final end = window.endMinute == 0 ? _day : window.endMinute;
        return window.copyWith(endMinute: (end + add) % _day);
    }
  }

  /// The schedule one step longer, or `null` when no window can grow.
  static FocusSchedule? step(FocusSchedule schedule, StepUpPlan plan) {
    var changed = false;
    final windows = [
      for (final window in schedule.windows)
        if (stepWindow(window, plan) case final grown?) ...[grown] else ...[window],
    ];
    for (var index = 0; index < windows.length; index++) {
      if (windows[index] != schedule.windows[index]) changed = true;
    }
    return changed ? schedule.copyWith(windows: windows) : null;
  }

  static int stepsDue(StepUpPlan plan, int today) =>
      math.max(0, (today - plan.lastStepOn) ~/ daysBetweenSteps);

  /// Every step owed on [today], applied in turn.
  static StepUpOutcome catchUp(FocusSchedule schedule, StepUpPlan plan, int today) {
    final due = stepsDue(plan, today);
    FocusSchedule? current;
    for (var count = 0; count < due; count++) {
      final next = step(current ?? schedule, plan);
      if (next == null) break;
      current = next;
    }
    return StepUpOutcome(schedule: current, steps: due);
  }

  /// Whether every window has reached the target or can grow no further.
  static bool isFinished(FocusSchedule schedule, StepUpPlan plan) => step(schedule, plan) == null;

  /// Weeks until every window that can grow reaches the target.
  static int weeksLeft(FocusSchedule schedule, StepUpPlan plan) {
    var weeks = 0;
    var current = schedule;
    while (weeks < 200) {
      final next = step(current, plan);
      if (next == null) break;
      current = next;
      weeks++;
    }
    return weeks;
  }

  static String encode(List<StepUpPlan> plans) =>
      jsonEncode([for (final plan in plans) plan.toJson()]);

  static List<StepUpPlan> decode(String? text) {
    if (text == null || text.isEmpty) return const [];
    try {
      return [
        for (final item in jsonDecode(text) as List<Object?>)
          StepUpPlan.fromJson((item! as Map<Object?, Object?>).cast<String, Object?>()),
      ];
    } on Object {
      // A plan that cannot be read is dropped rather than guessed at.
      return const [];
    }
  }
}
