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

  /// Validates a whole set of schedules together with the blocked lists they
  /// point at and the change delay.
  static void validatePolicy(
    List<FocusSchedule> schedules, {
    required int cooldownMinutes,
    List<SelectionList> lists = const [],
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
    final known = {SelectionList.mainSlot, for (final list in lists) list.slot};
    for (final schedule in schedules) {
      validateSchedule(schedule);
      if (!known.contains(schedule.listSlot)) {
        throw const ScheduleValidationException(
          'unknown_selection_list',
          'That blocked list no longer exists.',
        );
      }
    }
    validateCooldown(cooldownMinutes);

    final required = ActivityPlanner.plan(schedules).length;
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
