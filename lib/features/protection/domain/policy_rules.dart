import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../../budgets/domain/budget_models.dart';
import '../../schedules/domain/schedule_models.dart';
import '../../schedules/domain/week_coverage.dart';
import '../../vows/domain/vow_models.dart';

/// The part of the policy the strict-mode rules, the evaluator and the
/// simulator read.
@immutable
class PolicyRules {
  const PolicyRules({
    required this.activated,
    required this.strictMode,
    required this.cooldownMinutes,
    required this.denyAppRemoval,
    required this.schedules,
    this.selectionLists = const [],
    this.mainItemCount = 0,
    this.vows = const [],
    this.budgets = const [],
  });

  factory PolicyRules.fromJson(Map<String, Object?> json) {
    final mainCounts = (json['selectionCounts'] as Map<Object?, Object?>?)?.cast<String, Object?>();
    var mainItems = 0;
    for (final count in mainCounts?.values ?? const <Object?>[]) {
      mainItems += count! as int;
    }
    return PolicyRules(
      activated: json['activated']! as bool,
      strictMode: json['strictMode']! as bool,
      cooldownMinutes: json['cooldownMinutes']! as int,
      denyAppRemoval: json['denyAppRemoval']! as bool,
      schedules: [
        for (final schedule in json['schedules']! as List<Object?>)
          FocusSchedule.fromJson((schedule! as Map<Object?, Object?>).cast<String, Object?>()),
      ],
      selectionLists: [
        for (final list in (json['selectionLists'] as List<Object?>?) ?? const <Object?>[])
          SelectionList.fromJson((list! as Map<Object?, Object?>).cast<String, Object?>()),
      ],
      mainItemCount: mainItems,
      vows: [
        for (final vow in (json['vows'] as List<Object?>?) ?? const <Object?>[])
          Vow.fromJson((vow! as Map<Object?, Object?>).cast<String, Object?>()),
      ],
      budgets: [
        for (final budget in (json['budgets'] as List<Object?>?) ?? const <Object?>[])
          UsageBudget.fromJson((budget! as Map<Object?, Object?>).cast<String, Object?>()),
      ],
    );
  }

  final bool activated;
  final bool strictMode;
  final int cooldownMinutes;
  final bool denyAppRemoval;
  final List<FocusSchedule> schedules;

  /// The custom blocked lists. The main list is not among them.
  final List<SelectionList> selectionLists;

  /// Items in the main list. Only the simulator reads this.
  final int mainItemCount;

  /// Commitments, drafts included.
  final List<Vow> vows;

  /// Daily usage budgets, at most one per list.
  final List<UsageBudget> budgets;

  UsageBudget? budgetFor(int slot) {
    for (final budget in budgets) {
      if (budget.slot == slot) return budget;
    }
    return null;
  }

  bool hasList(int slot) =>
      slot == SelectionList.mainSlot || selectionLists.any((list) => list.slot == slot);

  /// Number of items in a list. Zero for a slot that holds no list.
  int itemCount(int slot) {
    if (slot == SelectionList.mainSlot) return mainItemCount;
    for (final list in selectionLists) {
      if (list.slot == slot) return list.itemCount;
    }
    return 0;
  }

  /// "Main list", or the name given to a custom list.
  String listName(int slot) {
    if (slot == SelectionList.mainSlot) return SelectionList.mainName;
    for (final list in selectionLists) {
      if (list.slot == slot) return list.name;
    }
    return 'List $slot';
  }

  Vow? vowWithId(String identifier) {
    for (final vow in vows) {
      if (vow.id == identifier) return vow;
    }
    return null;
  }

  /// Switched on and not part of a draft. Needs no date: see
  /// [Vow.liveSchedules].
  bool isLive(FocusSchedule schedule) {
    if (!schedule.isEnabled) return false;
    final identifier = schedule.vowId;
    if (identifier == null) return true;
    final vow = vowWithId(identifier);
    return vow != null && vow.committedOn != null;
  }

  /// The schedules that count towards what iOS monitors, in policy order.
  List<FocusSchedule> get liveSchedules => [
    for (final schedule in schedules)
      if (isLive(schedule)) schedule,
  ];

