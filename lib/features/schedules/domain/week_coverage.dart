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

  /// Minutes in which the enabled schedules shield the blocked list in [slot].
  factory WeekCoverage.ofSlot(Iterable<FocusSchedule> schedules, int slot) {
    final coverage = WeekCoverage();
    for (final schedule in schedules) {
      if (!schedule.isEnabled || schedule.listSlot != slot) continue;
      schedule.windows.forEach(coverage.insert);
    }
    return coverage;
  }

  static const int minutesPerDay = 1440;
  static const int minutesPerWeek = 10080;

  final Uint8List _bits;

  /// The blocked lists that at least one enabled schedule shields, in order.
  static List<int> slotsInUse(Iterable<FocusSchedule> schedules) {
    final slots = {
      for (final schedule in schedules)
        if (schedule.isEnabled) schedule.listSlot,
    }.toList()..sort();
    return slots;
  }

  /// Minutes of the week in which something [before] shielded is no longer
  /// shielded by [after].
  ///
  /// Protection is a set of (minute, list) pairs, not of minutes. A minute
  /// that list A covered stays protected only if [after] covers that minute
  /// with A itself or with a list known to contain everything in A.
  /// [supersets] holds those facts as `[smaller, larger]` pairs.
  static int minutesRemoved(
    Iterable<FocusSchedule> before,
    Iterable<FocusSchedule> after, {
    List<List<int>> supersets = const [],
  }) {
    bool covers(int larger, int smaller) =>
        larger == smaller ||
        supersets.any((pair) => pair.length == 2 && pair[0] == smaller && pair[1] == larger);

    final afterSlots = slotsInUse(after);
    final afterCoverage = {for (final slot in afterSlots) slot: WeekCoverage.ofSlot(after, slot)};
    final removed = WeekCoverage();
    for (final slot in slotsInUse(before)) {
      final was = WeekCoverage.ofSlot(before, slot);
      final still = WeekCoverage();
      for (final other in afterSlots) {
        if (covers(other, slot)) still.formUnion(afterCoverage[other]!);
      }
      for (var minute = 0; minute < minutesPerWeek; minute++) {
        if (was._bits[minute] == 1 && still._bits[minute] == 0) removed._bits[minute] = 1;
      }
    }
    return removed.totalMinutes;
  }

  void formUnion(WeekCoverage other) {
    for (var index = 0; index < minutesPerWeek; index++) {
      if (other._bits[index] == 1) _bits[index] = 1;
    }
  }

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
