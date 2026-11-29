import 'package:meta/meta.dart';

import '../../../core/platform/protection_models.dart';
import '../../../core/utilities/time_format.dart';
import '../../schedules/domain/schedule_models.dart';
import 'statistics.dart';

/// Everything the Insights tab and the assistant are allowed to know.
///
/// It is assembled from two sources only: the configured schedule, and events
/// the native engine actually observed. Nothing in it is estimated.
@immutable
class InsightsData {
  const InsightsData({
    required this.now,
    required this.schedules,
    required this.isActivated,
    required this.strictMode,
    required this.cooldownMinutes,
    required this.blockedItems,
    required this.configuredMinutesPerWeekday,
    required this.recentDays,
  });

  final DateTime now;
  final List<FocusSchedule> schedules;
  final bool isActivated;
  final bool strictMode;
  final int cooldownMinutes;
  final SelectionSummary blockedItems;

  /// Configured protected minutes for Monday...Sunday.
  final List<int> configuredMinutesPerWeekday;

  /// Recorded days, newest first.
  final List<DaySummary> recentDays;

  int get configuredMinutesPerWeek =>
      configuredMinutesPerWeekday.fold(0, (sum, value) => sum + value);

  int get configuredMinutesToday => configuredMinutesPerWeekday[now.weekday - 1];

  DateTime get weekStart => Statistics.startOfWeek(now);

  /// Recorded days in the current calendar week, oldest first.
  List<DaySummary> get thisWeek {
    final start = weekStart;
    return recentDays.where((day) => !day.day.isBefore(start)).toList().reversed.toList();
  }

  /// Recorded days in the current calendar month, oldest first.
  List<DaySummary> get thisMonth => recentDays
      .where((day) => day.day.year == now.year && day.day.month == now.month)
      .toList()
      .reversed
      .toList();

  int get observedMinutesThisWeek => thisWeek.fold(0, (sum, day) => sum + day.observedMinutes);
  int get scheduledMinutesThisWeekSoFar =>
      thisWeek.fold(0, (sum, day) => sum + day.scheduledMinutes);
  int get sessionsThisWeek => thisWeek.fold(0, (sum, day) => sum + day.sessionCount);
  int get shieldDismissalsThisWeek => thisWeek.fold(0, (sum, day) => sum + day.shieldDismissals);
  int get intactDaysThisWeek => Statistics.intactDays(thisWeek);
  int get intactDaysThisMonth => Statistics.intactDays(thisMonth);
  int get streakDays => Statistics.protectionStreak(recentDays);

  bool get hasHistory => recentDays.isNotEmpty;

  /// The verified facts handed to the on-device model and to the deterministic
  /// summaries. Every number the app shows in generated text comes from here.
  List<InsightFact> get facts {
    final leastIndex = Statistics.leastProtectedWeekday(configuredMinutesPerWeekday);
    final enabled = schedules.where((schedule) => schedule.isEnabled).toList();
    return [
      InsightFact('Protection status', isActivated ? 'activated' : 'not activated'),
      InsightFact('Strict mode', strictMode ? 'on' : 'off'),
      InsightFact('Delay before a reducing change applies', TimeFormat.delay(cooldownMinutes)),
      InsightFact('Blocked items selected', blockedItems.description),
      InsightFact('Number of enabled schedules', '${enabled.length}'),
      for (final schedule in enabled)
        InsightFact(
          'Schedule "${schedule.name}"',
          schedule.windows
              .map(
                (window) =>
                    '${Weekdays.describe(window.weekdayMask)} '
                    '${TimeFormat.range(window.startMinute, window.endMinute, use24Hour: true)}',
              )
              .join('; '),
        ),
      InsightFact(
        'Configured protected hours per week',
        TimeFormat.hours(configuredMinutesPerWeek),
      ),
      for (var index = 0; index < 7; index++)
        InsightFact(
          'Configured protected hours on ${Weekdays.longNames[index]}',
          TimeFormat.hours(configuredMinutesPerWeekday[index]),
        ),
      InsightFact('Day with the fewest configured protected hours', Weekdays.longNames[leastIndex]),
      if (hasHistory) ...[
        InsightFact('Days this week with protection intact', '$intactDaysThisWeek'),
        InsightFact('Days this month with protection intact', '$intactDaysThisMonth'),
        InsightFact('Current streak of intact days', '$streakDays'),
        InsightFact(
          'Hours a shield was observed applied this week',
          TimeFormat.hours(observedMinutesThisWeek),
        ),
        InsightFact(
          'Times Go Back was tapped on the shield this week',
          '$shieldDismissalsThisWeek',
        ),
      ],
    ];
  }
}
