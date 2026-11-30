import 'package:meta/meta.dart';

import '../../protection/domain/policy_rules.dart';
import '../../schedules/domain/schedule_models.dart';
import '../../schedules/domain/week_coverage.dart';
import '../../vows/domain/vow_models.dart';

/// An observed protection session: a shield was applied from [start] until
/// [end]. `end == null` means it is still applied.
@immutable
class ObservedSession {
  const ObservedSession({required this.kind, required this.start, this.end});

  final ScheduleKind kind;
  final DateTime start;
  final DateTime? end;
}

/// What is known about one calendar day.
///
/// Two different quantities are kept strictly apart:
///  * [scheduledMinutes] - what the schedule called for. A configuration fact.
///  * [observedMinutes] - how long a shield was observed to be applied.
///
/// Neither is "time saved" and neither is app usage; the app never presents
/// them as such. iOS only starts a session when the device is first used
/// inside a protected window, so a night the phone was never touched has
/// scheduled minutes and no observed minutes - and was a perfectly good night.
@immutable
class DaySummary {
  const DaySummary({
    required this.day,
    required this.scheduledMinutes,
    required this.observedMinutes,
    required this.sessionCount,
    required this.shieldDismissals,
    required this.intact,
  });

  /// Local midnight of the day.
  final DateTime day;
  final int scheduledMinutes;
  final int observedMinutes;
  final int sessionCount;

  /// Times "Go Back" was tapped on the shield. Not a count of launch attempts:
  /// iOS reports the tap, not the launch.
  final int shieldDismissals;

  /// Protection was scheduled and nothing is known to have compromised it.
  final bool intact;

  bool get hadScheduledProtection => scheduledMinutes > 0;
}

abstract final class Statistics {
  /// Configured protected minutes for each weekday, Monday first. Overlapping
  /// schedules are counted once.
  static List<int> configuredMinutesPerWeekday(List<FocusSchedule> schedules) {
    final coverage = WeekCoverage.ofSchedules(schedules);
    return [for (var index = 0; index < 7; index++) coverage.minutesOnWeekday(index)];
  }

  static int configuredMinutesPerWeek(List<FocusSchedule> schedules) =>
      WeekCoverage.ofSchedules(schedules).totalMinutes;

  /// Configured protected minutes on the calendar day containing [day]. A
  /// vow's schedules count only on the days of the vow; a draft's not at all.
  static int configuredMinutesOn(
    DateTime day,
    List<FocusSchedule> schedules, {
    List<Vow> vows = const [],
  }) {
    final plan = PolicyRules(
      activated: true,
      strictMode: false,
      cooldownMinutes: 0,
      denyAppRemoval: false,
      schedules: schedules,
      vows: vows,
    );
    final date = LocalDay.of(day);
    const perDay = WeekCoverage.minutesPerDay;
    final bits = plan.calendarBits(
      schedules,
      firstDay: date - 1,
      lastDay: date,
      lo: date * perDay,
      hi: (date + 1) * perDay,
    );
    return bits.fold(0, (sum, minute) => sum + minute);
  }

  static DateTime startOfDay(DateTime moment) => DateTime(moment.year, moment.month, moment.day);

  /// Monday 00:00 of the week containing [moment].
  static DateTime startOfWeek(DateTime moment) =>
      DateTime(moment.year, moment.month, moment.day - (moment.weekday - 1));

  /// Whole minutes of [session] that fall on the calendar day of [day]. A
  /// session that is still open is counted up to [now].
  static int observedMinutesOn(DateTime day, ObservedSession session, {required DateTime now}) {
    final dayStart = startOfDay(day);
    final dayEnd = DateTime(dayStart.year, dayStart.month, dayStart.day + 1);
    final end = session.end ?? now;
    final from = session.start.isAfter(dayStart) ? session.start : dayStart;
    final to = end.isBefore(dayEnd) ? end : dayEnd;
    if (!to.isAfter(from)) return 0;
    return to.difference(from).inMinutes;
  }

  /// Minutes on [day] during which at least one session was open. Sessions of
  /// different kinds can overlap, so they are merged rather than summed.
  static int observedMinutesOnDay(
    DateTime day,
    List<ObservedSession> sessions, {
    required DateTime now,
  }) {
    final dayStart = startOfDay(day);
    final dayEnd = DateTime(dayStart.year, dayStart.month, dayStart.day + 1);
    final intervals = <(DateTime, DateTime)>[];
    for (final session in sessions) {
      final end = session.end ?? now;
      final from = session.start.isAfter(dayStart) ? session.start : dayStart;
      final to = end.isBefore(dayEnd) ? end : dayEnd;
      if (to.isAfter(from)) intervals.add((from, to));
    }
    intervals.sort((a, b) => a.$1.compareTo(b.$1));

    var total = Duration.zero;
    DateTime? currentStart;
    DateTime? currentEnd;
    for (final (from, to) in intervals) {
      if (currentEnd == null || from.isAfter(currentEnd)) {
        if (currentStart != null && currentEnd != null) {
          total += currentEnd.difference(currentStart);
        }
        currentStart = from;
        currentEnd = to;
      } else if (to.isAfter(currentEnd)) {
        currentEnd = to;
      }
    }
    if (currentStart != null && currentEnd != null) {
      total += currentEnd.difference(currentStart);
    }
    return total.inMinutes;
  }

  static int sessionsStartedOn(DateTime day, List<ObservedSession> sessions) {
    final dayStart = startOfDay(day);
    final dayEnd = DateTime(dayStart.year, dayStart.month, dayStart.day + 1);
    return sessions
        .where((session) => !session.start.isBefore(dayStart) && session.start.isBefore(dayEnd))
        .length;
  }

  /// Consecutive intact days, counting back from the newest summary.
  ///
  /// [newestFirst] must be ordered from the most recent day backwards. Days
  /// with no scheduled protection are skipped: they neither extend nor break
  /// the streak. A gap in the records (a day with no summary at all) ends it,
  /// because nothing is known about that day.
  static int protectionStreak(List<DaySummary> newestFirst) {
    var streak = 0;
    DateTime? previous;
    for (final summary in newestFirst) {
      if (previous != null) {
        final expected = DateTime(previous.year, previous.month, previous.day - 1);
        if (startOfDay(summary.day) != expected) break;
      }
      previous = startOfDay(summary.day);
      if (!summary.hadScheduledProtection) continue;
      if (!summary.intact) break;
      streak++;
    }
    return streak;
  }

  /// Days in the list that had scheduled protection and stayed intact.
  static int intactDays(Iterable<DaySummary> days) =>
      days.where((day) => day.hadScheduledProtection && day.intact).length;

  /// Index (0 = Monday) of the weekday with the fewest configured minutes.
  static int leastProtectedWeekday(List<int> minutesPerWeekday) {
    var best = 0;
    for (var index = 1; index < minutesPerWeekday.length; index++) {
      if (minutesPerWeekday[index] < minutesPerWeekday[best]) best = index;
    }
    return best;
  }
}
