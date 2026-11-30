import 'package:flutter_test/flutter_test.dart';
import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/features/dashboard/domain/status_presentation.dart';
import 'package:scrollvow/features/schedules/domain/schedule_models.dart';

final _now = DateTime(2026, 3, 2, 10);

ProtectionStatus _status(
  ProtectionState state, {
  List<String> issues = const [],
  List<String> names = const [],
  DateTime? releaseAt,
  DateTime? nextStartAt,
  String? nextName,
  bool continuous = false,
  bool hold = false,
  IntegrityReport integrity = IntegrityReport.unknown,
}) => ProtectionStatus(
  state: state,
  evaluatedAt: _now,
  activeKinds: names.isEmpty ? const [] : const [ScheduleKind.office],
  activeScheduleNames: names,
  isContinuous: continuous,
  issues: issues,
  conservativeHold: hold,
  applicationCount: 4,
  releaseAt: releaseAt,
  nextStartAt: nextStartAt,
  nextScheduleName: nextName,
  integrity: integrity,
);

/// The report of an engine that is shielding, with the given evidence.
IntegrityReport _report({
  EvidenceLevel evidence = EvidenceLevel.never,
  DateTime? seenAt,
  List<IntegrityFinding> findings = const [],
}) => IntegrityReport(
  state: IntegrityState.active,
  intended: true,
  observed: ObservedState.match,
  evidence: evidence,
  lastShieldSeenAt: seenAt,
  findings: findings,
);

StatusPresentation _present(ProtectionStatus status) =>
    StatusPresentation.of(status, now: _now, use24Hour: false);

