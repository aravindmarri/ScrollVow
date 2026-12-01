import '../../budgets/domain/budget_models.dart';
import '../../vows/domain/vow_models.dart';
import 'schedule_models.dart';

/// Hard limits. Several mirror limits imposed by iOS itself; the native
/// `PolicyLimits` is authoritative and these values must match it.
abstract final class PolicyLimits {
  static const int maxSchedules = 16;
  static const int maxWindowsPerSchedule = 8;

  /// DeviceActivity rejects intervals shorter than fifteen minutes.
  static const int minWindowMinutes = 15;

  /// DeviceActivity monitors at most twenty activities per app.
  static const int maxMonitoredActivities = 20;
  static const int maxNameLength = 40;
  static const int defaultCooldownMinutes = 24 * 60;
  static const int minCooldownMinutes = 60;
  static const int maxCooldownMinutes = 7 * 24 * 60;

  /// Forgotten-PIN recovery never completes faster than this.
  static const int pinRecoveryMinimumMinutes = 72 * 60;

  /// Blocked lists besides the main one. Each has its own native shield store.
  static const int maxCustomLists = 8;
  static const int maxListNameLength = 30;

  /// The change delays offered in Settings, in minutes.
  static const List<int> cooldownChoices = [60, 240, 720, 1440, 2880, 4320, 10080];

  /// Commitments, draft or made, that the policy can hold at once.
  static const int maxVows = 12;
  static const int maxMotivationLength = 280;

  /// The longest period a vow can name. An open-ended vow has no end.
  static const int maxVowDays = 365;

  /// A vow can be made to start at most this many days ahead.
  static const int maxVowLeadDays = 365;

  /// Every day number in a vow lies in 0...[lastDayNumber] (1 January 2243).
  static const int lastDayNumber = 100000;

  /// No search over the calendar looks further ahead than this many days.
  /// A vow made through the operations always ends within it.
  static const int horizonDays = maxVowLeadDays + maxVowDays + 7;

  /// A daily usage budget, in whole minutes.
  static const int minBudgetMinutes = 5;
  static const int maxBudgetMinutes = 720;
}

/// A rule the proposed schedule or policy breaks. [code] is the same stable
/// code the native validator reports.
class ScheduleValidationException implements Exception {
  const ScheduleValidationException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'ScheduleValidationException($code)';
}

abstract final class ScheduleValidator {
  static void validateWindow(ScheduleWindow window) {
    if (window.weekdayMask == 0) {
      throw const ScheduleValidationException(
        'no_weekdays',
        'Choose at least one day for every time window.',
      );
    }
    if (window.weekdayMask < 0 || window.weekdayMask > Weekdays.all) {
      throw const ScheduleValidationException(
        'invalid_weekday_mask',
        'A time window refers to a day that does not exist.',
      );
    }
    const day = ScheduleWindow.minutesPerDay;
    if (window.startMinute < 0 ||
        window.startMinute >= day ||
        window.endMinute < 0 ||
        window.endMinute >= day) {
      throw const ScheduleValidationException(
        'invalid_time',
        'A time window has a start or end outside the day.',
      );
    }
    if (window.durationMinutes < PolicyLimits.minWindowMinutes) {
      throw const ScheduleValidationException(
        'window_too_short',
        'iOS cannot monitor windows shorter than ${PolicyLimits.minWindowMinutes} minutes.',
      );
    }
  }

  static void validateSchedule(FocusSchedule schedule) {
    if (schedule.id.isEmpty || schedule.id.length > 64) {
      throw const ScheduleValidationException(
        'invalid_identifier',
        'The schedule has no valid identifier.',
      );
    }
    final name = schedule.name.trim();
    if (name.isEmpty) {
      throw const ScheduleValidationException('empty_name', 'Give the schedule a name.');
    }
    if (name.length > PolicyLimits.maxNameLength) {
      throw const ScheduleValidationException(
        'name_too_long',
        'Schedule names can be at most ${PolicyLimits.maxNameLength} characters.',
      );
    }
    if (schedule.windows.isEmpty) {
      throw const ScheduleValidationException('no_windows', 'Add at least one time window.');
    }
    if (schedule.windows.length > PolicyLimits.maxWindowsPerSchedule) {
      throw const ScheduleValidationException(
        'too_many_windows',
        'A schedule can have at most ${PolicyLimits.maxWindowsPerSchedule} time windows.',
      );
    }
    schedule.windows.forEach(validateWindow);
  }

  static void validateCooldown(int minutes) {
    if (minutes < PolicyLimits.minCooldownMinutes || minutes > PolicyLimits.maxCooldownMinutes) {
      throw const ScheduleValidationException(
        'cooldown_out_of_range',
        'The change delay must be between 1 hour and 7 days.',
      );
    }
  }

