import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../../schedules/domain/schedule_models.dart';
import '../../schedules/domain/schedule_validator.dart';

/// A calendar day as a number: days since 1 January 1970, in whatever time
/// zone the day was read in. Mirrors the native `LocalDay`; the Python
/// reference that writes the shared vectors counts days the same way.
abstract final class LocalDay {
  /// The day a local date and time falls on.
  static int of(DateTime local) => number(local.year, local.month, local.day);

  static int number(int year, int month, int day) =>
      DateTime.utc(year, month, day).difference(DateTime.utc(1970)).inDays;

  /// Monday-based weekday index, 0...6. 1 January 1970 was a Thursday.
  static int weekday(int day) => (day + 3) % 7;

  /// Local midnight at the start of [day].
  static DateTime start(int day) {
    final utc = DateTime.utc(1970).add(Duration(days: day));
    return DateTime(utc.year, utc.month, utc.day);
  }
}

/// How a vow treats a change that would weaken it, from the gentlest to the
/// strictest. The same names, in the same order, as the native `VowMode`.
enum VowMode {
  /// Pauses and reflection. A weakening change applies at once.
  mindful,

  /// Scheduled blocking. A weakening change may wait for a delay the user
  /// chose, or apply at once.
  focus,

  /// Strict commitment. A weakening change always waits for the vow's delay,
  /// whatever strict mode says.
  vow;

  String get displayName => switch (this) {
    VowMode.mindful => 'Mindful',
    VowMode.focus => 'Focus',
    VowMode.vow => 'Vow',
  };

  /// One sentence on what the mode does with a change that weakens it.
  String get explanation => switch (this) {
    VowMode.mindful => 'Changes apply straight away. Shields still ask you to pause.',
    VowMode.focus => 'Changes that weaken it can wait for a delay you choose, or apply at once.',
    VowMode.vow => 'Changes that weaken it always wait for its delay. It cannot be skipped.',
  };

  /// Whether a vow in this mode may have a change delay at all.
  bool get allowsCooldown => this != VowMode.mindful;

  /// Whether a vow in this mode must have one.
  bool get requiresCooldown => this == VowMode.vow;

  static VowMode? tryParse(String name) {
    for (final mode in VowMode.values) {
      if (mode.name == name) return mode;
    }
    return null;
  }
}

/// Where a vow stands today. Worked out by the engine, never stored. The
/// same names, in the same order, as the native `VowState`.
enum VowState {
  draft,
  scheduled,
  active,
  changePending,
  completed,
  recoveryPending,
  interrupted;

  String get label => switch (this) {
    VowState.draft => 'Draft',
    VowState.scheduled => 'Starts later',
    VowState.active => 'In force',
    VowState.changePending => 'Change waiting',
    VowState.completed => 'Completed',
    VowState.recoveryPending => 'Ending early',
    VowState.interrupted => 'Ended early',
  };

  /// The vow can no longer shield anything new.
  bool get isFinished => this == VowState.completed || this == VowState.interrupted;
}

/// A commitment: a period of days, a mode, a change delay of its own and the
/// schedules that belong to it (those whose `vowId` is its [id]).
///
/// Mirrors the native `Vow`. Only [name], [motivation], [mode], the days and
/// [cooldownMinutes] are the user's to choose. [committedOn], [endedEarlyOn]
/// and [archivedSchedules] are recorded by the engine.
@immutable
class Vow {
  const Vow({
    required this.id,
    required this.name,
    required this.mode,
    required this.startDay,
    required this.cooldownMinutes,
    this.motivation = '',
    this.lastDay,
    this.committedOn,
    this.endedEarlyOn,
    this.archivedSchedules = const [],
  });

  /// Throws [ScheduleValidationException] (`invalid_vow_mode`) for a mode
  /// this version does not know, as the native decoder refuses one.
  factory Vow.fromJson(Map<String, Object?> json) {
    final mode = VowMode.tryParse(json['mode']! as String);
    if (mode == null) {
      throw const ScheduleValidationException(
        'invalid_vow_mode',
        'That is not a mode ScrollVow knows.',
      );
    }
    return Vow(
      id: json['id']! as String,
      name: json['name']! as String,
      motivation: (json['motivation'] as String?) ?? '',
      mode: mode,
      startDay: json['startDay']! as int,
      lastDay: json['lastDay'] as int?,
      cooldownMinutes: json['cooldownMinutes']! as int,
      committedOn: json['committedOn'] as int?,
      endedEarlyOn: json['endedEarlyOn'] as int?,
      archivedSchedules: [
        for (final schedule in (json['archivedSchedules'] as List<Object?>?) ?? const <Object?>[])
          FocusSchedule.fromJson((schedule! as Map<Object?, Object?>).cast<String, Object?>()),
      ],
    );
  }

  final String id;
  final String name;

