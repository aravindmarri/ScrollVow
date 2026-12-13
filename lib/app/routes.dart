/// Route paths, kept apart from the router so screens can link to each other
/// without importing the router (and each other) in a circle.
abstract final class Routes {
  static const String loading = '/';
  static const String onboarding = '/onboarding';
  static const String restore = '/onboarding/restore';
  static const String home = '/home';
  static const String health = '/home/health';
  static const String reset = '/home/reset';
  static const String schedule = '/schedule';
  static const String scheduleEdit = '/schedule/edit';
  static const String schedulePreview = '/schedule/preview';
  static const String blockedLists = '/schedule/lists';
  static const String dailyLimits = '/schedule/limits';
  static const String calendar = '/schedule/calendar';
  static const String routineIdeas = '/schedule/ideas';
  static String stepUp(String scheduleId) => '/schedule/stepup/$scheduleId';
  static const String vows = '/vows';
  static const String vowNew = '/vows/new';
  static const String focusSession = '/vows/focus';
  static const String planTomorrow = '/vows/tomorrow';
  static String vow(String id) => '/vows/$id';
  static String vowEdit(String id) => '/vows/$id/edit';
  static String vowSchedule(String id) => '/vows/$id/schedule';
  static const String insights = '/insights';
  static const String assistant = '/insights/assistant';
  static const String weekReview = '/insights/week';
  static const String settings = '/settings';
  static const String limitations = '/settings/limitations';
  static const String privacy = '/settings/privacy';
  static const String recovery = '/settings/recovery';
  static const String history = '/settings/history';
  static const String vowKeys = '/settings/vowkeys';
  static const String approvals = '/settings/approvals';
  static const String shortcuts = '/settings/shortcuts';
  static const String backup = '/settings/backup';
}