  static void validateListName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw const ScheduleValidationException('empty_list_name', 'Give the list a name.');
    }
    if (trimmed.length > PolicyLimits.maxListNameLength) {
      throw const ScheduleValidationException(
        'list_name_too_long',
        'List names can be at most ${PolicyLimits.maxListNameLength} characters.',
      );
    }
  }

  /// The rules for the set of custom blocked lists as a whole.
  static void validateLists(List<SelectionList> lists) {
    if (lists.length > PolicyLimits.maxCustomLists) {
      throw const ScheduleValidationException(
        'too_many_lists',
        'You can have at most ${PolicyLimits.maxCustomLists} blocked lists besides the main one.',
      );
    }
    for (final list in lists) {
      if (list.slot < 1 || list.slot > PolicyLimits.maxCustomLists) {
        throw const ScheduleValidationException(
          'invalid_list_slot',
          'A blocked list has no valid place to be stored.',
        );
      }
      validateListName(list.name);
    }
    if (lists.map((list) => list.slot).toSet().length != lists.length) {
      throw const ScheduleValidationException(
        'duplicate_list_slot',
        'Two blocked lists share the same place.',
      );
    }
    // Names are compared without regard to case or surrounding space.
    if (lists.map((list) => list.name.trim().toLowerCase()).toSet().length != lists.length) {
      throw const ScheduleValidationException(
        'duplicate_list_name',
        'Another list already has that name.',
      );
    }
  }

  /// The rules for the vows as a whole. Dates relative to today are checked
  /// by the operations that need them, which know what today is.
  static void validateVows(List<Vow> vows) {
    if (vows.length > PolicyLimits.maxVows) {
      throw const ScheduleValidationException(
        'too_many_vows',
        'You can have at most ${PolicyLimits.maxVows} vows. Delete a finished one first.',
      );
    }
    for (final vow in vows) {
      if (vow.id.isEmpty || vow.id.length > 64) {
        throw const ScheduleValidationException(
          'invalid_vow_identifier',
          'The vow has no valid identifier.',
        );
      }
      final name = vow.name.trim();
      if (name.isEmpty) {
        throw const ScheduleValidationException('empty_vow_name', 'Give the vow a name.');
      }
      if (name.length > PolicyLimits.maxNameLength) {
        throw const ScheduleValidationException(
          'vow_name_too_long',
          'Vow names can be at most ${PolicyLimits.maxNameLength} characters.',
        );
      }
      if (vow.motivation.trim().length > PolicyLimits.maxMotivationLength) {
        throw const ScheduleValidationException(
          'motivation_too_long',
          'Keep your reason to ${PolicyLimits.maxMotivationLength} characters.',
        );
      }
      final minutes = vow.cooldownMinutes;
      final inRange =
          minutes >= PolicyLimits.minCooldownMinutes && minutes <= PolicyLimits.maxCooldownMinutes;
      // Mindful asks for no delay; Vow insists on one; Focus may have one.
      final allowed = switch (vow.mode) {
        VowMode.mindful => minutes == 0,
        VowMode.focus => minutes == 0 || inRange,
        VowMode.vow => inRange,
      };
      if (!allowed) {
        throw const ScheduleValidationException(
          'invalid_vow_cooldown',
          'Mindful vows have no delay, Focus vows may have one of 1 hour to 7 days, and Vow '
              'mode needs one of 1 hour to 7 days.',
        );
      }
      final days = [vow.startDay, vow.lastDay, vow.committedOn, vow.endedEarlyOn];
      if (days.any((day) => day != null && (day < 0 || day > PolicyLimits.lastDayNumber))) {
        throw _invalidPeriod;
      }
      final last = vow.lastDay;
      if (last != null) {
        if (last < vow.startDay) throw _invalidPeriod;
        if (last - vow.startDay + 1 > PolicyLimits.maxVowDays) {
          throw const ScheduleValidationException(
            'vow_too_long',
            'A vow can last at most ${PolicyLimits.maxVowDays} days. For longer, make it '
                'open-ended.',
          );
        }
      }
    }
    if (vows.map((vow) => vow.id).toSet().length != vows.length) {
      throw const ScheduleValidationException(
        'duplicate_vow_id',
        'Two vows share the same identifier.',
      );
    }
  }

  static const ScheduleValidationException _invalidPeriod = ScheduleValidationException(
    'invalid_vow_period',
    'A vow cannot end before it starts.',
  );

  /// Validates a whole set of schedules together with the blocked lists they
  /// point at, the vows they belong to, the daily budgets and the change
  /// delay.
  static void validatePolicy(
    List<FocusSchedule> schedules, {
    required int cooldownMinutes,
    List<SelectionList> lists = const [],
    List<Vow> vows = const [],
    List<UsageBudget> budgets = const [],
  }) {
    if (schedules.length > PolicyLimits.maxSchedules) {
      throw const ScheduleValidationException(
        'too_many_schedules',
        'You can have at most ${PolicyLimits.maxSchedules} schedules.',
      );
    }
    if (schedules.map((schedule) => schedule.id).toSet().length != schedules.length) {
      throw const ScheduleValidationException(
        'duplicate_schedule_id',
        'Two schedules share the same identifier.',
      );
    }
    validateLists(lists);
    validateVows(vows);
    final known = {SelectionList.mainSlot, for (final list in lists) list.slot};
    final vowIds = {for (final vow in vows) vow.id};
    for (final schedule in schedules) {
      validateSchedule(schedule);
      if (!known.contains(schedule.listSlot)) {
        throw const ScheduleValidationException(
          'unknown_selection_list',
          'That blocked list no longer exists.',
        );
      }
      final vowId = schedule.vowId;
      if (vowId != null && !vowIds.contains(vowId)) {
        throw const ScheduleValidationException(
          'unknown_vow',
          'A schedule belongs to a vow that does not exist.',
        );
      }
    }
    for (final budget in budgets) {
      if (!known.contains(budget.slot)) {
        throw const ScheduleValidationException(
          'unknown_selection_list',
          'That blocked list no longer exists.',
        );
      }
      if (budget.minutesPerDay < PolicyLimits.minBudgetMinutes ||
          budget.minutesPerDay > PolicyLimits.maxBudgetMinutes) {
        throw const ScheduleValidationException(
          'invalid_budget',
          'A daily limit must be between ${PolicyLimits.minBudgetMinutes} minutes and '
              '${PolicyLimits.maxBudgetMinutes ~/ 60} hours.',
        );
      }
    }
    if (budgets.map((budget) => budget.slot).toSet().length != budgets.length) {
      throw const ScheduleValidationException(
        'duplicate_budget',
        'A list can have only one daily limit.',
      );
    }
    validateCooldown(cooldownMinutes);

    // Schedules of a draft are planned for nothing.
    final required = ActivityPlanner.activityNames(
      Vow.liveSchedules(schedules, vows),
      hasBudgets: budgets.isNotEmpty,
    ).length;
    if (required > PolicyLimits.maxMonitoredActivities) {
      throw ScheduleValidationException(
        'too_many_activities',
        'These schedules need $required distinct start/end time pairs, but iOS can monitor at '
            'most ${PolicyLimits.maxMonitoredActivities}. Reuse the same times on more days, or '
            'remove a window.',
      );
    }
  }

  /// The first problem with [schedule], or `null` when it is valid.
  static ScheduleValidationException? problemWith(FocusSchedule schedule) {
    try {
      validateSchedule(schedule);
      return null;
    } on ScheduleValidationException catch (error) {
      return error;
    }
  }
}

