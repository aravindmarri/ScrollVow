import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

/// A protection source. Each kind owns its own native ManagedSettings store.
enum ScheduleKind {
  office,
  sleep,
  study,
  gym,
  custom;

  String get displayName => switch (this) {
    ScheduleKind.office => 'Office hours',
    ScheduleKind.sleep => 'Sleep',
    ScheduleKind.study => 'Study',
    ScheduleKind.gym => 'Gym',
    ScheduleKind.custom => 'Focus',
  };

  static ScheduleKind fromName(String name) => ScheduleKind.values.firstWhere(
    (kind) => kind.name == name,
    orElse: () => ScheduleKind.custom,
  );
}

/// Weekday helpers. Index 0 is Monday, 6 is Sunday; masks use one bit per day.
abstract final class Weekdays {
  static const int all = 0x7F;
  static const int workdays = 0x1F;
  static const int weekend = 0x60;

  static const List<String> shortNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const List<String> longNames = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];
  static const List<String> initials = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

  static int maskOf(Iterable<int> indexes) => indexes.fold(0, (mask, index) => mask | (1 << index));

  static List<int> indexesOf(int mask) => [
    for (var index = 0; index < 7; index++)
      if (mask & (1 << index) != 0) index,
  ];

  static bool contains(int mask, int index) => mask & (1 << index) != 0;

  /// "Every day", "Weekdays", "Weekends" or a list such as "Mon, Wed, Fri".
  static String describe(int mask) {
    if (mask == all) return 'Every day';
    if (mask == workdays) return 'Weekdays';
    if (mask == weekend) return 'Weekends';
    return indexesOf(mask).map((index) => shortNames[index]).join(', ');
  }
}

/// A recurring window of protected time in local wall-clock minutes.
///
/// [weekdayMask] refers to the day the window *starts*. When [endMinute] is
/// less than or equal to [startMinute] the window runs into the next day;
/// equal values mean a full 24 hours.
@immutable
class ScheduleWindow {
  const ScheduleWindow({
    required this.weekdayMask,
    required this.startMinute,
    required this.endMinute,
  });

  factory ScheduleWindow.fromJson(Map<String, Object?> json) => ScheduleWindow(
    weekdayMask: json['weekdayMask']! as int,
    startMinute: json['startMinute']! as int,
    endMinute: json['endMinute']! as int,
  );

  static const int minutesPerDay = 1440;

  final int weekdayMask;
  final int startMinute;
  final int endMinute;

  int get durationMinutes {
    final raw = (endMinute - startMinute) % minutesPerDay;
    return raw == 0 ? minutesPerDay : raw;
  }

  bool get crossesMidnight => startMinute + durationMinutes > minutesPerDay;

  List<int> get weekdayIndexes => Weekdays.indexesOf(weekdayMask);

  ScheduleWindow copyWith({int? weekdayMask, int? startMinute, int? endMinute}) => ScheduleWindow(
    weekdayMask: weekdayMask ?? this.weekdayMask,
    startMinute: startMinute ?? this.startMinute,
    endMinute: endMinute ?? this.endMinute,
  );

  Map<String, Object?> toJson() => {
    'weekdayMask': weekdayMask,
    'startMinute': startMinute,
    'endMinute': endMinute,
  };

  @override
  bool operator ==(Object other) =>
      other is ScheduleWindow &&
      other.weekdayMask == weekdayMask &&
      other.startMinute == startMinute &&
      other.endMinute == endMinute;

  @override
  int get hashCode => Object.hash(weekdayMask, startMinute, endMinute);

  @override
  String toString() => 'ScheduleWindow($weekdayMask, $startMinute-$endMinute)';
}

@immutable
class FocusSchedule {
  const FocusSchedule({
    required this.id,
    required this.name,
    required this.kind,
    required this.isEnabled,
    required this.windows,
  });

  factory FocusSchedule.fromJson(Map<String, Object?> json) => FocusSchedule(
    id: json['id']! as String,
    name: json['name']! as String,
    kind: ScheduleKind.fromName(json['kind']! as String),
    isEnabled: json['isEnabled']! as bool,
    windows: [
      for (final window in json['windows']! as List<Object?>)
        ScheduleWindow.fromJson((window! as Map<Object?, Object?>).cast<String, Object?>()),
    ],
  );

  final String id;
  final String name;
  final ScheduleKind kind;
  final bool isEnabled;
  final List<ScheduleWindow> windows;

  FocusSchedule copyWith({
    String? id,
    String? name,
    ScheduleKind? kind,
    bool? isEnabled,
    List<ScheduleWindow>? windows,
  }) => FocusSchedule(
    id: id ?? this.id,
    name: name ?? this.name,
    kind: kind ?? this.kind,
    isEnabled: isEnabled ?? this.isEnabled,
    windows: windows ?? this.windows,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'kind': kind.name,
    'isEnabled': isEnabled,
    'windows': [for (final window in windows) window.toJson()],
  };

  static const ListEquality<ScheduleWindow> _windowEquality = ListEquality<ScheduleWindow>();

  @override
  bool operator ==(Object other) =>
      other is FocusSchedule &&
      other.id == id &&
      other.name == name &&
      other.kind == kind &&
      other.isEnabled == isEnabled &&
      _windowEquality.equals(other.windows, windows);

  @override
  int get hashCode => Object.hash(id, name, kind, isEnabled, _windowEquality.hash(windows));

  @override
  String toString() => 'FocusSchedule($id, $name, ${kind.name}, enabled: $isEnabled, $windows)';
}
