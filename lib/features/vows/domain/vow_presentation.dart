import '../../../core/utilities/time_format.dart';
import 'vow_engine.dart';
import 'vow_models.dart';

/// The words used for vows wherever they are shown. Pure functions of the
/// vow, its state and the engine's day, so they can be tested without
/// widgets.
abstract final class VowPresentation {
  /// The lengths offered when a vow is made, in days.
  static const List<int> durations = [1, 7, 14, 30, 60, 90];

  /// The change delays offered for Focus and Vow mode, in minutes.
  static const List<int> cooldownChoices = [60, 240, 720, 1440, 2880, 4320, 10080];

  /// "1 day", "30 days".
  static String days(int count) => count == 1 ? '1 day' : '$count days';

  /// "2 Mar – 31 Mar", "From 2 Mar, open-ended" or "Only on Mon 2 Mar".
  static String period(Vow vow) {
    final start = LocalDay.start(vow.startDay);
    final last = vow.lastDay;
    if (last == null) return 'From ${TimeFormat.dayAndMonth(start)}, open-ended';
    if (last == vow.startDay) return 'Only on ${TimeFormat.shortDate(start)}';
    final end = LocalDay.start(last);
    final sameYear = start.year == end.year;
    return sameYear
        ? '${TimeFormat.dayAndMonth(start)} – ${TimeFormat.dayAndMonth(end)}'
        : '${TimeFormat.date(start)} – ${TimeFormat.date(end)}';
  }

  /// Where the vow stands, in a few words.
  static String progress(Vow vow, VowState state, int today) {
    final length = vow.lengthInDays;
    final number = VowEngine.dayNumber(vow, today);
    switch (state) {
      case VowState.draft:
        return 'Not made yet';
      case VowState.scheduled:
        final until = vow.startDay - today;
        if (until == 1) return 'Starts tomorrow';
        return 'Starts ${TimeFormat.shortDate(LocalDay.start(vow.startDay))}';
      case VowState.completed:
        return length == null ? 'Completed' : 'Completed all ${days(length)}';
      case VowState.interrupted:
        final kept = number ?? 0;
        if (kept <= 0) return 'Ended before it began';
        return length == null
            ? 'Ended early after ${days(kept)}'
            : 'Ended early on day $kept of $length';
      case VowState.active:
      case VowState.changePending:
      case VowState.recoveryPending:
        if (number == null) {
          // Waiting changes can be shown before the first day.
          return 'Starts ${TimeFormat.shortDate(LocalDay.start(vow.startDay))}';
        }
        return length == null ? 'Day $number · open-ended' : 'Day $number of $length';
    }
  }

  /// How far through its period the vow is, from 0 to 1. `null` when that
  /// has no meaning: an open-ended vow, or one not yet made.
  static double? fraction(Vow vow, int today) {
    final length = vow.lengthInDays;
    if (length == null || vow.isDraft) return null;
    final number = VowEngine.dayNumber(vow, today) ?? 0;
    return (number / length).clamp(0, 1).toDouble();
  }

  /// The days worth marking in a vow.
  static const List<int> milestoneDays = [1, 7, 14, 30, 60, 90, 180, 365];

  /// The milestones a vow can reach: those that fall within its period.
  static List<int> milestones(Vow vow) {
    final length = vow.lengthInDays;
    return [
      for (final day in milestoneDays)
        if (length == null || day <= length) day,
    ];
  }

  /// The milestones a made vow has reached by [today]. A day counts once the
  /// vow is in force on it; an early end stops the count.
  static List<int> reached(Vow vow, int today) {
    if (vow.isDraft) return const [];
    final number = VowEngine.dayNumber(vow, today) ?? 0;
    return [
      for (final day in milestones(vow))
        if (day <= number) day,
    ];
  }

  /// What happens to a change that would weaken the vow once it is made.
  static String rule(Vow vow) => switch (vow.mode) {
    VowMode.mindful => 'Changes to it apply at once.',
    VowMode.focus when vow.cooldownMinutes == 0 => 'Changes to it apply at once.',
    _ => 'Anything that weakens it waits ${TimeFormat.delay(vow.cooldownMinutes)} first.',
  };

  /// What making the vow commits to, for the confirmation before it is made.
  static String commitment(Vow vow) {
    final period = vow.lastDay == null
        ? 'until you end it'
        : 'for ${days(vow.lengthInDays!)} (${VowPresentation.period(vow)})';
    final waits = vow.mode == VowMode.mindful || vow.cooldownMinutes == 0
        ? 'You can still change or end it at once.'
        : 'Shortening it, ending it early, choosing a gentler mode or a shorter delay, and '
              'removing its schedules or their hours will each wait '
              '${TimeFormat.delay(vow.cooldownMinutes)}. Adding protection applies at once.';
    return 'Its schedules will hold $period. $waits';
  }
}
