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

/// A named set of apps, categories and websites that schedules can shield.
///
/// Only the name and the counts exist in Dart. The tokens stay in the native
/// token store, filed under [slot]. The main list (slot 0) always exists and
/// is not represented by a [SelectionList].
@immutable
class SelectionList {
  const SelectionList({
    required this.slot,
    required this.name,
    this.applicationCount = 0,
    this.categoryCount = 0,
    this.webDomainCount = 0,
  });

  factory SelectionList.fromJson(Map<String, Object?> json) {
    final counts = (json['counts']! as Map<Object?, Object?>).cast<String, Object?>();
    return SelectionList(
      slot: json['slot']! as int,
      name: json['name']! as String,
      applicationCount: counts['applications']! as int,
      categoryCount: counts['categories']! as int,
      webDomainCount: counts['webDomains']! as int,
    );
  }

  /// The slot of the main list.
  static const int mainSlot = 0;

  /// What the main list is called wherever lists are named.
  static const String mainName = 'Main list';

  /// 1...[PolicyLimits.maxCustomLists].
  final int slot;
  final String name;
  final int applicationCount;
  final int categoryCount;
  final int webDomainCount;

  int get itemCount => applicationCount + categoryCount + webDomainCount;

  SelectionList copyWith({
    String? name,
    int? applicationCount,
    int? categoryCount,
    int? webDomainCount,
  }) => SelectionList(
    slot: slot,
    name: name ?? this.name,
    applicationCount: applicationCount ?? this.applicationCount,
    categoryCount: categoryCount ?? this.categoryCount,
    webDomainCount: webDomainCount ?? this.webDomainCount,
  );

  @override
  bool operator ==(Object other) =>
      other is SelectionList &&
      other.slot == slot &&
      other.name == name &&
      other.applicationCount == applicationCount &&
      other.categoryCount == categoryCount &&
      other.webDomainCount == webDomainCount;

  @override
  int get hashCode => Object.hash(slot, name, applicationCount, categoryCount, webDomainCount);

  @override
  String toString() => 'SelectionList($slot, $name, $itemCount items)';
}

@immutable
class FocusSchedule {
  const FocusSchedule({
    required this.id,
    required this.name,
    required this.kind,
    required this.isEnabled,
    required this.windows,
    this.selectionSlot,
    this.vowId,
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
    selectionSlot: json['selectionSlot'] as int?,
    vowId: json['vowId'] as String?,
  );

  final String id;
  final String name;
  final ScheduleKind kind;
  final bool isEnabled;
  final List<ScheduleWindow> windows;

  /// The blocked list this schedule shields. `null` is the main list.
  final int? selectionSlot;

  /// The slot as a number: 0 for the main list.
  int get listSlot => selectionSlot ?? SelectionList.mainSlot;

  /// The vow this schedule belongs to. `null` follows the policy's own
  /// rules (strict mode and its change delay).
  final String? vowId;

  /// Whose rules the schedule follows: its vow, or "" for the policy's own.
  String get owner => vowId ?? '';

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
    selectionSlot: selectionSlot,
    vowId: vowId,
  );

  /// The same schedule shielding another list. Slot 0, like `null`, is the
  /// main list and is stored as `null`.
  FocusSchedule onList(int? slot) => FocusSchedule(
    id: id,
    name: name,
    kind: kind,
    isEnabled: isEnabled,
    windows: windows,
    selectionSlot: slot == null || slot == SelectionList.mainSlot ? null : slot,
    vowId: vowId,
  );

  /// The same schedule belonging to a vow, or with `null` or "" to the
  /// policy's own rules. "" is stored as `null`.
  FocusSchedule inVow(String? identifier) => FocusSchedule(
    id: id,
    name: name,
    kind: kind,
    isEnabled: isEnabled,
    windows: windows,
    selectionSlot: selectionSlot,
    vowId: identifier == null || identifier.isEmpty ? null : identifier,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'kind': kind.name,
    'isEnabled': isEnabled,
    'windows': [for (final window in windows) window.toJson()],
    'selectionSlot': ?selectionSlot,
    'vowId': ?vowId,
  };

  static const ListEquality<ScheduleWindow> _windowEquality = ListEquality<ScheduleWindow>();

  @override
  bool operator ==(Object other) =>
      other is FocusSchedule &&
      other.id == id &&
      other.name == name &&
      other.kind == kind &&
      other.isEnabled == isEnabled &&
      other.selectionSlot == selectionSlot &&
      other.vowId == vowId &&
      _windowEquality.equals(other.windows, windows);

  @override
  int get hashCode =>
      Object.hash(id, name, kind, isEnabled, selectionSlot, vowId, _windowEquality.hash(windows));

  @override
  String toString() =>
      'FocusSchedule($id, $name, ${kind.name}, enabled: $isEnabled, list: $listSlot, '
      'vow: ${vowId ?? '-'}, $windows)';
}
