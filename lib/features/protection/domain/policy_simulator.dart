import 'package:meta/meta.dart';

import '../../schedules/domain/schedule_models.dart';
import '../../schedules/domain/schedule_validator.dart';
import '../../schedules/domain/week_coverage.dart';
import '../../vows/domain/vow_models.dart';
import 'strict_policy.dart';

// The policy simulator, mirrored from the native `PolicySimulator`.
//
// On an iPhone the simulation shown to the user is computed natively, by the
// same code that enforces. This copy backs the simulated engine used in tests
// and previews, and the two are held together by
// `test_vectors/simulation_cases.json`.
//
// A simulation is what the rules say will happen. It is never evidence that a
// device is shielding anything.

/// One calendar day handed to the simulator.
@immutable
class SimulationDay {
  const SimulationDay({required this.weekday, this.day, this.skipped, this.repeated});

  factory SimulationDay.fromJson(Map<String, Object?> json) => SimulationDay(
    weekday: json['weekday']! as int,
    day: json['day'] as int?,
    skipped: _range(json['skipped']),
    repeated: _range(json['repeated']),
  );

  /// Monday-based weekday index, 0...6.
  final int weekday;

  /// The date as a [LocalDay] number. Vows need it: their schedules count
  /// only on the days of their period. Without it the day is read as a
  /// plain weekday.
  final int? day;

  /// Wall-clock minutes that do not happen on this day (clocks go forward).
  final (int from, int to)? skipped;

  /// Wall-clock minutes that happen twice on this day (clocks go back).
  final (int from, int to)? repeated;

  static (int, int)? _range(Object? raw) {
    if (raw is! List<Object?> || raw.length != 2) return null;
    return (raw[0]! as int, raw[1]! as int);
  }
}

/// A pending change, placed at the earliest moment it may apply.
@immutable
class SimulationChange {
  const SimulationChange({
    required this.id,
    required this.dayIndex,
    required this.minuteOfDay,
    this.operation,
    this.summary = '',
  });

  factory SimulationChange.fromJson(Map<String, Object?> json) => SimulationChange(
    id: json['id']! as String,
    dayIndex: json['dayIndex']! as int,
    minuteOfDay: json['minuteOfDay']! as int,
    operation: json['operation'] == null
        ? null
        : StrictOperation.fromJson(
            (json['operation']! as Map<Object?, Object?>).cast<String, Object?>(),
          ),
  );

  final String id;
  final int dayIndex;
  final int minuteOfDay;

  /// `null` for a change that does not alter the policy itself.
  final StrictOperation? operation;

  /// What the change does, for the marker on the timeline.
  final String summary;
}

@immutable
class SimulationSegment {
  const SimulationSegment({
    required this.startMinute,
    required this.endMinute,
    required this.scheduleIds,
    required this.kinds,
    required this.slots,
  });

  final int startMinute;
  final int endMinute;
  final List<String> scheduleIds;
  final List<ScheduleKind> kinds;
  final List<int> slots;

  int get minutes => endMinute - startMinute;

  Map<String, Object?> toJson() => {
    'startMinute': startMinute,
    'endMinute': endMinute,
    'scheduleIds': scheduleIds,
    'kinds': [for (final kind in kinds) kind.name],
    'slots': slots,
  };
}

@immutable
class SimulatedDay {
  const SimulatedDay({
    required this.weekday,
    required this.lengthMinutes,
    required this.protectedMinutes,
    required this.segments,
    this.skipped,
    this.repeated,
  });

  final int weekday;

  /// 1440, or less or more on a day the clocks change.
  final int lengthMinutes;
  final int protectedMinutes;
  final List<SimulationSegment> segments;
  final (int from, int to)? skipped;
  final (int from, int to)? repeated;

  Map<String, Object?> toJson() => {
    'weekday': weekday,
    'lengthMinutes': lengthMinutes,
    'protectedMinutes': protectedMinutes,
    'segments': [for (final segment in segments) segment.toJson()],
  };
}

@immutable
class SimulationMarker {
  const SimulationMarker({
    required this.changeId,
    required this.dayIndex,
    required this.minuteOfDay,
    required this.altersTimeline,
    this.summary = '',
  });

  final String changeId;
  final int dayIndex;
  final int minuteOfDay;