  PolicyRules copyWith({
    bool? activated,
    bool? strictMode,
    int? cooldownMinutes,
    bool? denyAppRemoval,
    List<FocusSchedule>? schedules,
    List<SelectionList>? selectionLists,
    List<Vow>? vows,
    List<UsageBudget>? budgets,
  }) => PolicyRules(
    activated: activated ?? this.activated,
    strictMode: strictMode ?? this.strictMode,
    cooldownMinutes: cooldownMinutes ?? this.cooldownMinutes,
    denyAppRemoval: denyAppRemoval ?? this.denyAppRemoval,
    schedules: schedules ?? this.schedules,
    selectionLists: selectionLists ?? this.selectionLists,
    mainItemCount: mainItemCount,
    vows: vows ?? this.vows,
    budgets: budgets ?? this.budgets,
  );

  // --- Calendar coverage ----------------------------------------------------
  //
  // Coverage on real calendar days, which is what vows need: a vow's
  // schedule counts only on the days of its period. Minutes are counted from
  // midnight at the start of 1 January 1970 in wall-clock time, so minute m
  // of day d is d * 1440 + m. For a schedule outside any vow, calendar
  // coverage is the weekly coverage repeated, and every question has the same
  // answer as the weekly one. The shared vectors check that.

  /// Whether a window of [schedule] that starts on [day] is enforced.
  bool isInForce(FocusSchedule schedule, int day) {
    if (!activated || !schedule.isEnabled) return false;
    final identifier = schedule.vowId;
    if (identifier == null) return true;
    final vow = vowWithId(identifier);
    return vow != null && vow.isInForce(day);
  }

  /// Whether [schedule] shields at a minute of a calendar day. A window
  /// belongs to the day it starts on, so one that started the evening before
  /// can still cover the early hours.
  bool covers(FocusSchedule schedule, int day, int minuteOfDay) {
    final previous = day - 1;
    final todayInForce = isInForce(schedule, day);
    final previousInForce = isInForce(schedule, previous);
    if (!todayInForce && !previousInForce) return false;
    for (final window in schedule.windows) {
      final span = window.durationMinutes;
      if (todayInForce &&
          Weekdays.contains(window.weekdayMask, LocalDay.weekday(day)) &&
          minuteOfDay >= window.startMinute &&
          minuteOfDay < window.startMinute + span) {
        return true;
      }
      final shifted = minuteOfDay + WeekCoverage.minutesPerDay;
      if (previousInForce &&
          Weekdays.contains(window.weekdayMask, LocalDay.weekday(previous)) &&
          shifted >= window.startMinute &&
          shifted < window.startMinute + span) {
        return true;
      }
    }
    return false;
  }

  /// The last day on which something in the policy stops being periodic.
  int? get maxBoundedDay {
    int? latest;
    for (final vow in vows) {
      if (vow.committedOn == null) continue;
      final day = vow.lastDay ?? vow.startDay;
      if (latest == null || day > latest) latest = day;
    }
    return latest;
  }

  /// Minutes in [lo, hi) covered by windows of [of] that start on days
  /// [firstDay]...[lastDay]. Index 0 is minute [lo]; a set minute is 1.
  Uint8List calendarBits(
    Iterable<FocusSchedule> of, {
    required int firstDay,
    required int lastDay,
    required int lo,
    required int hi,
  }) {
    final bits = Uint8List(hi > lo ? hi - lo : 0);
    for (final schedule in of) {
      for (var day = firstDay; day <= lastDay; day++) {
        if (!isInForce(schedule, day)) continue;
        final weekday = LocalDay.weekday(day);
        for (final window in schedule.windows) {
          if (!Weekdays.contains(window.weekdayMask, weekday)) continue;
          final start = day * WeekCoverage.minutesPerDay + window.startMinute;
          final from = start > lo ? start : lo;
          final end = start + window.durationMinutes;
          final to = end < hi ? end : hi;
          if (from < to) bits.fillRange(from - lo, to - lo, 1);
        }
      }
    }
    return bits;
  }
}