  /// The user's own reason. Private: never logged, never in diagnostics.
  final String motivation;
  final VowMode mode;

  /// The first day, inclusive.
  final int startDay;

  /// The last day, inclusive. `null` is open-ended.
  final int? lastDay;

  /// How long a change that weakens the vow waits. Zero for Mindful.
  final int cooldownMinutes;

  /// The day the vow was made. `null` for a draft.
  final int? committedOn;

  /// The day an early end took effect. Windows that start on it or later no
  /// longer belong to the vow.
  final int? endedEarlyOn;

  /// Schedules filed away after the vow finished, kept for its history.
  final List<FocusSchedule> archivedSchedules;

  bool get isDraft => committedOn == null;

  /// Ended early, or past its last day.
  bool isFinished(int today) {
    final last = lastDay;
    return endedEarlyOn != null || (last != null && last < today);
  }

  /// The last day a window of the vow can start on, if the vow has one.
  int? get lastInForceDay {
    final last = lastDay;
    final ended = endedEarlyOn;
    if (ended == null) return last;
    return last == null || ended - 1 < last ? ended - 1 : last;
  }

  /// Whether windows that start on [day] belong to the vow's period.
  bool isInForce(int day) {
    final last = lastDay;
    final ended = endedEarlyOn;
    if (committedOn == null || day < startDay) return false;
    if (last != null && day > last) return false;
    if (ended != null && day >= ended) return false;
    return true;
  }

  /// Number of days the vow names, or `null` when it is open-ended.
  int? get lengthInDays {
    final last = lastDay;
    return last == null ? null : last - startDay + 1;
  }

  static const Object _unchanged = Object();

  /// A copy with some fields replaced. The nullable fields take `null` to
  /// clear them, so they are passed as [Object?] with a marker for "keep".
  Vow copyWith({
    String? name,
    String? motivation,
    VowMode? mode,
    int? startDay,
    Object? lastDay = _unchanged,
    int? cooldownMinutes,
    Object? committedOn = _unchanged,
    Object? endedEarlyOn = _unchanged,
    List<FocusSchedule>? archivedSchedules,
  }) => Vow(
    id: id,
    name: name ?? this.name,
    motivation: motivation ?? this.motivation,
    mode: mode ?? this.mode,
    startDay: startDay ?? this.startDay,
    lastDay: identical(lastDay, _unchanged) ? this.lastDay : lastDay as int?,
    cooldownMinutes: cooldownMinutes ?? this.cooldownMinutes,
    committedOn: identical(committedOn, _unchanged) ? this.committedOn : committedOn as int?,
    endedEarlyOn: identical(endedEarlyOn, _unchanged) ? this.endedEarlyOn : endedEarlyOn as int?,
    archivedSchedules: archivedSchedules ?? this.archivedSchedules,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'motivation': motivation,
    'mode': mode.name,
    'startDay': startDay,
    'lastDay': ?lastDay,
    'cooldownMinutes': cooldownMinutes,
    'committedOn': ?committedOn,
    'endedEarlyOn': ?endedEarlyOn,
    'archivedSchedules': [for (final schedule in archivedSchedules) schedule.toJson()],
  };

  /// Schedules that are switched on and not part of a draft: the ones that
  /// count towards what iOS monitors. Needs no date. A schedule of a vow that
  /// has ended still counts until the vow is settled, which errs towards
  /// keeping protection.
  static List<FocusSchedule> liveSchedules(Iterable<FocusSchedule> schedules, Iterable<Vow> vows) {
    final made = {
      for (final vow in vows)
        if (vow.committedOn != null) vow.id,
    };
    return [
      for (final schedule in schedules)
        if (schedule.isEnabled && (schedule.vowId == null || made.contains(schedule.vowId)))
          schedule,
    ];
  }

  static const ListEquality<FocusSchedule> _scheduleEquality = ListEquality<FocusSchedule>();

  @override
  bool operator ==(Object other) =>
      other is Vow &&
      other.id == id &&
      other.name == name &&
      other.motivation == motivation &&
      other.mode == mode &&
      other.startDay == startDay &&
      other.lastDay == lastDay &&
      other.cooldownMinutes == cooldownMinutes &&
      other.committedOn == committedOn &&
      other.endedEarlyOn == endedEarlyOn &&
      _scheduleEquality.equals(other.archivedSchedules, archivedSchedules);

  @override
  int get hashCode => Object.hash(
    id,
    name,
    motivation,
    mode,
    startDay,
    lastDay,
    cooldownMinutes,
    committedOn,
    endedEarlyOn,
    _scheduleEquality.hash(archivedSchedules),
  );

  /// Without the name or motivation, which are the user's own words.
  @override
  String toString() =>
      'Vow($id, ${mode.name}, $startDay-${lastDay ?? 'open'}, '
      'made: $committedOn, ended: $endedEarlyOn)';
}