  /// False for changes that leave the timetable alone, and for changes that
  /// can no longer be applied.
  final bool altersTimeline;
  final String summary;

  Map<String, Object?> toJson() => {
    'changeId': changeId,
    'dayIndex': dayIndex,
    'minuteOfDay': minuteOfDay,
    'altersTimeline': altersTimeline,
  };
}

/// Codes of the things a simulation points out. The same strings as native.
abstract final class SimulationNoteCode {
  static const String changeDropped = 'change_dropped';
  static const String clocksSkipAhead = 'dst_skipped';
  static const String clocksFallBack = 'dst_repeated';
  static const String nothingScheduled = 'nothing_scheduled';
  static const String alwaysOn = 'always_on';
  static const String overlapExtends = 'overlap_extends';
  static const String shortGap = 'short_gap';
  static const String redundantSchedule = 'redundant_schedule';
  static const String listEmpty = 'list_empty';
  static const String capacityHigh = 'capacity_high';
  static const String vowStarts = 'vow_starts';
  static const String vowEnds = 'vow_ends';
  static const String budgetLimit = 'budget_limit';
}

/// Something worth pointing out about a simulated policy. Facts only; the
/// sentence a person reads is composed by the interface.
@immutable
class SimulationNote {
  const SimulationNote(
    this.code, {
    this.dayIndex,
    this.minuteOfDay,
    this.endMinute,
    this.untilDayIndex,
    this.untilMinute,
    this.minutes,
    this.count,
    this.scheduleId,
    this.continuing,
    this.sameList,
    this.slot,
    this.changeId,
    this.vowId,
  });

  final String code;
  final int? dayIndex;
  final int? minuteOfDay;
  final int? endMinute;
  final int? untilDayIndex;
  final int? untilMinute;
  final int? minutes;
  final int? count;
  final String? scheduleId;
  final List<String>? continuing;
  final bool? sameList;
  final int? slot;
  final String? changeId;
  final String? vowId;

  /// Only the fields that are set, which is how the shared vectors are
  /// compared.
  Map<String, Object?> toJson() => {
    'code': code,
    'dayIndex': ?dayIndex,
    'minuteOfDay': ?minuteOfDay,
    'endMinute': ?endMinute,
    'untilDayIndex': ?untilDayIndex,
    'untilMinute': ?untilMinute,
    'minutes': ?minutes,
    'count': ?count,
    'scheduleId': ?scheduleId,
    'continuing': ?continuing,
    'sameList': ?sameList,
    'slot': ?slot,
    'changeId': ?changeId,
    'vowId': ?vowId,
  };
}

@immutable
class PolicySimulation {
  const PolicySimulation({
    required this.days,
    required this.totalProtectedMinutes,
    required this.totalMinutes,
    required this.changes,
    required this.notes,
    required this.activitiesRequired,
    required this.activityLimit,
    this.startOfFirstDay,
  });

  final List<SimulatedDay> days;
  final int totalProtectedMinutes;
  final int totalMinutes;
  final List<SimulationMarker> changes;
  final List<SimulationNote> notes;

  /// Distinct start/end pairs DeviceActivity would have to monitor.
  final int activitiesRequired;
  final int activityLimit;

  /// Local midnight of the first simulated day, when the caller knows it.
  final DateTime? startOfFirstDay;

  /// Share of the simulated time that is protected, from 0 to 1.
  double get coverage => totalMinutes == 0 ? 0 : totalProtectedMinutes / totalMinutes;

  PolicySimulation startingAt(DateTime start) => PolicySimulation(
    days: days,
    totalProtectedMinutes: totalProtectedMinutes,
    totalMinutes: totalMinutes,
    changes: changes,
    notes: notes,
    activitiesRequired: activitiesRequired,
    activityLimit: activityLimit,
    startOfFirstDay: start,
  );
}

@immutable
class _ActiveEntry {
  const _ActiveEntry(this.id, this.kind, this.slot);

  final String id;
  final ScheduleKind kind;
  final int slot;
}

abstract final class PolicySimulator {
  /// An unprotected stretch shorter than this, between two protected ones, is
  /// pointed out as probably unintended.
  static const int shortGapMinutes = 30;

  /// From this many monitored activities on, the limit of twenty is close.
  static const int capacityWarning = 16;

