import 'package:meta/meta.dart';

import '../../../core/utilities/time_format.dart';
import '../../schedules/domain/schedule_models.dart';
import '../../schedules/domain/schedule_validator.dart';
import '../../vows/domain/vow_models.dart';
import 'calendar_models.dart';

/// What the user chose for LifeSync. Kept on the device.
@immutable
class LifeSyncSettings {
  const LifeSyncSettings({
    this.calendarIds = const [],
    this.minutesBefore = 10,
    this.minutesAfter = 10,
    this.excludedKeys = const {},
    this.slot = SelectionList.mainSlot,
    this.locked = true,
  });

  factory LifeSyncSettings.fromJson(Map<String, Object?> json) => LifeSyncSettings(
    calendarIds: [for (final id in (json['calendarIds'] as List<Object?>? ?? const [])) '$id'],
    minutesBefore: _buffer(json['minutesBefore']),
    minutesAfter: _buffer(json['minutesAfter']),
    excludedKeys: {for (final key in (json['excludedKeys'] as List<Object?>? ?? const [])) '$key'},
    slot: json['slot'] as int? ?? SelectionList.mainSlot,
    locked: json['locked'] as bool? ?? true,
  );

  /// The calendars LifeSync reads. No others are ever read.
  final List<String> calendarIds;

  /// Protection starts this long before an event...
  final int minutesBefore;

  /// ...and lasts this long after it.
  final int minutesAfter;

  /// Occurrences the user left out, by key.
  final Set<String> excludedKeys;

  /// The blocked list shielded around events.
  final int slot;

  /// With a lock, removing a day's calendar protection waits an hour.
  final bool locked;

  Map<String, Object?> toJson() => {
    'calendarIds': calendarIds,
    'minutesBefore': minutesBefore,
    'minutesAfter': minutesAfter,
    'excludedKeys': excludedKeys.toList()..sort(),
    'slot': slot,
    'locked': locked,
  };

  LifeSyncSettings copyWith({
    List<String>? calendarIds,
    int? minutesBefore,
    int? minutesAfter,
    Set<String>? excludedKeys,
    int? slot,
    bool? locked,
  }) => LifeSyncSettings(
    calendarIds: calendarIds ?? this.calendarIds,
    minutesBefore: minutesBefore ?? this.minutesBefore,
    minutesAfter: minutesAfter ?? this.minutesAfter,
    excludedKeys: excludedKeys ?? this.excludedKeys,
    slot: slot ?? this.slot,
    locked: locked ?? this.locked,
  );

  /// A stored buffer outside the choices offered is read as the nearest
  /// smaller choice, so a damaged setting can never stretch protection far.
  static int _buffer(Object? value) {
    final minutes = value is int ? value : 0;
    var chosen = LifeSyncPlanner.bufferChoices.first;
    for (final choice in LifeSyncPlanner.bufferChoices) {
      if (choice <= minutes) chosen = choice;
    }
    return chosen;
  }
}

/// Why an occurrence gets no protection.
enum SkipReason {
  /// It has ended.
  finished,

  /// An all-day event says nothing about the hours to protect.
  allDay,

  /// The user left it out.
  excluded,

  /// With its buffers it runs a day or longer, which a window cannot hold.
  tooLong,

  /// Its day already has as many windows as a schedule can hold.
  tooManyWindows,
}

/// A stretch of protection around one event, or around several that overlap
/// or touch once their buffers are added.
@immutable
class PlannedBlock {
  const PlannedBlock({
    required this.start,
    required this.end,
    required this.occurrences,
    this.overlapping = false,
    this.lengthened = false,
  });

  final DateTime start;
  final DateTime end;
  final List<CalendarOccurrence> occurrences;

  /// Two of its events overlap each other in the calendar itself.
  final bool overlapping;

  /// It was shorter than iOS can monitor and was lengthened to
  /// [PolicyLimits.minWindowMinutes].
  final bool lengthened;

  /// As a weekly window. It may run past midnight; it belongs to the day it
  /// starts on.
  ScheduleWindow window(int day) => ScheduleWindow(
    weekdayMask: 1 << LocalDay.weekday(day),
    startMinute: start.hour * 60 + start.minute,
    endMinute: end.hour * 60 + end.minute,
  );
}