/// Mirrors the native `ActivityPlanner`: one DeviceActivity registration per
/// distinct start/end pair, registered as a daily repeating interval.
abstract final class ActivityPlanner {
  static const String activityPrefix = 'sv.w.';

  /// The one daily activity that carries every budget, as its events.
  static const String budgetActivity = 'sv.b.daily';

  /// Every activity a policy needs, by name: the windows of [liveSchedules],
  /// sorted, then the budget activity when there are budgets.
  static List<String> activityNames(
    Iterable<FocusSchedule> liveSchedules, {
    required bool hasBudgets,
  }) => [...plan(liveSchedules), if (hasBudgets) budgetActivity];

  static List<String> plan(Iterable<FocusSchedule> schedules) {
    final pairs = <(int, int)>{};
    for (final schedule in schedules) {
      if (!schedule.isEnabled) continue;
      for (final window in schedule.windows) {
        pairs.add(_monitoredPair(window));
      }
    }
    final sorted = pairs.toList()
      ..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
    return [for (final (start, end) in sorted) '$activityPrefix${_pad(start)}.${_pad(end)}'];
  }

  static (int, int) _monitoredPair(ScheduleWindow window) {
    const day = ScheduleWindow.minutesPerDay;
    if (window.durationMinutes == day) {
      // A zero-length daily interval cannot be expressed; register one that is
      // a single minute short. See the native implementation for why this is
      // still correct.
      return (window.startMinute, (window.startMinute + day - 1) % day);
    }
    return (window.startMinute, window.endMinute);
  }

  static String _pad(int minute) => minute.toString().padLeft(4, '0');
}
