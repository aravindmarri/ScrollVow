import 'package:meta/meta.dart';

/// What iOS allows ScrollVow to do with calendars. Mirrors the native
/// `CalendarReader.Access`.
enum CalendarAccess {
  notDetermined,
  restricted,
  denied,
  fullAccess,
  writeOnly;

  bool get canRead => this == CalendarAccess.fullAccess;

  /// iOS shows its prompt only before the first answer. After that, access is
  /// changed in the Settings app.
  bool get canAsk => this == CalendarAccess.notDetermined;
}

/// A calendar on the device.
@immutable
class DeviceCalendar {
  const DeviceCalendar({required this.id, required this.title, required this.source});

  final String id;
  final String title;

  /// The account it belongs to, such as "iCloud".
  final String source;

  @override
  bool operator ==(Object other) =>
      other is DeviceCalendar && other.id == id && other.title == title && other.source == source;

  @override
  int get hashCode => Object.hash(id, title, source);
}

/// One occurrence of a calendar event. Each occurrence of a repeating event
/// is its own, with its own [key].
///
/// Read from the calendar while the app runs and never stored: only the keys
/// of occurrences the user leaves out are kept, so that they stay left out.
@immutable
class CalendarOccurrence {
  const CalendarOccurrence({
    required this.key,
    required this.calendarId,
    required this.title,
    required this.start,
    required this.end,
    this.isAllDay = false,
    this.isRecurring = false,
  });

  final String key;
  final String calendarId;
  final String title;
  final DateTime start;
  final DateTime end;
  final bool isAllDay;
  final bool isRecurring;

  @override
  bool operator ==(Object other) =>
      other is CalendarOccurrence &&
      other.key == key &&
      other.calendarId == calendarId &&
      other.title == title &&
      other.start == start &&
      other.end == end &&
      other.isAllDay == isAllDay &&
      other.isRecurring == isRecurring;

  @override
  int get hashCode => Object.hash(key, calendarId, title, start, end, isAllDay, isRecurring);
}
