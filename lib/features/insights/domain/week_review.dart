import 'package:meta/meta.dart';

import '../../../core/platform/protection_models.dart';
import '../../../core/utilities/time_format.dart';
import '../../reset/domain/vow_reset.dart';
import '../../vows/domain/tomorrow_plan.dart';
import 'statistics.dart';

/// One measure, this week and the week before.
@immutable
class WeekMeasure {
  const WeekMeasure(this.thisWeek, this.lastWeek);

  final int thisWeek;
  final int lastWeek;

  int get change => thisWeek - lastWeek;
}

/// The last seven days, set beside the seven before, from what ScrollVow
/// recorded itself. Nothing is estimated and nothing is scored: the numbers
/// are counts the user can check in the history, and the sentences say
/// what they mean.
@immutable
class WeekReview {
  const WeekReview({
    required this.from,
    required this.protectedMinutes,
    required this.intactDays,
    required this.recordedDays,
    required this.goBackTaps,
    required this.resets,
    required this.weakeningRequested,
    required this.weakeningCancelled,
    required this.plansMade,
    required this.plansKept,
  });

  /// The first day of the seven, local midnight.
  final DateTime from;

  /// Minutes the engine recorded as protected.
  final WeekMeasure protectedMinutes;
  final int intactDays;

  /// Days with protection scheduled, of the seven.
  final int recordedDays;

  /// Times "Go Back" was tapped on the shield: each one a moment of
  /// reaching for an app and turning back.
  final WeekMeasure goBackTaps;

  /// Alternatives to scrolling the user recorded.
  final WeekMeasure resets;

  /// Changes that weaken protection which had to wait, and how many of those
  /// were cancelled during the wait.
  final int weakeningRequested;
  final int weakeningCancelled;

  /// Days planned the evening before (Plan tomorrow) that fell in the week,
  /// and how many of them were not ended early.
  final int plansMade;
  final int plansKept;

  bool get isEmpty =>
      recordedDays == 0 &&
      goBackTaps.thisWeek == 0 &&
      resets.thisWeek == 0 &&
      weakeningRequested == 0 &&
      plansMade == 0;

  static WeekReview build({
    required DateTime now,
    required List<DaySummary> days,
    required List<ChangeRecord> changes,
    required List<ResetEntry> resets,
    required List<Vow> vows,
  }) {
    final today = DateTime(now.year, now.month, now.day);
    final from = DateTime(today.year, today.month, today.day - 6);
    final before = DateTime(today.year, today.month, today.day - 13);
    bool inThis(DateTime moment) => !moment.isBefore(from);
    bool inLast(DateTime moment) => !moment.isBefore(before) && moment.isBefore(from);

    final thisDays = days.where((day) => inThis(day.day)).toList();
    final lastDays = days.where((day) => inLast(day.day)).toList();
    int sum(List<DaySummary> list, int Function(DaySummary) pick) =>
        list.fold(0, (total, day) => total + pick(day));

    final thisChanges = changes.where((change) => inThis(change.at)).toList();
    final waited = thisChanges.where((change) => change.event == ChangeEvent.scheduled).length;
    final cancelled = thisChanges.where((change) => change.event == ChangeEvent.cancelled).length;

    final firstDay = LocalDay.of(from);
    final lastDay = LocalDay.of(today);
    final plans = vows.where(
      (vow) =>
          TomorrowPlanner.isPlan(vow) &&
          vow.committedOn != null &&
          vow.startDay >= firstDay &&
          vow.startDay <= lastDay,
    );

    return WeekReview(
      from: from,
      protectedMinutes: WeekMeasure(
        sum(thisDays, (day) => day.observedMinutes),
        sum(lastDays, (day) => day.observedMinutes),
      ),
      intactDays: Statistics.intactDays(thisDays),
      recordedDays: thisDays.where((day) => day.hadScheduledProtection).length,
      goBackTaps: WeekMeasure(
        sum(thisDays, (day) => day.shieldDismissals),
        sum(lastDays, (day) => day.shieldDismissals),
      ),
      resets: WeekMeasure(
        resets.where((entry) => inThis(entry.doneAt)).length,
        resets.where((entry) => inLast(entry.doneAt)).length,
      ),
      weakeningRequested: waited,
      weakeningCancelled: cancelled,
      plansMade: plans.length,
      plansKept: plans.where((vow) => vow.endedEarlyOn == null).length,
    );
  }

  /// The week in a few plain sentences, most telling first.
  List<String> sentences() {
    if (isEmpty) {
      return ['Nothing was recorded in the last seven days yet. Come back after a protected day.'];
    }
    final lines = <String>[];
    if (recordedDays > 0) {
      lines.add(
        'Protection held on $intactDays of $recordedDays protected '
        '${recordedDays == 1 ? 'day' : 'days'}, for ${TimeFormat.minutes(protectedMinutes.thisWeek)} '
        'in all${_compare(protectedMinutes, unit: 'time')}.',
      );
    }
    if (goBackTaps.thisWeek > 0) {
      lines.add(
        'You turned back from a blocked app ${_times(goBackTaps.thisWeek)}'
        '${_compare(goBackTaps, unit: 'count')}. Each one is a moment you chose your plan.',
      );
    }
    if (resets.thisWeek > 0) {
      lines.add(
        'You did something else instead of scrolling ${_times(resets.thisWeek)}'
        '${_compare(resets, unit: 'count')}.',
      );
    }
    if (weakeningRequested > 0) {
      lines.add(
        weakeningCancelled > 0
            ? 'You asked to weaken protection ${_times(weakeningRequested)} and cancelled '
                  '$weakeningCancelled during the wait: the delay did its job.'
            : 'You asked to weaken protection ${_times(weakeningRequested)}; each one waited '
                  'its delay.',
      );
    }
    if (plansMade > 0) {
      lines.add(
        'You planned $plansMade ${plansMade == 1 ? 'day' : 'days'} the evening before and kept '
        '$plansKept.',
      );
    }
    return lines;
  }

  /// The week as plain text to send to someone who helps you keep to it.
  /// Only counts and kinds of event: no app, schedule or vow is named.
  String shareText({required String period}) =>
      ['My week with ScrollVow ($period)', for (final line in sentences()) '- $line'].join('\n');

  static String _times(int count) => switch (count) {
    1 => 'once',
    2 => 'twice',
    _ => '$count times',
  };

  static String _compare(WeekMeasure measure, {required String unit}) {
    if (measure.lastWeek == 0) return '';
    final difference = measure.change;
    if (difference == 0) return ', the same as the week before';
    final amount = unit == 'time' ? TimeFormat.minutes(difference.abs()) : '${difference.abs()}';
    return difference > 0
        ? ', $amount more than the week before'
        : ', $amount fewer than the week before';
  }
}
