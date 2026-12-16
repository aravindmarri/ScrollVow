import 'package:meta/meta.dart';

import '../../../core/platform/protection_models.dart';
import '../../../core/utilities/time_format.dart';
import '../../health/domain/health_presentation.dart';

enum StatusTone {
  /// Active protection during which iOS has been seen to draw a shield. The
  /// only tone drawn in green, because it is the only one with evidence.
  protected,

  /// Active as far as ScrollVow can check, with no shield seen yet.
  active,
  attention,
  problem,
  neutral,
}

enum IssueAction { none, authorize, chooseApps, reregister, recover, recheck }

@immutable
class StatusIssue {
  const StatusIssue({
    required this.code,
    required this.message,
    required this.blocking,
    this.action = IssueAction.none,
    this.slot,
  });

  final String code;
  final String message;

  /// The blocked list the issue is about, when it is about one.
  final int? slot;

  /// True when the issue stops protection from working; false when it is
  /// informational (protection is intact, perhaps even more cautious).
  final bool blocking;
  final IssueAction action;
}

/// How a [ProtectionStatus] is put into words and colour.
///
/// The rule this encodes: "Active" is said for exactly one state -
/// [ProtectionState.active] - which the native engine only reports after it
/// has checked that access is granted, something is selected, monitoring is
/// registered and its own shield settings read back as planned. That is as
/// much as an app can check. Whether iOS is really drawing a shield is a
/// separate matter, stated in its own sentence, and the reassuring green is
/// kept for when the shield extension has recorded one in this stretch.
/// Missing authorization, a degraded setup, an unreadable configuration and a
/// failed bridge call all look different, on purpose.
@immutable
class StatusPresentation {
  const StatusPresentation({
    required this.tone,
    required this.title,
    required this.detail,
    this.footnote,
  });

  final StatusTone tone;
  final String title;
  final String detail;
  final String? footnote;

  static StatusPresentation of(
    ProtectionStatus status, {
    required DateTime now,
    required bool use24Hour,
  }) {
    switch (status.state) {
      case ProtectionState.active:
        final names = status.activeScheduleNames;
        final subject = switch (names.length) {
          0 when status.budgetSlots.isNotEmpty => 'A daily limit',
          0 => 'Protected time',
          1 => names.first,
          2 => '${names[0]} and ${names[1]}',
          _ => '${names.length} schedules',
        };
        final release = status.releaseAt;
        final String detail;
        if (status.conservativeHold && release == null) {
          detail = 'Shields are being held while the clock or time zone settles.';
        } else if (status.isContinuous) {
          detail = '$subject, around the clock.';
        } else if (release != null) {
          detail = '$subject until ${TimeFormat.moment(release, now, use24Hour: use24Hour)}.';
        } else {
          detail = '$subject is active.';
        }
        final seen = status.integrity.lastShieldSeenAt;
        final seenNow = status.integrity.evidence == EvidenceLevel.seenThisWindow;
        final evidence = seenNow && seen != null
            ? 'iOS last drew a shield ${TimeFormat.moment(seen, now, use24Hour: use24Hour)}.'
            : 'ScrollVow cannot see whether iOS is showing a shield. Open an app on your blocked '
                  'list to check.';
        return StatusPresentation(
          tone: seenNow ? StatusTone.protected : StatusTone.active,
          title: 'Active',
          detail: detail,
          footnote: 'There is no override during protected hours. $evidence',
        );

      case ProtectionState.scheduled:
        final next = status.nextStartAt;
        final name = status.nextScheduleName ?? 'Protected time';
        return StatusPresentation(
          tone: StatusTone.neutral,
          title: 'Scheduled',
          detail: next == null
              ? 'Your next protected window is coming up.'
              : '$name starts ${TimeFormat.moment(next, now, use24Hour: use24Hour)} '
                    '(${TimeFormat.until(next, now)}).',
          footnote: 'Nothing is blocked right now.',
        );

      case ProtectionState.inactive:
        return const StatusPresentation(
          tone: StatusTone.neutral,
          title: 'Not protecting',
          detail: 'No protected hours are scheduled.',
          footnote: 'Add or enable a schedule to start protecting time.',
        );

      case ProtectionState.authorizationRequired:
        return const StatusPresentation(
          tone: StatusTone.problem,
          title: 'Access needed',
          detail: 'Screen Time access is off, so nothing is being blocked.',
        );

      case ProtectionState.degraded:
        return const StatusPresentation(
          tone: StatusTone.attention,
          title: 'Needs attention',
          detail: 'Protection is set up, but something is stopping it from working fully.',
        );

      case ProtectionState.configurationError:
        return const StatusPresentation(
          tone: StatusTone.problem,
          title: 'Configuration problem',
          detail:
              'ScrollVow could not read its saved configuration. Shields that were already up '
              'have been left in place.',
        );
    }
  }

