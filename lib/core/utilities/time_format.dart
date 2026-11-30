/// Small, dependency-free formatting helpers for times and durations.
///
/// These work on plain numbers so they can be unit tested without a widget
/// tree. Widgets that have a `BuildContext` pass the user's 12/24-hour
/// preference in through [use24Hour].
abstract final class TimeFormat {
  /// "9:00 AM" / "09:00" for a minute of the day (0...1439).
  static String minuteOfDay(int minute, {required bool use24Hour}) {
    final normalized = minute % 1440;
    final hour = normalized ~/ 60;
    final minutes = (normalized % 60).toString().padLeft(2, '0');
    if (use24Hour) return '${hour.toString().padLeft(2, '0')}:$minutes';
    final period = hour < 12 ? 'AM' : 'PM';
    final twelveHour = hour % 12 == 0 ? 12 : hour % 12;
    return '$twelveHour:$minutes $period';
  }

  /// "9:00 AM – 5:00 PM", with "(next day)" when the range crosses midnight.
  static String range(int startMinute, int endMinute, {required bool use24Hour}) {
    final text =
        '${minuteOfDay(startMinute, use24Hour: use24Hour)} – '
        '${minuteOfDay(endMinute, use24Hour: use24Hour)}';
    return endMinute <= startMinute ? '$text (next day)' : text;
  }

  /// "8 h", "7 h 30 min", "45 min".
  static String minutes(int totalMinutes) {
    final hours = totalMinutes ~/ 60;
    final remainder = totalMinutes % 60;
    if (hours == 0) return '$remainder min';
    if (remainder == 0) return '$hours h';
    return '$hours h $remainder min';
  }

  /// Hours with at most one decimal: "40", "7.5".
  static String hours(int totalMinutes) {
    final value = totalMinutes / 60;
    final rounded = (value * 10).round() / 10;
    return rounded == rounded.roundToDouble()
        ? rounded.round().toString()
        : rounded.toStringAsFixed(1);
  }

  /// "1 hour", "4 hours", "1 day", "3 days", "90 minutes".
  static String delay(int minutes) {
    if (minutes % 1440 == 0) {
      final days = minutes ~/ 1440;
      return days == 1 ? '1 day' : '$days days';
    }
    if (minutes % 60 == 0) {
      final hours = minutes ~/ 60;
      return hours == 1 ? '1 hour' : '$hours hours';
    }
    return '$minutes minutes';
  }

  /// "in 5 min", "in 2 h 10 min", "in 3 days" - a coarse, human distance.
  static String until(DateTime target, DateTime now) {
    final difference = target.difference(now);
    if (difference.isNegative || difference.inMinutes < 1) return 'now';
    if (difference.inMinutes < 60) return 'in ${difference.inMinutes} min';
    if (difference.inHours < 24) {
      final remainder = difference.inMinutes % 60;
      return remainder == 0
          ? 'in ${difference.inHours} h'
          : 'in ${difference.inHours} h $remainder min';
    }
    final days = (difference.inHours / 24).round();
    return days == 1 ? 'in 1 day' : 'in $days days';
  }

  static const List<String> _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const List<String> _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  /// "5:00 PM" when [moment] is today, "Tue 7:00 AM" within a week, otherwise
  /// "12 Mar, 7:00 AM".
  static String moment(DateTime moment, DateTime now, {required bool use24Hour}) {
    final time = minuteOfDay(moment.hour * 60 + moment.minute, use24Hour: use24Hour);
    final sameDay = moment.year == now.year && moment.month == now.month && moment.day == now.day;
    if (sameDay) return time;
    final days = DateTime(
      moment.year,
      moment.month,
      moment.day,
    ).difference(DateTime(now.year, now.month, now.day)).inHours;
    if (days.abs() < 24 * 7) return '${_weekdays[moment.weekday - 1]} $time';
    return '${moment.day} ${_months[moment.month - 1]}, $time';
  }

  /// "12 Mar 2026".
  static String date(DateTime moment) =>
      '${moment.day} ${_months[moment.month - 1]} ${moment.year}';

  /// "Mon 2 Mar".
  static String shortDate(DateTime moment) =>
      '${_weekdays[moment.weekday - 1]} ${dayAndMonth(moment)}';

  /// "2 Mar".
  static String dayAndMonth(DateTime moment) => '${moment.day} ${_months[moment.month - 1]}';

  /// A sortable integer key for a calendar day, e.g. 20260302.
  static int dayKey(DateTime moment) => moment.year * 10000 + moment.month * 100 + moment.day;

  static DateTime dayFromKey(int key) => DateTime(key ~/ 10000, (key ~/ 100) % 100, key % 100);
}