@immutable
class DayPlan {
  const DayPlan({required this.day, required this.blocks});

  /// A [LocalDay] number.
  final int day;
  final List<PlannedBlock> blocks;

  List<ScheduleWindow> get windows => [for (final block in blocks) block.window(day)];
}

@immutable
class LifeSyncPlan {
  const LifeSyncPlan({required this.days, required this.skipped});

  final List<DayPlan> days;

  /// Occurrences that get no protection, and why, by key.
  final Map<String, SkipReason> skipped;

  DayPlan? dayPlan(int day) {
    for (final plan in days) {
      if (plan.day == day) return plan;
    }
    return null;
  }
}

/// How a day's calendar protection compares with the calendar as it is now.
enum DaySync {
  /// No calendar protection for the day yet.
  notProtected,

  /// It matches the calendar.
  asPlanned,

  /// The calendar asks for more protected time, and takes none away.
  more,

  /// The calendar no longer asks for some protected time, because an event
  /// moved, got shorter or was deleted. The protection stays as it is until
  /// the user updates it, which the engine judges like any weakening change.
  changed,
}

/// Turns calendar events into protection, one Focus vow per day.
///
/// Plain code with no side effects: the result is what the LifeSync screen
/// shows and what the user may choose to apply. Applying goes through the
/// change flow, so a calendar change can never remove protection by itself.
abstract final class LifeSyncPlanner {
  static const String vowPrefix = 'lifesync-';

  /// The buffers offered, in minutes.
  static const List<int> bufferChoices = [0, 5, 10, 15, 30];

  /// Today and the six days after it.
  static const int horizonDays = 7;

  /// The wait for removing a locked day's protection.
  static const int lockMinutes = 60;

  static String vowId(int day) => '$vowPrefix$day';
  static String scheduleId(int day) => '${vowId(day)}-time';
  static bool isLifeSync(Vow vow) => vow.id.startsWith(vowPrefix);

  /// The day a LifeSync vow covers, from its identifier.
  static int? dayOf(Vow vow) =>
      isLifeSync(vow) ? int.tryParse(vow.id.substring(vowPrefix.length)) : null;

  static LifeSyncPlan plan(
    List<CalendarOccurrence> occurrences,
    LifeSyncSettings settings,
    DateTime now,
  ) {
    final from = DateTime(now.year, now.month, now.day, now.hour, now.minute);
    final today = LocalDay.of(now);
    final horizonEnd = LocalDay.start(today + horizonDays);
    final skipped = <String, SkipReason>{};

    final candidates = <_Candidate>[];
    for (final occurrence in [...occurrences]..sort((a, b) => a.start.compareTo(b.start))) {
      if (!occurrence.start.isBefore(horizonEnd)) continue;
      if (!occurrence.end.isAfter(now)) {
        skipped[occurrence.key] = SkipReason.finished;
        continue;
      }
      if (occurrence.isAllDay) {
        skipped[occurrence.key] = SkipReason.allDay;
        continue;
      }
      if (settings.excludedKeys.contains(occurrence.key)) {
        skipped[occurrence.key] = SkipReason.excluded;
        continue;
      }
      var start = occurrence.start.subtract(Duration(minutes: settings.minutesBefore));
      if (start.isBefore(from)) start = from;
      var end = occurrence.end.add(Duration(minutes: settings.minutesAfter));
      var lengthened = false;
      if (end.difference(start).inMinutes < PolicyLimits.minWindowMinutes) {
        end = start.add(const Duration(minutes: PolicyLimits.minWindowMinutes));
        lengthened = true;
      }
      if (end.difference(start).inMinutes >= ScheduleWindow.minutesPerDay) {
        skipped[occurrence.key] = SkipReason.tooLong;
        continue;
      }
      candidates.add(_Candidate(occurrence, start, end, lengthened));
    }

    // Merge what overlaps or touches, in order of start.
    candidates.sort((a, b) => a.start.compareTo(b.start));
    final blocks = <PlannedBlock>[];
    _Merging? current;
    for (final candidate in candidates) {
      final merging = current;
      if (merging != null && !candidate.start.isAfter(merging.end)) {
        merging.add(candidate);
      } else {
        if (merging != null) blocks.add(merging.block());
        current = _Merging(candidate);
      }
    }
    if (current != null) blocks.add(current.block());

    final byDay = <int, List<PlannedBlock>>{};
    for (final block in blocks) {
      if (block.end.difference(block.start).inMinutes >= ScheduleWindow.minutesPerDay) {
        for (final occurrence in block.occurrences) {
          skipped[occurrence.key] = SkipReason.tooLong;
        }
        continue;
      }
      final day = LocalDay.of(block.start);
      final list = byDay.putIfAbsent(day, () => []);
      if (list.length >= PolicyLimits.maxWindowsPerSchedule) {
        for (final occurrence in block.occurrences) {
          skipped[occurrence.key] = SkipReason.tooManyWindows;
        }
        continue;
      }
      list.add(block);
    }

    return LifeSyncPlan(
      days: [
        for (final day in byDay.keys.toList()..sort()) DayPlan(day: day, blocks: byDay[day]!),
      ],
      skipped: skipped,
    );
  }

