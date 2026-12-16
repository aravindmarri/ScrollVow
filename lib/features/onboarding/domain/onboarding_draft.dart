import 'package:meta/meta.dart';

import '../../../core/platform/protection_models.dart';
import '../../schedules/domain/schedule_models.dart';
import '../../schedules/domain/schedule_validator.dart';

/// What the user has entered during onboarding. Nothing here is enforced until
/// the review screen's "Activate" is confirmed.
@immutable
class OnboardingDraft {
  const OnboardingDraft({
    this.officeEnabled = true,
    this.officeWindows = const [
      ScheduleWindow(weekdayMask: Weekdays.workdays, startMinute: 9 * 60, endMinute: 17 * 60),
    ],
    this.sleepEnabled = true,
    this.sleepWindows = const [
      ScheduleWindow(weekdayMask: Weekdays.all, startMinute: 23 * 60, endMinute: 7 * 60),
    ],
    this.extraSchedules = const [],
    this.strictMode = true,
    this.cooldownMinutes = PolicyLimits.defaultCooldownMinutes,
    this.denyAppRemoval = false,
    this.reason = '',
  });

  static const String officeId = 'office';
  static const String sleepId = 'sleep';

  /// Nights that lead into a working day versus nights that do not.
  static const int _worknights = 0x4F; // Sun, Mon, Tue, Wed, Thu
  static const int _freeNights = 0x30; // Fri, Sat

  final bool officeEnabled;
  final List<ScheduleWindow> officeWindows;
  final bool sleepEnabled;
  final List<ScheduleWindow> sleepWindows;

  /// Schedules proposed by the routine assistant and accepted by the user.
  final List<FocusSchedule> extraSchedules;
  final bool strictMode;
  final int cooldownMinutes;
  final bool denyAppRemoval;

  /// Why the user is doing this, in their words. Kept, once activated, as a
  /// line for the shield: the moment they reach for a blocked app is the
  /// moment the reason is worth reading again. Empty means none.
  final String reason;

  bool get hasWeekendSleep => sleepWindows.length > 1;

  OnboardingDraft copyWith({
    bool? officeEnabled,
    List<ScheduleWindow>? officeWindows,
    bool? sleepEnabled,
    List<ScheduleWindow>? sleepWindows,
    List<FocusSchedule>? extraSchedules,
    bool? strictMode,
    int? cooldownMinutes,
    bool? denyAppRemoval,
    String? reason,
  }) => OnboardingDraft(
    officeEnabled: officeEnabled ?? this.officeEnabled,
    officeWindows: officeWindows ?? this.officeWindows,
    sleepEnabled: sleepEnabled ?? this.sleepEnabled,
    sleepWindows: sleepWindows ?? this.sleepWindows,
    extraSchedules: extraSchedules ?? this.extraSchedules,
    strictMode: strictMode ?? this.strictMode,
    cooldownMinutes: cooldownMinutes ?? this.cooldownMinutes,
    denyAppRemoval: denyAppRemoval ?? this.denyAppRemoval,
    reason: reason ?? this.reason,
  );

  /// Splits or merges the sleep schedule for "different hours at weekends".
  OnboardingDraft withWeekendSleep({required bool enabled}) {
    if (enabled == hasWeekendSleep) return this;
    final first = sleepWindows.first;
    if (!enabled) {
      return copyWith(sleepWindows: [first.copyWith(weekdayMask: Weekdays.all)]);
    }
    return copyWith(
      sleepWindows: [
        first.copyWith(weekdayMask: _worknights),
        const ScheduleWindow(weekdayMask: _freeNights, startMinute: 30, endMinute: 9 * 60),
      ],
    );
  }

  /// The schedules this draft would create.
  List<FocusSchedule> get schedules => [
    if (officeEnabled && officeWindows.isNotEmpty)
      FocusSchedule(
        id: officeId,
        name: ScheduleKind.office.displayName,
        kind: ScheduleKind.office,
        isEnabled: true,
        windows: officeWindows,
      ),
    if (sleepEnabled && sleepWindows.isNotEmpty)
      FocusSchedule(
        id: sleepId,
        name: ScheduleKind.sleep.displayName,
        kind: ScheduleKind.sleep,
        isEnabled: true,
        windows: sleepWindows,
      ),
    ...extraSchedules,
  ];

  /// Why the draft cannot be activated yet, or `null` when it can.
  String? get problem {
    final proposed = schedules;
    if (proposed.isEmpty) return 'Add office hours, sleeping hours or both.';
    try {
      ScheduleValidator.validatePolicy(proposed, cooldownMinutes: cooldownMinutes);
      return null;
    } on ScheduleValidationException catch (error) {
      return error.message;
    }
  }

  ActivationRequest get activationRequest => ActivationRequest(
    schedules: schedules,
    strictMode: strictMode,
    cooldownMinutes: cooldownMinutes,
    denyAppRemoval: denyAppRemoval,
  );

  /// Adopts schedules proposed by the on-device routine assistant. Office and
  /// sleep proposals replace the corresponding steps; anything else is kept as
  /// an extra schedule. This only edits the draft - the user still walks
  /// through every step and confirms on the review screen.
  OnboardingDraft adopting(List<FocusSchedule> proposals) {
    var next = this;
    final extras = <FocusSchedule>[];
    for (final proposal in proposals) {
      switch (proposal.kind) {
        case ScheduleKind.office:
          next = next.copyWith(officeEnabled: true, officeWindows: proposal.windows);
        case ScheduleKind.sleep:
          next = next.copyWith(sleepEnabled: true, sleepWindows: proposal.windows);
        case ScheduleKind.study:
        case ScheduleKind.gym:
        case ScheduleKind.custom:
          extras.add(proposal);
      }
    }
    return next.copyWith(extraSchedules: extras);
  }
}
