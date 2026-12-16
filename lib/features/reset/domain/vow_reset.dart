import 'package:meta/meta.dart';

/// Something to do instead of scrolling, chosen by the user.
@immutable
class ResetAlternative {
  const ResetAlternative({required this.id, required this.label});

  final int id;

  /// The user's own words, such as "Walk round the block".
  final String label;

  @override
  bool operator ==(Object other) =>
      other is ResetAlternative && other.id == id && other.label == label;

  @override
  int get hashCode => Object.hash(id, label);
}

/// One time the user said they did an alternative.
///
/// Recorded only when the user says so: nothing here is inferred from the
/// shield, from Screen Time or from anything else the phone observes.
@immutable
class ResetEntry {
  const ResetEntry({required this.id, required this.label, required this.doneAt});

  final int id;

  /// The alternative's label at the time, so that renaming or removing an
  /// alternative later does not rewrite what was recorded.
  final String label;
  final DateTime doneAt;
}

/// What the recorded resets add up to. Plain counting, nothing estimated.
@immutable
class ResetSummary {
  const ResetSummary({
    required this.today,
    required this.lastSevenDays,
    required this.lastTwentyEightDays,
    required this.daysInARow,
    required this.favourite,
  });

  static const ResetSummary empty = ResetSummary(
    today: 0,
    lastSevenDays: 0,
    lastTwentyEightDays: 0,
    daysInARow: 0,
    favourite: null,
  );

  final int today;
  final int lastSevenDays;
  final int lastTwentyEightDays;

  /// Consecutive days with at least one reset, ending today, or ending
  /// yesterday when nothing has been recorded yet today.
  final int daysInARow;

  /// The label recorded most often in the last 28 days, when one was
  /// recorded at least twice and more often than any other.
  final String? favourite;

  bool get isEmpty => lastTwentyEightDays == 0 && daysInARow == 0;
}

/// The rules of VowReset, kept apart from storage so they can be tested.
abstract final class VowReset {
  /// The longest label accepted.
  static const int maxLabelLength = 60;

  /// The most alternatives kept at once.
  static const int maxAlternatives = 12;

  /// Offered the first time the screen is opened. The user can remove any
  /// of them and add their own.
  static const List<String> starterAlternatives = [
    'Drink a glass of water',
    'Stretch for two minutes',
    'Take a short walk',
    'Read a few pages',
    'Message someone you care about',
    'Breathe slowly ten times',
  ];

  /// A label tidied for storage, or null when it cannot be kept: empty, too
  /// long, or the same (ignoring case) as one already there.
  static String? acceptLabel(String raw, Iterable<String> existing) {
    final label = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (label.isEmpty || label.length > maxLabelLength) return null;
    final lower = label.toLowerCase();
    if (existing.any((other) => other.toLowerCase() == lower)) return null;
    return label;
  }

  /// Counts [entries] as of [now], in the phone's local days.
  static ResetSummary summarise(List<ResetEntry> entries, DateTime now) {
    if (entries.isEmpty) return ResetSummary.empty;
    final today = _day(now);
    final days = <DateTime>{};
    var countToday = 0;
    var countSeven = 0;
    var countTwentyEight = 0;
    final byLabel = <String, int>{};
    for (final entry in entries) {
      if (entry.doneAt.isAfter(now)) continue;
      final day = _day(entry.doneAt);
      days.add(day);
      final age = _daysBetween(day, today);
      if (age == 0) countToday++;
      if (age < 7) countSeven++;
      if (age < 28) {
        countTwentyEight++;
        byLabel.update(entry.label, (count) => count + 1, ifAbsent: () => 1);
      }
    }

    var streak = 0;
    var cursor = days.contains(today) ? today : _addDays(today, -1);
    while (days.contains(cursor)) {
      streak++;
      cursor = _addDays(cursor, -1);
    }

    String? favourite;
    if (byLabel.isNotEmpty) {
      final ranked = byLabel.entries.toList()
        ..sort((a, b) {
          final byCount = b.value.compareTo(a.value);
          return byCount != 0 ? byCount : a.key.compareTo(b.key);
        });
      final top = ranked.first;
      final tied = ranked.length > 1 && ranked[1].value == top.value;
      if (top.value >= 2 && !tied) favourite = top.key;
    }

    return ResetSummary(
      today: countToday,
      lastSevenDays: countSeven,
      lastTwentyEightDays: countTwentyEight,
      daysInARow: streak,
      favourite: favourite,
    );
  }

  static DateTime _day(DateTime at) => DateTime(at.year, at.month, at.day);

  // Calendar arithmetic on dates, so that a daylight-saving change does not
  // make a day 23 or 25 hours long.
  static DateTime _addDays(DateTime day, int days) => DateTime(day.year, day.month, day.day + days);

  static int _daysBetween(DateTime from, DateTime to) => DateTime.utc(
    to.year,
    to.month,
    to.day,
  ).difference(DateTime.utc(from.year, from.month, from.day)).inDays;
}