  /// The vow that holds a day's calendar protection. A Focus vow for that day
  /// only, so it ends by itself.
  static Vow vowFor(int day, LifeSyncSettings settings) {
    final date = LocalDay.start(day);
    return Vow(
      id: vowId(day),
      name: 'Calendar, ${Weekdays.shortNames[date.weekday - 1]} ${TimeFormat.dayAndMonth(date)}',
      mode: VowMode.focus,
      startDay: day,
      lastDay: day,
      cooldownMinutes: settings.locked ? lockMinutes : 0,
    );
  }

  /// The schedule that holds a day's windows. It names no event: event titles
  /// never go into the policy.
  static FocusSchedule scheduleFor(DayPlan plan, LifeSyncSettings settings) => FocusSchedule(
    id: scheduleId(plan.day),
    name: 'Calendar events',
    kind: ScheduleKind.custom,
    isEnabled: true,
    windows: plan.windows,
    vowId: vowId(plan.day),
  ).onList(settings.slot);

  /// Compares the windows a day has with the windows the calendar now asks
  /// for.
  static DaySync compare(List<ScheduleWindow>? current, List<ScheduleWindow> planned) {
    if (current == null) return DaySync.notProtected;
    final have = _spans(current);
    final want = _spans(planned);
    if (_same(have, want)) return DaySync.asPlanned;
    final covered = have.every(
      (span) => want.any((other) => other.$1 <= span.$1 && span.$2 <= other.$2),
    );
    return covered ? DaySync.more : DaySync.changed;
  }

  /// Windows as minutes from the start of their day; one that runs past
  /// midnight ends after 1440.
  static List<(int, int)> _spans(List<ScheduleWindow> windows) => [
    for (final window in windows)
      (window.startMinute, window.startMinute + window.durationMinutes),
  ]..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));

  static bool _same(List<(int, int)> a, List<(int, int)> b) {
    if (a.length != b.length) return false;
    for (var index = 0; index < a.length; index++) {
      if (a[index] != b[index]) return false;
    }
    return true;
  }
}

class _Candidate {
  _Candidate(this.occurrence, this.start, this.end, this.lengthened);

  final CalendarOccurrence occurrence;
  final DateTime start;
  final DateTime end;
  final bool lengthened;
}

class _Merging {
  _Merging(_Candidate first)
    : start = first.start,
      end = first.end,
      latestEventEnd = first.occurrence.end,
      lengthened = first.lengthened,
      occurrences = [first.occurrence];

  final DateTime start;
  DateTime end;
  DateTime latestEventEnd;
  bool overlapping = false;
  bool lengthened;
  final List<CalendarOccurrence> occurrences;

  void add(_Candidate candidate) {
    if (candidate.occurrence.start.isBefore(latestEventEnd)) overlapping = true;
    if (candidate.occurrence.end.isAfter(latestEventEnd)) {
      latestEventEnd = candidate.occurrence.end;
    }
    if (candidate.end.isAfter(end)) end = candidate.end;
    lengthened = lengthened || candidate.lengthened;
    occurrences.add(candidate.occurrence);
  }

  PlannedBlock block() => PlannedBlock(
    start: start,
    end: end,
    occurrences: List.unmodifiable(occurrences),
    overlapping: overlapping,
    lengthened: lengthened,
  );
}