  /// The issues behind a status that belong on Home, in the order they should
  /// be dealt with. Home shows what stops protection, and a few things worth
  /// knowing; the protection health screen shows everything.
  static List<StatusIssue> issues(ProtectionStatus status, {String Function(int slot)? listName}) {
    final result = <StatusIssue>[];
    void consider(String code, int? slot) {
      final known = _issue(code);
      if (known == null) return;
      // For a finding about one list, say which, in the words the health
      // screen uses.
      final issue = slot == null
          ? known
          : StatusIssue(
              code: known.code,
              message: HealthPresentation.finding(
                IntegrityFinding(code: code, severity: FindingSeverity.critical, slot: slot),
                listName: listName,
              ).message,
              blocking: known.blocking,
              action: known.action,
              slot: slot,
            );
      if (!result.any((existing) => existing.message == issue.message)) result.add(issue);
    }

    final findings = status.integrity.findings;
    if (findings.isNotEmpty) {
      for (final finding in findings) {
        consider(finding.code, finding.slot);
      }
    } else {
      for (final code in status.issues) {
        consider(code, null);
      }
    }
    // Blocking issues first, otherwise in the order the engine reported them.
    return [
      for (final issue in result)
        if (issue.blocking) issue,
      for (final issue in result)
        if (!issue.blocking) issue,
    ];
  }

  static StatusIssue? _issue(String code) => switch (code) {
    'authorization_required' => const StatusIssue(
      code: 'authorization_required',
      message: 'ScrollVow needs Screen Time access to block anything.',
      blocking: true,
      action: IssueAction.authorize,
    ),
    'selection_empty' => const StatusIssue(
      code: 'selection_empty',
      message: 'Nothing is selected to block.',
      blocking: true,
      action: IssueAction.chooseApps,
    ),
    'selection_voided' => const StatusIssue(
      code: 'selection_voided',
      message:
          'iOS cleared your blocked list when Screen Time access was turned off. Choose what to '
          'block again.',
      blocking: true,
      action: IssueAction.chooseApps,
    ),
    'authorization_revoked' => const StatusIssue(
      code: 'authorization_revoked',
      message:
          'Screen Time access was turned off, so nothing is being blocked. After allowing access '
          'again, choose what to block again.',
      blocking: true,
      action: IssueAction.authorize,
    ),
    'authorization_restricted' => const StatusIssue(
      code: 'authorization_restricted',
      message: 'Screen Time is restricted on this iPhone, so ScrollVow cannot be given access.',
      blocking: true,
    ),
    'authorization_unavailable' => const StatusIssue(
      code: 'authorization_unavailable',
      message: 'iOS reports that Screen Time access is not available on this device.',
      blocking: true,
    ),
    'entitlement_missing' => const StatusIssue(
      code: 'entitlement_missing',
      message:
          'This build was signed without the Family Controls capability, so iOS will not let it '
          'block anything.',
      blocking: true,
    ),
    'environment_unsupported' => const StatusIssue(
      code: 'environment_unsupported',
      message: 'This environment cannot enforce shields.',
      blocking: true,
    ),
    'monitoring_failed' || 'monitoring_missing' || 'monitoring_not_registered' => const StatusIssue(
      code: 'monitoring_failed',
      message: 'iOS did not accept every schedule, so protection may not start on time.',
      blocking: true,
      action: IssueAction.reregister,
    ),
    'shield_not_applied' || 'shield_not_verified' => const StatusIssue(
      code: 'shield_not_applied',
      message: 'The shield settings that should be in place right now are not.',
      blocking: true,
      action: IssueAction.recheck,
    ),
    'monitor_not_running' => const StatusIssue(
      code: 'monitor_not_running',
      message:
          'The background check has not been seen to run lately, so protection may start or end '
          'late while ScrollVow is closed.',
      blocking: false,
      action: IssueAction.reregister,
    ),
    'environment_simulator' => const StatusIssue(
      code: 'environment_simulator',
      message: 'The iOS Simulator cannot enforce shields. Use a physical iPhone.',
      blocking: true,
    ),
    'policy_corrupt' || 'policy_missing' => const StatusIssue(
      code: 'policy_corrupt',
      message: 'The saved configuration is damaged. It can be restored from this device’s copy.',
      blocking: true,
      action: IssueAction.recover,
    ),
    'app_group_unavailable' => const StatusIssue(
      code: 'app_group_unavailable',
      message:
          'This build cannot reach its shared storage (App Group), so it cannot enforce anything.',
      blocking: true,
    ),
    'policy_recovered_from_backup' => const StatusIssue(
      code: 'policy_recovered_from_backup',
      message: 'The configuration file was damaged and the previous copy is in use.',
      blocking: false,
    ),
    'clock_suspicious' => const StatusIssue(
      code: 'clock_suspicious',
      message:
          'The device clock changed unexpectedly. Protection follows the earlier clock as well '
          'until the two agree or a day has passed.',
      blocking: false,
    ),
    'time_zone_grace' => const StatusIssue(
      code: 'time_zone_grace',
      message:
          'The time zone changed. For one day your schedule is honoured in both the old and the '
          'new time zone.',
      blocking: false,
    ),
    _ => null,
  };
}