void main() {
  group('green is kept for protection that iOS has been seen to enforce', () {
    test('only active protection with a shield seen in this stretch is green', () {
      for (final state in ProtectionState.values) {
        for (final evidence in EvidenceLevel.values) {
          final tone = _present(
            _status(
              state,
              integrity: _report(evidence: evidence, seenAt: DateTime(2026, 3, 2, 9, 55)),
            ),
          ).tone;
          expect(
            tone == StatusTone.protected,
            state == ProtectionState.active && evidence == EvidenceLevel.seenThisWindow,
            reason: '${state.name} with ${evidence.name} was shown as ${tone.name}',
          );
        }
      }
    });

    test('active without a shield seen says so, and is not green', () {
      final presentation = _present(
        _status(ProtectionState.active, names: ['Office hours'], integrity: _report()),
      );
      expect(presentation.tone, StatusTone.active);
      expect(presentation.title, 'Active');
      expect(presentation.footnote, contains('cannot see whether iOS is showing a shield'));
    });

    test('a shield seen in this stretch is reported with its time', () {
      final presentation = _present(
        _status(
          ProtectionState.active,
          names: ['Office hours'],
          integrity: _report(
            evidence: EvidenceLevel.seenThisWindow,
            seenAt: DateTime(2026, 3, 2, 9, 55),
          ),
        ),
      );
      expect(presentation.tone, StatusTone.protected);
      expect(presentation.title, 'Active');
      expect(presentation.footnote, contains('iOS last drew a shield 9:55 AM.'));
    });

    test('a shield seen before this stretch began is not evidence for it', () {
      final presentation = _present(
        _status(
          ProtectionState.active,
          names: ['Office hours'],
          integrity: _report(
            evidence: EvidenceLevel.seenEarlier,
            seenAt: DateTime(2026, 3, 1, 22),
          ),
        ),
      );
      expect(presentation.tone, StatusTone.active);
      expect(presentation.footnote, contains('cannot see whether iOS is showing a shield'));
    });

    test('a status that could not be judged is never green', () {
      // What a status looks like when the engine sent no report with it.
      expect(_present(_status(ProtectionState.active)).tone, StatusTone.active);
    });

    test('missing authorization is a problem, not a quiet state', () {
      final presentation = _present(_status(ProtectionState.authorizationRequired));
      expect(presentation.tone, StatusTone.problem);
      expect(presentation.title, 'Access needed');
      expect(presentation.detail, contains('nothing is being blocked'));
    });

    test('a degraded setup asks for attention', () {
      final presentation = _present(_status(ProtectionState.degraded));
      expect(presentation.tone, StatusTone.attention);
      expect(presentation.title, 'Needs attention');
    });

    test('a configuration error is a problem', () {
      final presentation = _present(_status(ProtectionState.configurationError));
      expect(presentation.tone, StatusTone.problem);
      expect(presentation.detail, contains('left in place'));
    });

    test('scheduled and inactive are neutral', () {
      expect(_present(_status(ProtectionState.scheduled)).tone, StatusTone.neutral);
      expect(_present(_status(ProtectionState.inactive)).tone, StatusTone.neutral);
    });
  });

  group('wording', () {
    test('active with a release time', () {
      final presentation = _present(
        _status(
          ProtectionState.active,
          names: ['Office hours'],
          releaseAt: DateTime(2026, 3, 2, 17),
        ),
      );
      expect(presentation.title, 'Active');
      expect(presentation.detail, 'Office hours until 5:00 PM.');
      expect(presentation.footnote, contains('no override'));
    });

    test('active never claims that anything is blocked', () {
      for (final evidence in EvidenceLevel.values) {
        final presentation = _present(
          _status(
            ProtectionState.active,
            names: ['Office hours'],
            releaseAt: DateTime(2026, 3, 2, 17),
            integrity: _report(evidence: evidence, seenAt: DateTime(2026, 3, 2, 9, 55)),
          ),
        );
        final words = '${presentation.title} ${presentation.detail} ${presentation.footnote}';
        expect(words, isNot(contains('is blocked')), reason: evidence.name);
        expect(words, isNot(contains('are blocked')), reason: evidence.name);
        expect(words, isNot(contains('Protected')), reason: evidence.name);
      }
    });

    test('active with two schedules', () {
      final presentation = _present(
        _status(
          ProtectionState.active,
          names: ['Night shift', 'Sleep'],
          releaseAt: DateTime(2026, 3, 3, 7),
        ),
      );
      expect(presentation.detail, 'Night shift and Sleep until Tue 7:00 AM.');
    });

    test('active around the clock', () {
      final presentation = _present(
        _status(ProtectionState.active, names: ['Always'], continuous: true),
      );
      expect(presentation.detail, 'Always, around the clock.');
    });

    test('active only because of clock caution makes no time claim', () {
      final presentation = _present(_status(ProtectionState.active, names: [], hold: true));
      expect(presentation.detail, contains('clock or time zone'));
    });

    test('scheduled names the next window', () {
      final presentation = _present(
        _status(
          ProtectionState.scheduled,
          nextStartAt: DateTime(2026, 3, 2, 23),
          nextName: 'Sleep',
        ),
      );
      expect(presentation.detail, 'Sleep starts 11:00 PM (in 13 h).');
      expect(presentation.footnote, 'Nothing is blocked right now.');
    });
  });

  group('issues', () {
    test('blocking issues come first and carry the right action', () {
      final issues = StatusPresentation.issues(
        _status(
          ProtectionState.degraded,
          issues: ['time_zone_grace', 'selection_empty', 'monitoring_failed'],
        ),
      );
      expect(issues.map((issue) => issue.code), [
        'selection_empty',
        'monitoring_failed',
        'time_zone_grace',
      ]);
      expect(issues[0].action, IssueAction.chooseApps);
      expect(issues[1].action, IssueAction.reregister);
      expect(issues[2].blocking, isFalse);
    });

    test('authorization and recovery actions', () {
      final authorization = StatusPresentation.issues(
        _status(ProtectionState.authorizationRequired, issues: ['authorization_required']),
      );
      expect(authorization.single.action, IssueAction.authorize);

      final corrupt = StatusPresentation.issues(
        _status(ProtectionState.configurationError, issues: ['policy_corrupt']),
      );
      expect(corrupt.single.action, IssueAction.recover);
    });

    test('a voided selection asks the user to choose again', () {
      final issue = StatusPresentation.issues(
        _status(ProtectionState.degraded, issues: ['selection_voided']),
      ).single;
      expect(issue.action, IssueAction.chooseApps);
      expect(issue.message, contains('Choose what to block again'));
    });

    test('duplicates and unknown codes are dropped', () {
      final issues = StatusPresentation.issues(
        _status(
          ProtectionState.degraded,
          issues: ['monitoring_failed', 'monitoring_not_registered', 'something_new'],
        ),
      );
      expect(issues, hasLength(1));
    });

    test('clock caution is informational', () {
      final issue = StatusPresentation.issues(
        _status(ProtectionState.active, issues: ['clock_suspicious']),
      ).single;
      expect(issue.blocking, isFalse);
      expect(issue.action, IssueAction.none);
    });

    test('the findings of the engine are used when it sent any', () {
      final issues = StatusPresentation.issues(
        _status(
          ProtectionState.degraded,
          // Superseded by the findings below.
          issues: ['monitoring_failed'],
          integrity: _report(
            findings: const [
              IntegrityFinding(
                code: IntegrityCode.selectionEmpty,
                severity: FindingSeverity.critical,
                action: FindingAction.chooseApps,
                slot: 2,
              ),
            ],
          ),
        ),
        listName: (slot) => 'Social',
      );
      expect(issues.single.code, 'selection_empty');
      expect(issues.single.slot, 2);
      expect(issues.single.action, IssueAction.chooseApps);
      expect(issues.single.message, '“Social” is empty, so the schedules that use it block nothing.');
    });

    test('a finding about the main list reads as it always did', () {
      final issue = StatusPresentation.issues(
        _status(
          ProtectionState.degraded,
          integrity: _report(
            findings: const [
              IntegrityFinding(
                code: IntegrityCode.selectionEmpty,
                severity: FindingSeverity.critical,
                action: FindingAction.chooseApps,
                slot: SelectionList.mainSlot,
              ),
            ],
          ),
        ),
      ).single;
      expect(issue.message, 'Nothing is selected to block.');
      expect(issue.slot, SelectionList.mainSlot);
    });

    test('revoked access asks for it again', () {
      final issue = StatusPresentation.issues(
        _status(
          ProtectionState.authorizationRequired,
          integrity: _report(
            findings: const [
              IntegrityFinding(
                code: IntegrityCode.authorizationRevoked,
                severity: FindingSeverity.critical,
                action: FindingAction.authorize,
              ),
            ],
          ),
        ),
      ).single;
      expect(issue.blocking, isTrue);
      expect(issue.action, IssueAction.authorize);
    });

    test('shield settings that are missing can be applied again', () {
      final issue = StatusPresentation.issues(
        _status(
          ProtectionState.degraded,
          integrity: _report(
            findings: const [
              IntegrityFinding(
                code: IntegrityCode.shieldNotApplied,
                severity: FindingSeverity.critical,
                action: FindingAction.reconcile,
                slot: SelectionList.mainSlot,
              ),
            ],
          ),
        ),
      ).single;
      expect(issue.action, IssueAction.recheck);
      expect(issue.message, contains('Main list'));
    });

    test('findings Home has no words for are left to the health screen', () {
      final issues = StatusPresentation.issues(
        _status(
          ProtectionState.active,
          integrity: _report(
            findings: const [
              IntegrityFinding(
                code: IntegrityCode.monitoringStale,
                severity: FindingSeverity.warning,
                action: FindingAction.reregister,
              ),
              IntegrityFinding(code: IntegrityCode.monitorLate, severity: FindingSeverity.info),
            ],
          ),
        ),
      );
      expect(issues, isEmpty);
    });
  });
}
