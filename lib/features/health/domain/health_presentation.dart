import 'package:meta/meta.dart';

import '../../../core/platform/protection_models.dart';
import '../../../core/utilities/time_format.dart';

/// How protection health is put into words.
///
/// The wording follows one rule: it never says more than was observed. "Active"
/// means the plan calls for a shield and ScrollVow's own records agree. Only
/// the evidence line may say that iOS showed a shield, and only when the
/// shield extension recorded it.
abstract final class HealthPresentation {
  static String stateTitle(IntegrityState state) => switch (state) {
    IntegrityState.active => 'Configured and active',
    IntegrityState.scheduled => 'Scheduled',
    IntegrityState.idle => 'Nothing scheduled',
    IntegrityState.notConfigured => 'Not set up',
    IntegrityState.awaitingAuthorization => 'Awaiting authorization',
    IntegrityState.degraded => 'Degraded',
    IntegrityState.recoveryRequired => 'Recovery required',
    IntegrityState.unavailable => 'Unavailable',
  };

  static String stateDetail(IntegrityState state) => switch (state) {
    IntegrityState.active =>
      'A protected stretch is under way, and everything ScrollVow can check agrees with it.',
    IntegrityState.scheduled =>
      'Nothing should be blocked right now. The next protected stretch is on the timetable.',
    IntegrityState.idle =>
      'Protection is set up, but no schedule is switched on, so nothing will be blocked.',
    IntegrityState.notConfigured => 'Protection has not been activated yet.',
    IntegrityState.awaitingAuthorization =>
      'Screen Time access is off, so iOS will not block anything for ScrollVow.',
    IntegrityState.degraded =>
      'Protection is set up, but something is stopping it from working fully.',
    IntegrityState.recoveryRequired =>
      'The saved configuration cannot be read. Shields that were up have been left in place.',
    IntegrityState.unavailable => 'This build or this device cannot enforce anything.',
  };

  /// What the plan calls for at this moment.
  static String intended(IntegrityReport report) => report.intended
      ? 'The plan says something should be blocked right now.'
      : 'The plan does not call for anything to be blocked right now.';

  /// What ScrollVow read back from its own shield settings and registrations.
  static String observed(ObservedState observed) => switch (observed) {
    ObservedState.match =>
      'The shield settings and schedule registrations ScrollVow made read back as planned.',
    ObservedState.mismatch =>
      'The shield settings or schedule registrations do not match the plan. See below.',
    ObservedState.unknown => 'Not checked, because protection cannot be enforced at the moment.',
  };

  /// The only line that is about iOS itself.
  static String evidence(IntegrityReport report, {required DateTime now, required bool use24Hour}) {
    final seen = report.lastShieldSeenAt;
    final when = seen == null ? null : TimeFormat.moment(seen, now, use24Hour: use24Hour);
    return switch (report.evidence) {
      EvidenceLevel.seenThisWindow =>
        'iOS drew a shield ${when ?? 'recently'}, during this protected stretch.',
      EvidenceLevel.seenEarlier =>
        'iOS last drew a shield ${when ?? 'earlier'}, before this protected stretch began. '
            'None has been seen since; that is normal until an app on a blocked list is opened.',
      EvidenceLevel.never =>
        'iOS has not been seen to draw a shield yet. That is normal until an app on a blocked '
            'list is opened. Open one to check for yourself.',
      EvidenceLevel.notApplicable =>
        when == null
            ? 'Nothing should be blocked right now, so there is nothing to see.'
            : 'Nothing should be blocked right now. iOS last drew a shield $when.',
    };
  }

  static const String evidenceCaption =
      'Only the last line is evidence that iOS is blocking. The first two show what ScrollVow '
      'asked for, and iOS gives an app no way to confirm it.';

