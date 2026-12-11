import 'package:meta/meta.dart';

import '../../../core/platform/protection_models.dart';
import '../../../core/utilities/time_format.dart';
import '../../schedules/domain/schedule_models.dart';
import 'statistics.dart';

/// What VowSense may look at: only what was recorded on this phone.
///
/// There is nothing here about how long anything was used, how often an app
/// was opened or how productive anyone was. iOS tells an app none of that.
@immutable
class VowSenseInput {
  const VowSenseInput({
    required this.now,
    required this.shieldDismissals,
    required this.changes,
    required this.recentDays,
    required this.liveSchedules,
    required this.strictMode,
    required this.cooldownMinutes,
  });

  final DateTime now;

  /// When Go Back was tapped on a shield, as the shield extension recorded
  /// it. A tap, not a launch attempt: iOS reports the tap only.
  final List<DateTime> shieldDismissals;

  /// The engine's change history, in any order.
  final List<ChangeRecord> changes;

  /// Recorded days, newest first.
  final List<DaySummary> recentDays;

  /// The schedules of the policy that still count.
  final List<FocusSchedule> liveSchedules;
  final bool strictMode;
  final int cooldownMinutes;
}

enum PatternKind {
  /// Most Go Back taps fell within a few hours of the day.
  tapsByTime,

  /// One weekday had far more Go Back taps than the others.
  tapsByWeekday,

  /// Most requests to weaken protection were made late at night.
  lateRequests,

  /// Requests to weaken protection were cancelled while they waited.
  withdrawnRequests,

  /// Protection has stayed intact for many days in a row.
  steadyDays,
}

/// Something found in the recorded history, with the numbers it rests on.
/// Facts only; [VowSenseWording] composes what a person reads.
@immutable
class VowSensePattern {
  const VowSensePattern(
    this.kind, {
    required this.count,
    required this.total,
    this.startHour,
    this.weekday,
  });

  final PatternKind kind;

  /// How many of the [total] records make up the pattern. For
  /// [PatternKind.steadyDays] both are the number of days.
  final int count;
  final int total;

  /// [PatternKind.tapsByTime]: the first hour of the span, 0 to 23. The span
  /// is [VowSense.spanHours] long and may run past midnight.
  final int? startHour;

  /// [PatternKind.tapsByWeekday]: 1 (Monday) to 7 (Sunday).
  final int? weekday;
}

enum SuggestionKind {
  /// Make changes that weaken protection wait longer.
  longerWait,

  /// Turn steady protection into a vow.
  makeVow,
}

/// Something the user may choose to do. A suggestion changes nothing: acting
/// on one opens the usual flow, where the engine judges it like any change.
@immutable
class VowSenseSuggestion {
  const VowSenseSuggestion(this.kind, {required this.basis, this.cooldownMinutes});

  final SuggestionKind kind;

  /// The pattern the suggestion comes from.
  final PatternKind basis;

  /// [SuggestionKind.longerWait]: the wait suggested, in minutes.
  final int? cooldownMinutes;
}

@immutable
class VowSenseReport {
  const VowSenseReport({required this.patterns, required this.suggestions});

  static const VowSenseReport empty = VowSenseReport(patterns: [], suggestions: []);

  final List<VowSensePattern> patterns;
  final List<VowSenseSuggestion> suggestions;

  bool get isEmpty => patterns.isEmpty && suggestions.isEmpty;
}

/// Local pattern analysis: plain counting over the last four weeks of
/// recorded history, the same answer every time for the same records.
///
/// It never changes anything. The thresholds keep it quiet until there is
/// enough to say something true: a handful of taps is not a pattern.
abstract final class VowSense {
  /// Today and the 27 days before it.
  static const int windowDays = 28;

  /// The fewest Go Back taps worth looking for a pattern in.
  static const int minTaps = 6;

  /// The length of the span of the day that [PatternKind.tapsByTime] names.
  static const int spanHours = 3;

  /// The fewest requests to weaken protection worth looking at.
  static const int minRequests = 2;

  /// Late at night: from this hour...
  static const int lateFromHour = 22;

  /// ...until this one.
  static const int lateUntilHour = 5;

  /// Days in a row before steady protection is pointed out.
  static const int steadyDays = 14;

  /// The wait [SuggestionKind.longerWait] proposes.
  static const int suggestedCooldownMinutes = 1440;

  static VowSenseReport analyse(VowSenseInput input) {
    final since = _windowStart(input.now);
    bool inWindow(DateTime at) => !at.isBefore(since) && !at.isAfter(input.now);

    final taps = input.shieldDismissals.where(inWindow).toList();
    final requests = [
      for (final change in input.changes)
        if (change.event == ChangeEvent.scheduled && inWindow(change.at)) change,
    ];
    final cancelled = input.changes
        .where((change) => change.event == ChangeEvent.cancelled && inWindow(change.at))
        .length;

    final patterns = <VowSensePattern>[
      ?_tapsByTime(taps),
      ?_tapsByWeekday(taps),
      ?_lateRequests(requests),
      if (requests.length >= minRequests && cancelled > 0)
        VowSensePattern(PatternKind.withdrawnRequests, count: cancelled, total: requests.length),
      ?_steadyDays(input.recentDays),
    ];

    final kinds = {for (final pattern in patterns) pattern.kind};
    final suggestions = <VowSenseSuggestion>[
      // A longer wait gives a late-night decision a morning to be looked at
      // again. Only ever longer: VowSense never proposes a shorter wait.
      if (kinds.contains(PatternKind.lateRequests) &&
          input.strictMode &&
          input.cooldownMinutes < suggestedCooldownMinutes)
        const VowSenseSuggestion(
          SuggestionKind.longerWait,
          basis: PatternKind.lateRequests,
          cooldownMinutes: suggestedCooldownMinutes,
        ),
      if (kinds.contains(PatternKind.steadyDays) &&
          input.liveSchedules.any((schedule) => schedule.isEnabled && schedule.vowId == null))
        const VowSenseSuggestion(SuggestionKind.makeVow, basis: PatternKind.steadyDays),
    ];
    return VowSenseReport(patterns: patterns, suggestions: suggestions);
  }

