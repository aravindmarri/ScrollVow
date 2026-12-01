import '../../../core/platform/protection_models.dart';
import '../../../core/utilities/time_format.dart';
import 'schedule_models.dart';

/// Puts the facts a simulation reports into sentences.
///
/// The simulator, native or Dart, only states facts. Everything a person reads
/// is composed here, so the wording lives in one place and the rule engines
/// stay free of prose.
abstract final class SimulationPresentation {
  /// "Today", "Tomorrow", or a weekday and date such as "Wednesday 4 Mar".
  static String dayLabel(PolicySimulation simulation, int dayIndex) {
    final start = simulation.startOfFirstDay;
    final weekday = Weekdays.longNames[simulation.days[dayIndex].weekday];
    if (dayIndex == 0) return 'Today';
    if (dayIndex == 1) return 'Tomorrow';
    if (start == null) return weekday;
    // Built from the calendar date, so a 23 or 25 hour day cannot shift it.
    final date = DateTime(start.year, start.month, start.day + dayIndex);
    return '$weekday ${TimeFormat.dayAndMonth(date)}';
  }

  /// A weekday for use inside a sentence: "today", "tomorrow" or "on Friday".
  static String _when(PolicySimulation simulation, int dayIndex) => switch (dayIndex) {
    0 => 'today',
    1 => 'tomorrow',
    _ => 'on ${Weekdays.longNames[simulation.days[dayIndex].weekday]}',
  };

  static String _time(int minute, bool use24Hour) =>
      TimeFormat.minuteOfDay(minute % ScheduleWindow.minutesPerDay, use24Hour: use24Hour);

  /// One line for a segment: its hours and what is active in them.
  static String segment(
    SimulationSegment segment, {
    required String Function(String scheduleId) scheduleName,
    required String Function(int slot) listName,
    required bool use24Hour,
  }) {
    final names = [for (final id in segment.scheduleIds) scheduleName(id)].join(' and ');
    final hours =
        '${_time(segment.startMinute, use24Hour)} – ${_time(segment.endMinute, use24Hour)}';
    final lists = [
      for (final slot in segment.slots)
        if (slot != SelectionList.mainSlot) listName(slot),
    ];
    // The list is only worth naming when it is not the main one.
    final suffix = lists.isEmpty
        ? ''
        : segment.slots.contains(SelectionList.mainSlot)
        ? ' (main list and ${lists.join(', ')})'
        : ' (${lists.join(', ')})';
    return '$hours  $names$suffix';
  }

  /// What a waiting change is, as the heading of its notice.
  static String markerTitle(SimulationMarker marker) =>
      marker.summary.isEmpty ? 'A change that is waiting' : marker.summary;

  /// When a waiting change may take effect, and whether the days show it.
  /// [ready] says its wait is already over.
  static String markerDetail(
    PolicySimulation simulation,
    SimulationMarker marker, {
    required bool ready,
    required bool use24Hour,
  }) {
    final when = ready
        ? 'The wait is over. It is applied the next time ScrollVow checks protection.'
        : 'May take effect ${_when(simulation, marker.dayIndex)} at '
              '${_time(marker.minuteOfDay, use24Hour)} at the earliest, the next time ScrollVow '
              'is opened after that.';
    final effect = !marker.altersTimeline
        ? 'It does not change the hours below.'
        : ready
        ? 'The days below already show it.'
        : 'The days below show it from then.';
    return '$when $effect';
  }

