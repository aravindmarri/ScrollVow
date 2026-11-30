import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/features/schedules/domain/schedule_models.dart';

/// Shared test data.
abstract final class Fixtures {
  /// Monday 2 March 2026, 10:00 local time: inside office hours.
  static final DateTime mondayMorning = DateTime(2026, 3, 2, 10);

  /// Monday 2 March 2026, 20:00 local time: between office hours and sleep.
  static final DateTime mondayEvening = DateTime(2026, 3, 2, 20);

  static const FocusSchedule office = FocusSchedule(
    id: 'office',
    name: 'Office hours',
    kind: ScheduleKind.office,
    isEnabled: true,
    windows: [ScheduleWindow(weekdayMask: Weekdays.workdays, startMinute: 540, endMinute: 1020)],
  );

  static const FocusSchedule sleep = FocusSchedule(
    id: 'sleep',
    name: 'Sleep',
    kind: ScheduleKind.sleep,
    isEnabled: true,
    windows: [ScheduleWindow(weekdayMask: Weekdays.all, startMinute: 1380, endMinute: 420)],
  );

  static const FocusSchedule shorterOffice = FocusSchedule(
    id: 'office',
    name: 'Office hours',
    kind: ScheduleKind.office,
    isEnabled: true,
    windows: [ScheduleWindow(weekdayMask: Weekdays.workdays, startMinute: 600, endMinute: 1020)],
  );

  static const FocusSchedule longerOffice = FocusSchedule(
    id: 'office',
    name: 'Office hours',
    kind: ScheduleKind.office,
    isEnabled: true,
    windows: [ScheduleWindow(weekdayMask: Weekdays.workdays, startMinute: 480, endMinute: 1080)],
  );

  /// A blocked list of its own, in the first slot after the main list.
  static const SelectionList social = SelectionList(slot: 1, name: 'Social', applicationCount: 2);

  /// Weekday evenings, 18:00 to 21:00, shielding [social] and not the main
  /// list.
  static const FocusSchedule evening = FocusSchedule(
    id: 'evening',
    name: 'Evening',
    kind: ScheduleKind.custom,
    isEnabled: true,
    windows: [ScheduleWindow(weekdayMask: Weekdays.workdays, startMinute: 1080, endMinute: 1260)],
    selectionSlot: 1,
  );

  static const SelectionSummary selection = SelectionSummary(
    applicationCount: 3,
    categoryCount: 1,
    webDomainCount: 2,
  );

  static const EnvironmentInfo environment = EnvironmentInfo(
    osVersion: 'test',
    appVersion: '0.1.0',
    buildNumber: '1',
    isSimulator: false,
    appGroupAvailable: true,
    protectedDataDirectory: '',
    diagnosticsEnabled: false,
    reminderMinutes: 0,
    notificationsAuthorized: true,
    aiEnabled: false,
  );
}