  static DateTime _windowStart(DateTime now) {
    final today = Statistics.startOfDay(now);
    return DateTime(today.year, today.month, today.day - (windowDays - 1));
  }

  /// The span of [spanHours] with the most taps, when it holds at least half
  /// of them. Ties go to the earliest span, so the answer never wavers.
  static VowSensePattern? _tapsByTime(List<DateTime> taps) {
    if (taps.length < minTaps) return null;
    final byHour = List<int>.filled(24, 0);
    for (final tap in taps) {
      byHour[tap.hour]++;
    }
    var bestStart = 0;
    var best = -1;
    for (var start = 0; start < 24; start++) {
      var sum = 0;
      for (var offset = 0; offset < spanHours; offset++) {
        sum += byHour[(start + offset) % 24];
      }
      if (sum > best) {
        best = sum;
        bestStart = start;
      }
    }
    if (best * 2 < taps.length) return null;
    return VowSensePattern(
      PatternKind.tapsByTime,
      count: best,
      total: taps.length,
      startHour: bestStart,
    );
  }

  /// A weekday with at least twice its share of the taps, and more than any
  /// other day.
  static VowSensePattern? _tapsByWeekday(List<DateTime> taps) {
    if (taps.length < minTaps) return null;
    final byDay = List<int>.filled(7, 0);
    for (final tap in taps) {
      byDay[tap.weekday - 1]++;
    }
    final most = byDay.reduce((a, b) => a > b ? a : b);
    if (byDay.where((count) => count == most).length > 1) return null;
    if (most * 7 < taps.length * 2) return null;
    return VowSensePattern(
      PatternKind.tapsByWeekday,
      count: most,
      total: taps.length,
      weekday: byDay.indexOf(most) + 1,
    );
  }

  /// At least two requests to weaken protection, at least half of them made
  /// late at night.
  static VowSensePattern? _lateRequests(List<ChangeRecord> requests) {
    if (requests.length < minRequests) return null;
    final late = requests.where((request) => isLate(request.at)).length;
    if (late < minRequests || late * 2 < requests.length) return null;
    return VowSensePattern(PatternKind.lateRequests, count: late, total: requests.length);
  }

  static VowSensePattern? _steadyDays(List<DaySummary> newestFirst) {
    final streak = Statistics.protectionStreak(newestFirst);
    if (streak < steadyDays) return null;
    return VowSensePattern(PatternKind.steadyDays, count: streak, total: streak);
  }

  static bool isLate(DateTime at) => at.hour >= lateFromHour || at.hour < lateUntilHour;
}

/// The sentences VowSense shows. Every number in them comes from a pattern.
abstract final class VowSenseWording {
  static String pattern(VowSensePattern pattern, {required bool use24Hour}) {
    final count = pattern.count;
    final total = pattern.total;
    switch (pattern.kind) {
      case PatternKind.tapsByTime:
        final start = pattern.startHour ?? 0;
        final span = _between(start, start + VowSense.spanHours, use24Hour: use24Hour);
        return '$count of your $total Go Back taps on a shield in the last four weeks were '
            '$span. Go Back is counted only when tapped, so this is not every time a '
            'shield appeared.';
      case PatternKind.tapsByWeekday:
        final day = Weekdays.longNames[(pattern.weekday ?? 1) - 1];
        return '$count of your $total Go Back taps on a shield in the last four weeks were on a '
            '$day.';
      case PatternKind.lateRequests:
        final late = _between(VowSense.lateFromHour, VowSense.lateUntilHour, use24Hour: use24Hour);
        return '$count of your $total requests to weaken protection in the last four weeks were '
            'made late at night, $late.';
      case PatternKind.withdrawnRequests:
        return 'In the last four weeks you asked $total ${total == 1 ? 'time' : 'times'} to '
            'weaken protection and cancelled $count ${count == 1 ? 'request' : 'requests'} while '
            '${count == 1 ? 'it' : 'they'} waited.';
      case PatternKind.steadyDays:
        return 'Your protection has stayed intact for $count days in a row.';
    }
  }

  /// "between 21:00 and 00:00", from whole hours; the end may be past midnight.
  static String _between(int startHour, int endHour, {required bool use24Hour}) =>
      'between ${TimeFormat.minuteOfDay(startHour * 60, use24Hour: use24Hour)} and '
      '${TimeFormat.minuteOfDay(endHour * 60, use24Hour: use24Hour)}';

  static String suggestionTitle(VowSenseSuggestion suggestion) => switch (suggestion.kind) {
    SuggestionKind.longerWait =>
      'Make weakening changes wait ${TimeFormat.delay(suggestion.cooldownMinutes ?? 0)}',
    SuggestionKind.makeVow => 'Make it a vow',
  };

  static String suggestionDetail(VowSenseSuggestion suggestion) => switch (suggestion.kind) {
    SuggestionKind.longerWait =>
      'A request made late at night would then wait until well into the next day, when you can '
          'decide again whether you still want it. A longer wait applies at once.',
    SuggestionKind.makeVow =>
      'A vow gives schedules a start, an end and a reason, and holds them to its own wait.',
  };
}