  /// A sentence for a note, or `null` for a code this version does not know.
  static String? note(
    PolicySimulation simulation,
    SimulationNote note, {
    required String Function(String scheduleId) scheduleName,
    required String Function(int slot) listName,
    required bool use24Hour,
    String Function(String vowId)? vowName,
  }) {
    final day = note.dayIndex;
    final minute = note.minuteOfDay;
    switch (note.code) {
      case SimulationNoteCode.nothingScheduled:
        return 'Nothing is scheduled in these days, so nothing would be blocked.';
      case SimulationNoteCode.alwaysOn:
        return 'Protection never lifts in these days: every minute is covered.';
      case SimulationNoteCode.overlapExtends:
        if (day == null || minute == null || note.scheduleId == null) return null;
        final ending = scheduleName(note.scheduleId!);
        final others = [for (final id in note.continuing ?? const <String>[]) scheduleName(id)];
        final carryOn = others.isEmpty ? 'another schedule' : others.join(' and ');
        final untilMinute = note.untilMinute;
        final untilDay = note.untilDayIndex;
        final until = untilMinute == null || untilDay == null
            ? 'beyond these days'
            : untilDay == day
            ? 'until ${_time(untilMinute, use24Hour)}'
            : 'until ${_time(untilMinute, use24Hour)} ${_when(simulation, untilDay)}';
        final effect = note.sameList ?? true
            ? 'Everything it blocks stays blocked $until.'
            : 'What only $ending blocks is released then; the rest stays blocked $until.';
        return '$ending ends at ${_time(minute, use24Hour)} ${_when(simulation, day)}, but '
            '$carryOn continues. $effect';
      case SimulationNoteCode.shortGap:
        if (day == null || minute == null || note.untilMinute == null) return null;
        return 'There is a gap of ${note.minutes} minutes ${_when(simulation, day)}, from '
            '${_time(minute, use24Hour)} to ${_time(note.untilMinute!, use24Hour)}, in which '
            'nothing is blocked.';
      case SimulationNoteCode.clocksSkipAhead:
        if (day == null || minute == null || note.endMinute == null) return null;
        final lost = note.minutes ?? 0;
        return 'The clocks go forward ${_when(simulation, day)}: '
            '${_time(minute, use24Hour)} to ${_time(note.endMinute!, use24Hour)} does not happen.'
            '${lost > 0 ? ' Protection is $lost minutes shorter that day.' : ''}';
      case SimulationNoteCode.clocksFallBack:
        if (day == null || minute == null || note.endMinute == null) return null;
        final gained = note.minutes ?? 0;
        return 'The clocks go back ${_when(simulation, day)}: '
            '${_time(minute, use24Hour)} to ${_time(note.endMinute!, use24Hour)} happens twice.'
            '${gained > 0 ? ' Protection covers it both times, $gained minutes longer.' : ''}';
      case SimulationNoteCode.redundantSchedule:
        if (note.scheduleId == null) return null;
        return '${scheduleName(note.scheduleId!)} adds nothing of its own: other schedules '
            'already block the same list at all of its times.';
      case SimulationNoteCode.listEmpty:
        if (note.scheduleId == null) return null;
        final slot = note.slot ?? SelectionList.mainSlot;
        return '${scheduleName(note.scheduleId!)} blocks nothing, because '
            '${slot == SelectionList.mainSlot ? 'the main list' : '“${listName(slot)}”'} '
            'is empty.';
      case SimulationNoteCode.capacityHigh:
        return 'These schedules need ${note.count} of the ${simulation.activityLimit} time windows '
            'iOS can watch. Using the same start and end times on more days keeps the number '
            'down.';
      case SimulationNoteCode.vowStarts:
        if (day == null || note.vowId == null) return null;
        return '${_vowLabel(note.vowId!, vowName)} begins ${_when(simulation, day)}. Its '
            'schedules block nothing before then.';
      case SimulationNoteCode.vowEnds:
        if (day == null || note.vowId == null) return null;
        return '${_vowLabel(note.vowId!, vowName)} ends ${_when(simulation, day)}. A window '
            'that starts that day still runs to its end.';
      case SimulationNoteCode.budgetLimit:
        if (note.minutes == null) return null;
        final slot = note.slot ?? SelectionList.mainSlot;
        return '${slot == SelectionList.mainSlot ? 'The main list' : '“${listName(slot)}”'} has a '
            'daily limit of ${note.minutes} minutes. Once iOS says it has been used, the list is '
            'blocked for the rest of that day, which these days cannot show.';
      case SimulationNoteCode.changeDropped:
        return 'A change that is waiting can no longer be applied, for example because its '
            'schedule has been deleted. It will be dropped and nothing will change.';
      default:
        return null;
    }
  }

  static String _vowLabel(String vowId, String Function(String vowId)? vowName) {
    final name = vowName?.call(vowId);
    return name == null ? 'A vow' : 'The vow “$name”';
  }

  static const String disclaimer =
      'This is what your rules say will happen. It is a preview, not a report: ScrollVow cannot '
      'see what iOS actually blocks.';
}