  /// The words for one finding. [listName] names the blocked list in a slot.
  static FindingWording finding(IntegrityFinding finding, {String Function(int slot)? listName}) {
    final slot = finding.slot;
    final list = slot == null ? 'A blocked list' : '“${(listName ?? _slotName)(slot)}”';
    return switch (finding.code) {
      IntegrityCode.appGroupUnavailable => const FindingWording(
        'This build cannot reach its shared storage (App Group), so it cannot enforce anything.',
      ),
      IntegrityCode.environmentSimulator => const FindingWording(
        'The iOS Simulator cannot enforce shields. Use a physical iPhone.',
      ),
      IntegrityCode.authorizationRequired => const FindingWording(
        'ScrollVow needs Screen Time access to block anything.',
        actionLabel: 'Allow Screen Time access',
      ),
      IntegrityCode.authorizationRevoked => const FindingWording(
        'Screen Time access was turned off, so nothing is being blocked. iOS also cleared the '
        'blocked lists: after allowing access again, choose what to block again.',
        actionLabel: 'Allow Screen Time access',
      ),
      IntegrityCode.authorizationRestricted => const FindingWording(
        'Screen Time is restricted on this iPhone, for example by a parent or an organisation, '
        'so ScrollVow cannot be given access.',
        actionLabel: 'Open Settings',
      ),
      IntegrityCode.authorizationUnavailable => const FindingWording(
        'iOS reports that Screen Time access is not available on this device.',
      ),
      IntegrityCode.entitlementMissing => const FindingWording(
        'This build was signed without the Family Controls capability, so iOS will not let it '
        'block anything.',
      ),
      IntegrityCode.environmentUnsupported => const FindingWording(
        'This environment cannot enforce shields.',
      ),
      IntegrityCode.policyCorrupt || IntegrityCode.policyMissing => const FindingWording(
        'The saved configuration is damaged. It can be restored from this device’s copy.',
        actionLabel: 'Restore configuration',
      ),
      IntegrityCode.policyRecoveredFromBackup => const FindingWording(
        'The configuration file was damaged and the previous copy is in use.',
      ),
      IntegrityCode.selectionVoided => FindingWording(
        slot == null || slot == SelectionList.mainSlot
            ? 'iOS cleared your blocked list when Screen Time access was turned off. Choose what '
                  'to block again.'
            : 'iOS cleared $list when Screen Time access was turned off. Choose what it blocks '
                  'again.',
        actionLabel: 'Choose what to block',
      ),
      IntegrityCode.selectionEmpty => FindingWording(
        slot == null || slot == SelectionList.mainSlot
            ? 'Nothing is selected to block.'
            : '$list is empty, so the schedules that use it block nothing.',
        actionLabel: 'Choose what to block',
      ),
      IntegrityCode.shieldNotApplied => FindingWording(
        '$list should be shielded now, but its shield settings are not in place.',
        actionLabel: 'Apply protection again',
      ),
      IntegrityCode.shieldUnexpected => FindingWording(
        'Shield settings for $list are in place although no schedule calls for them.',
        actionLabel: 'Apply protection again',
      ),
      IntegrityCode.legacyShield => const FindingWording(
        'Shield settings left by an earlier version of ScrollVow are still in place.',
        actionLabel: 'Apply protection again',
      ),
      IntegrityCode.monitoringMissing || IntegrityCode.monitoringFailed => const FindingWording(
        'iOS did not accept every schedule, so protection may not start on time.',
        actionLabel: 'Register schedules again',
      ),
      IntegrityCode.monitoringOutdated => const FindingWording(
        'The schedules registered with iOS were made from an earlier version of your plan.',
        actionLabel: 'Register schedules again',
      ),
      IntegrityCode.monitoringStale => const FindingWording(
        'iOS is still watching a time window your plan no longer has. It is harmless, and '
        'registering again removes it.',
        actionLabel: 'Register schedules again',
      ),
      IntegrityCode.monitorNotRunning => const FindingWording(
        'The background check has not been seen to run at the last few schedule boundaries. '
        'Protection was brought up to date when you opened ScrollVow, but it may start or end '
        'late while the app is closed.',
        actionLabel: 'Register schedules again',
      ),
      IntegrityCode.monitorLate => const FindingWording(
        'The background check had not run yet at the last schedule boundary. iOS delivers it '
        'when the phone is next used, so opening ScrollVow first can get there before it.',
      ),
      IntegrityCode.pendingNotApplied => const FindingWording(
        'A change has finished waiting but has not been applied yet.',
        actionLabel: 'Apply protection again',
      ),
      IntegrityCode.clockSuspicious => const FindingWording(
        'The device clock changed unexpectedly. Protection follows the earlier clock as well '
        'until the two agree or a day has passed.',
      ),
      IntegrityCode.timeZoneGrace => const FindingWording(
        'The time zone changed. For one day your schedule is honoured in both the old and the '
        'new time zone.',
      ),
      IntegrityCode.extensionErrors => const FindingWording(
        'The background check reported a problem in the last day. A diagnostics file can show '
        'what it was.',
        actionLabel: 'Export diagnostics',
      ),
      IntegrityCode.historyRebuilt => const FindingWording(
        'The local history file was damaged and has been rebuilt. Your protection was not '
        'affected; earlier statistics are no longer available.',
      ),
      IntegrityCode.mirrorBehind => const FindingWording(
        'The copy of your plan kept for recovery is out of date. It is refreshed the next time '
        'ScrollVow checks protection.',
        actionLabel: 'Apply protection again',
      ),
      _ => FindingWording('Something needs attention (${finding.code}).'),
    };
  }

  static String _slotName(int slot) =>
      slot == SelectionList.mainSlot ? SelectionList.mainName : 'List $slot';
}

@immutable
class FindingWording {
  const FindingWording(this.message, {this.actionLabel});

  final String message;

  /// The label of the button that deals with the finding, when there is one.
  final String? actionLabel;
}
