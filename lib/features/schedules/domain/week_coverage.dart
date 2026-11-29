import 'dart:typed_data';

import 'schedule_models.dart';

/// A minute-resolution map of one week (Monday 00:00 = minute 0).
///
/// This mirrors `WeekCoverage` in the native Swift core. The Swift version is
/// the one that enforces; this one drives previews, the weekly timeline and
/// statistics. Both replay the same vectors in `test_vectors/`.
class WeekCoverage {
  WeekCoverage() : _bits = Uint8List(minutesPerWeek);

  WeekCoverage.ofWindows(Iterable<ScheduleWindow> windows) : _bits = Uint8List(minutesPerWeek) {
    windows.forEach(insert);
  }

  /// Union of every enabled schedule in [schedules].
  factory WeekCoverage.ofSchedules(Iterable<FocusSchedule> schedules, {ScheduleKind? kind}) {
    final coverage = WeekCoverage();
    for (final schedule in schedules) {
      if (!schedule.isEnabled) continue;
      if (kind != null && schedule.kind != kind) continue;
      schedule.windows.forEach(coverage.insert);
    }
    return coverage;
  }

  static const int minutesPerDay = 1440;
  static const int minutesPerWeek = 10080;

  final Uint8List _bits;

  static int normalize(int minuteOfWeek) => minuteOfWeek % minutesPerWeek;

  void insert(ScheduleWindow window) {
    final duration = window.durationMinutes;
    for (final day in window.weekdayIndexes) {
      final start = day * minutesPerDay + window.startMinute;
      for (var offset = 0; offset < duration; offset++) {
        _bits[(start + offset) % minutesPerWeek] = 1;
      }
    }
  }

  bool contains(int minuteOfWeek) => _bits[normalize(minuteOfWeek)] == 1;

  bool isSupersetOf(WeekCoverage other) {
    for (var index = 0; index < minutesPerWeek; index++) {
      if (other._bits[index] == 1 && _bits[index] == 0) return false;
    }
    return true;
  }

  /// Number of minutes that [other] covers and this coverage does not.
  int minutesMissingFrom(WeekCoverage other) {
    var missing = 0;
    for (var index = 0; index < minutesPerWeek; index++) {
      if (other._bits[index] == 1 && _bits[index] == 0) missing++;
    }
    return missing;
  }

  int get totalMinutes {
    var total = 0;
    for (var index = 0; index < minutesPerWeek; index++) {
      total += _bits[index];
    }
    return total;
  }

  bool get isEmpty => totalMinutes == 0;

  bool get isFull => totalMinutes == minutesPerWeek;

  /// Covered minutes on a Monday-based weekday index (0...6).
  int minutesOnWeekday(int index) {
    final start = index * minutesPerDay;
    var count = 0;
    for (var minute = start; minute < start + minutesPerDay; minute++) {
      count += _bits[minute];
    }
    return count;
  }

  /// Minutes from [minuteOfWeek] until the covered state flips, or `null` when
  /// the whole week has the same state.
  int? minutesUntilChange(int minuteOfWeek) {
    final start = normalize(minuteOfWeek);
    final state = _bits[start];
    for (var offset = 1; offset <= minutesPerWeek; offset++) {
      if (_bits[(start + offset) % minutesPerWeek] != state) return offset;
    }
    return null;
  }

  /// Covered stretches of one day as `(startMinute, endMinute)` pairs, with
  /// minutes measured from that day's midnight. Used to draw the timeline.
  List<(int, int)> segmentsOnWeekday(int index) {
    final base = index * minutesPerDay;
    final segments = <(int, int)>[];
    int? open;
    for (var minute = 0; minute < minutesPerDay; minute++) {
      final covered = _bits[base + minute] == 1;
      if (covered && open == null) {
        open = minute;
      } else if (!covered && open != null) {
        segments.add((open, minute));
        open = null;
      }
    }
    if (open != null) segments.add((open, minutesPerDay));
    return segments;
  }
}
