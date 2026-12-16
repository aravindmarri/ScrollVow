import 'package:meta/meta.dart';

import '../../protection/domain/policy_simulator.dart';

/// One protected stretch of today, in wall-clock minutes of the day.
@immutable
class TodayWindow {
  const TodayWindow({
    required this.startMinute,
    required this.endMinute,
    this.runsPastMidnight = false,
  });

  final int startMinute;

  /// Up to 1440, the end of the day.
  final int endMinute;

  /// The stretch carries on into tomorrow.
  final bool runsPastMidnight;

  int get minutes => endMinute - startMinute;

  bool contains(int minute) => minute >= startMinute && minute < endMinute;

  @override
  bool operator ==(Object other) =>
      other is TodayWindow &&
      other.startMinute == startMinute &&
      other.endMinute == endMinute &&
      other.runsPastMidnight == runsPastMidnight;

  @override
  int get hashCode => Object.hash(startMinute, endMinute, runsPastMidnight);

  @override
  String toString() => 'TodayWindow($startMinute-$endMinute${runsPastMidnight ? '+' : ''})';
}

/// Today at a glance: what the rules protect from midnight to midnight, and
/// where the user is in it.
///
/// Read from the policy simulation, so it is what the rules say, never
/// evidence that iOS is shielding anything. Windows are merged across
/// schedules and lists: the question here is "am I protected", not "by what".
@immutable
class TodayPlan {
  const TodayPlan({required this.windows, required this.nowMinute, required this.dayLength});

  /// Builds the plan from a simulation whose first day is today.
  ///
  /// [now] gives the minute of the day. A day whose clocks change is still
  /// drawn as 24 hours; the simulation's own minutes are kept.
  factory TodayPlan.from(PolicySimulation simulation, DateTime now) {
    final nowMinute = now.hour * 60 + now.minute;
    if (simulation.days.isEmpty) {
      return TodayPlan(windows: const [], nowMinute: nowMinute, dayLength: 1440);
    }
    final today = simulation.days.first;
    final tomorrowStartsProtected =
        simulation.days.length > 1 &&
        simulation.days[1].segments.any((segment) => segment.startMinute == 0);
    final merged = <TodayWindow>[];
    final segments = [...today.segments]..sort((a, b) => a.startMinute.compareTo(b.startMinute));
    for (final segment in segments) {
      if (segment.endMinute <= segment.startMinute) continue;
      if (merged.isNotEmpty && merged.last.endMinute >= segment.startMinute) {
        final last = merged.removeLast();
        merged.add(
          TodayWindow(
            startMinute: last.startMinute,
            endMinute: segment.endMinute > last.endMinute ? segment.endMinute : last.endMinute,
          ),
        );
      } else {
        merged.add(TodayWindow(startMinute: segment.startMinute, endMinute: segment.endMinute));
      }
    }
    final length = today.lengthMinutes;
    if (merged.isNotEmpty && merged.last.endMinute >= length && tomorrowStartsProtected) {
      final last = merged.removeLast();
      merged.add(
        TodayWindow(
          startMinute: last.startMinute,
          endMinute: last.endMinute,
          runsPastMidnight: true,
        ),
      );
    }
    return TodayPlan(windows: List.unmodifiable(merged), nowMinute: nowMinute, dayLength: length);
  }

  final List<TodayWindow> windows;
  final int nowMinute;
  final int dayLength;

  /// The window the user is in now, if any.
  TodayWindow? get current {
    for (final window in windows) {
      if (window.contains(nowMinute)) return window;
    }
    return null;
  }

  /// The next window that has not started yet today.
  TodayWindow? get next {
    for (final window in windows) {
      if (window.startMinute > nowMinute) return window;
    }
    return null;
  }

  int get protectedMinutes => windows.fold(0, (sum, window) => sum + window.minutes);

  /// Protected minutes from now to the end of the day.
  int get protectedMinutesLeft {
    var left = 0;
    for (final window in windows) {
      if (window.endMinute <= nowMinute) continue;
      left += window.endMinute - (window.startMinute > nowMinute ? window.startMinute : nowMinute);
    }
    return left;
  }

  /// Unprotected minutes from now to the end of the day.
  int get freeMinutesLeft {
    final remaining = dayLength - nowMinute;
    final free = remaining - protectedMinutesLeft;
    return free < 0 ? 0 : free;
  }

  bool get isEmpty => windows.isEmpty;
}
