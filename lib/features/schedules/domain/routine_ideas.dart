import 'package:meta/meta.dart';

import 'schedule_models.dart';

/// A ready-made routine: a starting point for a schedule that the user then
/// adjusts and saves in the ordinary editor. Nothing is applied by choosing
/// one, and each says plainly what it is for rather than promising a result.
@immutable
class RoutineIdea {
  const RoutineIdea({
    required this.key,
    required this.title,
    required this.why,
    required this.kind,
    required this.windows,
  });

  final String key;
  final String title;
  final String why;
  final ScheduleKind kind;
  final List<ScheduleWindow> windows;

  /// The schedule the editor starts from. The editor gives it its own id.
  FocusSchedule get schedule =>
      FocusSchedule(id: '', name: title, kind: kind, isEnabled: true, windows: windows);

  /// Whether a schedule already covers exactly these hours, whatever it is
  /// called.
  bool isCoveredBy(Iterable<FocusSchedule> schedules) => schedules.any(
    (schedule) =>
        schedule.windows.length == windows.length &&
        windows.every(
          (window) => schedule.windows.any(
            (other) =>
                other.weekdayMask == window.weekdayMask &&
                other.startMinute == window.startMinute &&
                other.endMinute == window.endMinute,
          ),
        ),
  );
}

abstract final class RoutineIdeas {
  static const List<RoutineIdea> all = [
    RoutineIdea(
      key: 'first-hour',
      title: 'Phone-free first hour',
      why:
          'Start the day with your own plans before anyone else\'s feed. Set it to when you '
          'actually wake up.',
      kind: ScheduleKind.custom,
      windows: [
        ScheduleWindow(weekdayMask: Weekdays.all, startMinute: 6 * 60 + 30, endMinute: 7 * 60 + 30),
      ],
    ),
    RoutineIdea(
      key: 'deep-work',
      title: 'Deep work mornings',
      why: 'The first hours of a working day, kept for the one task that matters most.',
      kind: ScheduleKind.office,
      windows: [
        ScheduleWindow(weekdayMask: Weekdays.workdays, startMinute: 9 * 60, endMinute: 12 * 60),
      ],
    ),
    RoutineIdea(
      key: 'dinner',
      title: 'Screen-free dinner',
      why: 'An hour at the table for the people you eat with, or for the meal itself.',
      kind: ScheduleKind.custom,
      windows: [
        ScheduleWindow(weekdayMask: Weekdays.all, startMinute: 19 * 60, endMinute: 20 * 60),
      ],
    ),
    RoutineIdea(
      key: 'wind-down',
      title: 'Wind down before bed',
      why:
          'The last hour and a half before sleep, when one more video is easiest to start and '
          'hardest to stop.',
      kind: ScheduleKind.sleep,
      windows: [
        ScheduleWindow(weekdayMask: Weekdays.all, startMinute: 21 * 60 + 30, endMinute: 23 * 60),
      ],
    ),
    RoutineIdea(
      key: 'study',
      title: 'Study evenings',
      why: 'Three protected hours on school nights, Monday to Thursday.',
      kind: ScheduleKind.study,
      windows: [ScheduleWindow(weekdayMask: 0x0F, startMinute: 18 * 60, endMinute: 21 * 60)],
    ),
    RoutineIdea(
      key: 'sunday',
      title: 'Quiet Sunday',
      why: 'Most of one day a week offline: errands, people, outdoors, rest.',
      kind: ScheduleKind.custom,
      windows: [ScheduleWindow(weekdayMask: 0x40, startMinute: 10 * 60, endMinute: 18 * 60)],
    ),
  ];
}