  static const int _dayLength = WeekCoverage.minutesPerDay;

  /// [count] ordinary days starting on the day of [start], with their dates.
  ///
  /// Clock changes are not looked for here: the simulated engine has no
  /// device time zone worth modelling. On an iPhone the native simulator
  /// supplies them.
  static List<SimulationDay> ordinaryDays(DateTime start, {int count = 7}) => [
    for (var offset = 0; offset < count; offset++)
      SimulationDay(weekday: (start.weekday - 1 + offset) % 7, day: LocalDay.of(start) + offset),
  ];

  /// Where a moment falls on the simulated days. Moments before the first day
  /// map to its first minute; moments after the last day map to `null`.
  static (int dayIndex, int minuteOfDay)? position(
    DateTime moment,
    DateTime start, {
    required int dayCount,
  }) {
    final firstDay = DateTime(start.year, start.month, start.day);
    if (moment.isBefore(firstDay)) return (0, 0);
    final day = DateTime(moment.year, moment.month, moment.day);
    // Rounded, because a day is 23 or 25 hours long when the clocks change.
    final dayIndex = (day.difference(firstDay).inHours / 24).round();
    if (dayIndex >= dayCount) return null;
    return (dayIndex, moment.hour * 60 + moment.minute);
  }

  static PolicySimulation simulate(
    PolicyRules policy,
    List<SimulationDay> days,
    List<SimulationChange> changes,
  ) {
    final total = days.length * _dayLength;
    var inForce = policy;
    final notes = <SimulationNote>[];
    final markers = <SimulationMarker>[];

    // Time order; changes due at the same minute keep the order given.
    final ordered = [for (final (index, change) in changes.indexed) (index, change)]
      ..sort((a, b) {
        if (a.$2.dayIndex != b.$2.dayIndex) return a.$2.dayIndex.compareTo(b.$2.dayIndex);
        if (a.$2.minuteOfDay != b.$2.minuteOfDay) {
          return a.$2.minuteOfDay.compareTo(b.$2.minuteOfDay);
        }
        return a.$1.compareTo(b.$1);
      });

    // The active schedules for every minute, with pending changes applied
    // from the minute they may take effect. Sets are interned so that a
    // minute costs one integer; set 0 is "nothing active".
    final sets = <List<_ActiveEntry>>[const []];
    final setIndex = <String, int>{'': 0};
    final active = List<int>.filled(total, 0);

    var cached = _coverages(inForce);
    // On a calendar day the simulation shows the plan as if it were in force.
    var asIfActivated = inForce.copyWith(activated: true);
    var cursor = 0;
    for (final (index, day) in days.indexed) {
      for (var minute = 0; minute < _dayLength; minute++) {
        while (cursor < ordered.length) {
          final change = ordered[cursor].$2;
          final due =
              change.dayIndex < index || (change.dayIndex == index && change.minuteOfDay <= minute);
          if (!due) break;
          cursor++;
          var alters = false;
          final operation = change.operation;
          if (operation != null) {
            try {
              final changeDay = change.dayIndex < days.length ? days[change.dayIndex].day : null;
              inForce = StrictPolicy.applying(operation, inForce, today: changeDay ?? 0);
              alters = operation.kind.changesTimetable;
              cached = _coverages(inForce);
              asIfActivated = inForce.copyWith(activated: true);
            } on ScheduleValidationException {
              notes.add(
                SimulationNote(
                  SimulationNoteCode.changeDropped,
                  dayIndex: change.dayIndex,
                  minuteOfDay: change.minuteOfDay,
                  changeId: change.id,
                ),
              );
            }
          }
          markers.add(
            SimulationMarker(
              changeId: change.id,
              dayIndex: change.dayIndex,
              minuteOfDay: change.minuteOfDay,
              altersTimeline: alters,
              summary: change.summary,
            ),
          );
        }
        final date = day.day;
        final List<_ActiveEntry> entries;
        if (date == null) {
          final minuteOfWeek = day.weekday * _dayLength + minute;
          entries = [
            for (final (entry, coverage) in cached)
              if (coverage.contains(minuteOfWeek)) entry,
          ];
        } else {
          // A calendar day: vows count only within their periods.
          entries = [
            for (final schedule in inForce.schedules)
              if (asIfActivated.covers(schedule, date, minute))
                _ActiveEntry(schedule.id, schedule.kind, schedule.listSlot),
          ];
        }
        if (entries.isEmpty) continue;
        final key = [
          for (final entry in entries) '${entry.id}\u0000${entry.kind.index}\u0000${entry.slot}',
        ].join('\u0001');
        final known = setIndex[key];
        if (known != null) {
          active[index * _dayLength + minute] = known;
        } else {
          setIndex[key] = sets.length;
          active[index * _dayLength + minute] = sets.length;
          sets.add(entries);
        }
      }
    }

    // Days: runs of minutes with the same active schedules.
    final simulatedDays = <SimulatedDay>[];
    var protectedTotal = 0;
    var lengthTotal = 0;
    for (final (index, day) in days.indexed) {
      final segments = <SimulationSegment>[];
      var start = 0;
      for (var minute = 1; minute <= _dayLength; minute++) {
        final before = active[index * _dayLength + minute - 1];
        if (minute == _dayLength || active[index * _dayLength + minute] != before) {
          final entries = sets[before];
          if (entries.isNotEmpty) {
            segments.add(
              SimulationSegment(
                startMinute: start,
                endMinute: minute,
                scheduleIds: [for (final entry in entries) entry.id],
                kinds: [
                  for (final kind in ScheduleKind.values)
                    if (entries.any((entry) => entry.kind == kind)) kind,
                ],
                slots: {for (final entry in entries) entry.slot}.toList()..sort(),
              ),
            );
          }
          start = minute;
        }
      }

      var protectedMinutes = 0;
      for (final segment in segments) {
        protectedMinutes += segment.minutes;
        protectedMinutes -= _overlap(segment, day.skipped);
        protectedMinutes += _overlap(segment, day.repeated);
      }
      var length = _dayLength;
      final skipped = day.skipped;
      if (skipped != null) {
        length -= skipped.$2 - skipped.$1;
        notes.add(
          SimulationNote(
            SimulationNoteCode.clocksSkipAhead,
            dayIndex: index,
            minuteOfDay: skipped.$1,
            endMinute: skipped.$2,
            minutes: segments.fold<int>(0, (sum, segment) => sum + _overlap(segment, skipped)),
          ),
        );
      }
      final repeated = day.repeated;
      if (repeated != null) {
        length += repeated.$2 - repeated.$1;
        notes.add(
          SimulationNote(
            SimulationNoteCode.clocksFallBack,
            dayIndex: index,
            minuteOfDay: repeated.$1,
            endMinute: repeated.$2,
            minutes: segments.fold<int>(0, (sum, segment) => sum + _overlap(segment, repeated)),
          ),
        );
      }
      simulatedDays.add(
        SimulatedDay(
          weekday: day.weekday,
          lengthMinutes: length,
          protectedMinutes: protectedMinutes,
          segments: segments,
          skipped: skipped,
          repeated: repeated,
        ),
      );
      protectedTotal += protectedMinutes;
      lengthTotal += length;
    }

    var anyCovered = false;
    var anyUncovered = false;
    for (final set in active) {
      if (set == 0) {
        anyUncovered = true;
      } else {
        anyCovered = true;
      }
    }
    if (!anyCovered) {
      notes.add(const SimulationNote(SimulationNoteCode.nothingScheduled));
    } else if (!anyUncovered) {
      notes.add(const SimulationNote(SimulationNoteCode.alwaysOn));
    }

    // A schedule ends while another carries on.
    for (var minute = 1; minute < total; minute++) {
      if (active[minute] == 0 || active[minute] == active[minute - 1]) continue;
      final now = sets[active[minute]];
      final still = {for (final entry in now) entry.id};
      final ended = [
        for (final entry in sets[active[minute - 1]])
          if (!still.contains(entry.id)) entry,
      ];
      if (ended.isEmpty) continue;
      int? until;
      for (var later = minute + 1; later < total; later++) {
        if (active[later] == 0) {
          until = later;
          break;
        }
      }
      for (final entry in ended) {
        notes.add(
          SimulationNote(
            SimulationNoteCode.overlapExtends,
            dayIndex: minute ~/ _dayLength,
            minuteOfDay: minute % _dayLength,
            untilDayIndex: until == null ? null : until ~/ _dayLength,
            untilMinute: until == null ? null : until % _dayLength,
            scheduleId: entry.id,
            continuing: [for (final other in now) other.id],
            sameList: now.any((other) => other.slot == entry.slot),
          ),
        );
      }
    }

    // Short unprotected gaps between two protected stretches.
    var position = 0;
    while (position < total) {
      if (active[position] != 0) {
        position++;
        continue;
      }
      var end = position;
      while (end < total && active[end] == 0) {
        end++;
      }
      if (position > 0 && end < total && end - position < shortGapMinutes) {
        notes.add(
          SimulationNote(
            SimulationNoteCode.shortGap,
            dayIndex: position ~/ _dayLength,
            minuteOfDay: position % _dayLength,
            untilDayIndex: end ~/ _dayLength,
            untilMinute: end % _dayLength,
            minutes: end - position,
          ),
        );
      }
      position = end;
    }

    // Whole-policy observations, made on the policy as it stands today.
    final enabled = policy.liveSchedules;
    for (final schedule in enabled) {
      final others = WeekCoverage();
      for (final other in enabled) {
        // Only schedules that last at least as long can stand in for this
        // one: the policy's own, or the same vow's.
        if (other.id != schedule.id &&
            other.listSlot == schedule.listSlot &&
            (other.owner.isEmpty || other.owner == schedule.owner)) {
          other.windows.forEach(others.insert);
        }
      }
      if (others.isSupersetOf(WeekCoverage.ofWindows(schedule.windows))) {
        notes.add(SimulationNote(SimulationNoteCode.redundantSchedule, scheduleId: schedule.id));
      }
    }
    for (final schedule in enabled) {
      if (policy.itemCount(schedule.listSlot) == 0) {
        notes.add(
          SimulationNote(
            SimulationNoteCode.listEmpty,
            scheduleId: schedule.id,
            slot: schedule.listSlot,
          ),
        );
      }
    }
    final required = ActivityPlanner.activityNames(
      enabled,
      hasBudgets: policy.budgets.isNotEmpty,
    ).length;
    if (required >= capacityWarning) {
      notes.add(SimulationNote(SimulationNoteCode.capacityHigh, count: required));
    }
    // A budget runs out when iOS says so: the days above cannot show it.
    for (final budget in policy.budgets) {
      notes.add(
        SimulationNote(
          SimulationNoteCode.budgetLimit,
          minutes: budget.minutesPerDay,
          slot: budget.slot,
        ),
      );
    }
    // Vows that begin or end on one of the days shown.
    final indexOf = <int, int>{
      for (final (index, day) in days.indexed)
        if (day.day != null) day.day!: index,
    };
    for (final vow in policy.vows) {
      if (vow.committedOn == null || vow.endedEarlyOn != null) continue;
      final starts = indexOf[vow.startDay];
      if (starts != null) {
        notes.add(SimulationNote(SimulationNoteCode.vowStarts, dayIndex: starts, vowId: vow.id));
      }
      final last = vow.lastDay;
      final ends = last == null ? null : indexOf[last];
      if (ends != null) {
        notes.add(SimulationNote(SimulationNoteCode.vowEnds, dayIndex: ends, vowId: vow.id));
      }
    }

    return PolicySimulation(
      days: simulatedDays,
      totalProtectedMinutes: protectedTotal,
      totalMinutes: lengthTotal,
      changes: markers,
      notes: notes,
      activitiesRequired: required,
      activityLimit: PolicyLimits.maxMonitoredActivities,
    );
  }

  /// The live schedules of a policy, in policy order, with their coverage.
  static List<(_ActiveEntry, WeekCoverage)> _coverages(PolicyRules policy) => [
    for (final schedule in policy.schedules)
      if (policy.isLive(schedule))
        (
          _ActiveEntry(schedule.id, schedule.kind, schedule.listSlot),
          WeekCoverage.ofWindows(schedule.windows),
        ),
  ];

  static int _overlap(SimulationSegment segment, (int, int)? range) {
    if (range == null) return 0;
    final from = segment.startMinute > range.$1 ? segment.startMinute : range.$1;
    final to = segment.endMinute < range.$2 ? segment.endMinute : range.$2;
    return to > from ? to - from : 0;
  }
}
