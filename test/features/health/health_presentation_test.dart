import 'package:flutter_test/flutter_test.dart';
import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/features/health/domain/health_presentation.dart';

final _now = DateTime(2026, 3, 2, 10);

IntegrityReport _report({
  IntegrityState state = IntegrityState.active,
  bool intended = true,
  ObservedState observed = ObservedState.match,
  EvidenceLevel evidence = EvidenceLevel.never,
  DateTime? seenAt,
}) => IntegrityReport(
  state: state,
  intended: intended,
  observed: observed,
  evidence: evidence,
  lastShieldSeenAt: seenAt,
);

String _evidence(IntegrityReport report) =>
    HealthPresentation.evidence(report, now: _now, use24Hour: false);

/// Every code the engine or the Flutter layer can report.
const _codes = [
  IntegrityCode.appGroupUnavailable,
  IntegrityCode.environmentSimulator,
  IntegrityCode.authorizationRequired,
  IntegrityCode.authorizationRevoked,
  IntegrityCode.authorizationRestricted,
  IntegrityCode.authorizationUnavailable,
  IntegrityCode.entitlementMissing,
  IntegrityCode.environmentUnsupported,
  IntegrityCode.policyCorrupt,
  IntegrityCode.policyMissing,
  IntegrityCode.policyRecoveredFromBackup,
  IntegrityCode.selectionVoided,
  IntegrityCode.selectionEmpty,
  IntegrityCode.shieldNotApplied,
  IntegrityCode.shieldUnexpected,
  IntegrityCode.legacyShield,
  IntegrityCode.monitoringMissing,
  IntegrityCode.monitoringFailed,
  IntegrityCode.monitoringOutdated,
  IntegrityCode.monitoringStale,
  IntegrityCode.monitorNotRunning,
  IntegrityCode.monitorLate,
  IntegrityCode.pendingNotApplied,
  IntegrityCode.clockSuspicious,
  IntegrityCode.timeZoneGrace,
  IntegrityCode.extensionErrors,
  IntegrityCode.historyRebuilt,
  IntegrityCode.mirrorBehind,
];

void main() {
  group('states', () {
    test('every state has a name and a sentence of its own', () {
      final titles = {
        for (final state in IntegrityState.values) HealthPresentation.stateTitle(state),
      };
      final details = {
        for (final state in IntegrityState.values) HealthPresentation.stateDetail(state),
      };
      expect(titles, hasLength(IntegrityState.values.length));
      expect(details, hasLength(IntegrityState.values.length));
    });

    test('the names say what is known and no more', () {
      expect(HealthPresentation.stateTitle(IntegrityState.active), 'Configured and active');
      expect(HealthPresentation.stateTitle(IntegrityState.scheduled), 'Scheduled');
      expect(
        HealthPresentation.stateTitle(IntegrityState.awaitingAuthorization),
        'Awaiting authorization',
      );
      expect(HealthPresentation.stateTitle(IntegrityState.degraded), 'Degraded');
      expect(HealthPresentation.stateTitle(IntegrityState.recoveryRequired), 'Recovery required');
      expect(HealthPresentation.stateTitle(IntegrityState.unavailable), 'Unavailable');
    });

    test('no state is described as blocking anything', () {
      for (final state in IntegrityState.values) {
        final words =
            '${HealthPresentation.stateTitle(state)} ${HealthPresentation.stateDetail(state)}';
        expect(words, isNot(contains('is blocked')), reason: state.name);
        expect(words, isNot(contains('are blocked')), reason: state.name);
        expect(words, isNot(contains('Protected')), reason: state.name);
      }
    });
  });

  group('the three kinds of knowledge are kept apart', () {
    test('the plan and the records are never worded as something iOS did', () {
      for (final intended in const [true, false]) {
        expect(HealthPresentation.intended(_report(intended: intended)), isNot(contains('iOS')));
      }
      for (final observed in ObservedState.values) {
        expect(
          HealthPresentation.observed(observed),
          isNot(contains('iOS')),
          reason: observed.name,
        );
      }
    });

    test('with no shield seen, the evidence line says so and says that is normal', () {
      final words = _evidence(_report());
      expect(words, contains('has not been seen to draw a shield'));
      expect(words, contains('normal'));
    });

    test('a shield seen in this stretch is reported with its time', () {
      final words = _evidence(
        _report(evidence: EvidenceLevel.seenThisWindow, seenAt: DateTime(2026, 3, 2, 9, 40)),
      );
      expect(words, 'iOS drew a shield 9:40 AM, during this protected stretch.');
    });

    test('a shield seen before this stretch is not passed off as evidence for it', () {
      final words = _evidence(
        _report(evidence: EvidenceLevel.seenEarlier, seenAt: DateTime(2026, 3, 1, 22)),
      );
      expect(words, contains('before this protected stretch began'));
      expect(words, contains('None has been seen since'));
    });

    test('outside protected hours nothing is expected', () {
      final never = _evidence(_report(intended: false, evidence: EvidenceLevel.notApplicable));
      expect(never, 'Nothing should be blocked right now, so there is nothing to see.');

      final earlier = _evidence(
        _report(
          intended: false,
          evidence: EvidenceLevel.notApplicable,
          seenAt: DateTime(2026, 3, 2, 8),
        ),
      );
      expect(earlier, 'Nothing should be blocked right now. iOS last drew a shield 8:00 AM.');
    });

    test('the caption says which line is evidence', () {
      expect(HealthPresentation.evidenceCaption, contains('Only the last line is evidence'));
    });
  });

  group('findings', () {
    test('every code has words of its own', () {
      for (final code in _codes) {
        final wording = HealthPresentation.finding(
          IntegrityFinding(code: code, severity: FindingSeverity.warning, slot: 1),
        );
        expect(wording.message, isNot(contains(code)), reason: '$code has no wording');
        expect(wording.message, isNotEmpty);
      }
    });

    test('a code this version does not know is still shown, by its code', () {
      final wording = HealthPresentation.finding(
        const IntegrityFinding(code: 'something_new', severity: FindingSeverity.warning),
      );
      expect(wording.message, contains('something_new'));
      expect(wording.actionLabel, isNull);
    });

    test('a finding the user can act on names the action', () {
      const actionable = {
        IntegrityCode.authorizationRequired: 'Allow Screen Time access',
        IntegrityCode.authorizationRevoked: 'Allow Screen Time access',
        IntegrityCode.authorizationRestricted: 'Open Settings',
        IntegrityCode.policyCorrupt: 'Restore configuration',
        IntegrityCode.selectionVoided: 'Choose what to block',
        IntegrityCode.selectionEmpty: 'Choose what to block',
        IntegrityCode.shieldNotApplied: 'Apply protection again',
        IntegrityCode.monitoringMissing: 'Register schedules again',
        IntegrityCode.monitorNotRunning: 'Register schedules again',
        IntegrityCode.pendingNotApplied: 'Apply protection again',
        IntegrityCode.extensionErrors: 'Export diagnostics',
      };
      for (final entry in actionable.entries) {
        final wording = HealthPresentation.finding(
          IntegrityFinding(code: entry.key, severity: FindingSeverity.critical),
        );
        expect(wording.actionLabel, entry.value, reason: entry.key);
      }
    });

    test('a finding with nothing to do about it offers no button', () {
      for (final code in const [
        IntegrityCode.appGroupUnavailable,
        IntegrityCode.environmentSimulator,
        IntegrityCode.entitlementMissing,
        IntegrityCode.monitorLate,
        IntegrityCode.clockSuspicious,
        IntegrityCode.timeZoneGrace,
      ]) {
        final wording = HealthPresentation.finding(
          IntegrityFinding(code: code, severity: FindingSeverity.info),
        );
        expect(wording.actionLabel, isNull, reason: code);
      }
    });

    test('a finding about a list names the list', () {
      String name(int slot) => slot == 2 ? 'Social' : 'Other';

      final empty = HealthPresentation.finding(
        const IntegrityFinding(
          code: IntegrityCode.selectionEmpty,
          severity: FindingSeverity.critical,
          slot: 2,
        ),
        listName: name,
      );
      expect(empty.message, '“Social” is empty, so the schedules that use it block nothing.');

      final missing = HealthPresentation.finding(
        const IntegrityFinding(
          code: IntegrityCode.shieldNotApplied,
          severity: FindingSeverity.critical,
          slot: 2,
        ),
        listName: name,
      );
      expect(missing.message, contains('“Social” should be shielded now'));
    });

    test('the main list keeps its plain wording', () {
      final empty = HealthPresentation.finding(
        const IntegrityFinding(
          code: IntegrityCode.selectionEmpty,
          severity: FindingSeverity.critical,
          slot: SelectionList.mainSlot,
        ),
      );
      expect(empty.message, 'Nothing is selected to block.');

      final unnamed = HealthPresentation.finding(
        const IntegrityFinding(
          code: IntegrityCode.shieldUnexpected,
          severity: FindingSeverity.warning,
          slot: 3,
        ),
      );
      expect(unnamed.message, contains('“List 3”'));
    });
  });

  group('ordering', () {
    test('the most serious findings come first', () {
      const report = IntegrityReport(
        state: IntegrityState.degraded,
        intended: false,
        observed: ObservedState.mismatch,
        evidence: EvidenceLevel.notApplicable,
        findings: [
          IntegrityFinding(code: IntegrityCode.timeZoneGrace, severity: FindingSeverity.info),
          IntegrityFinding(code: IntegrityCode.monitoringStale, severity: FindingSeverity.warning),
          IntegrityFinding(code: IntegrityCode.selectionEmpty, severity: FindingSeverity.critical),
          IntegrityFinding(code: IntegrityCode.legacyShield, severity: FindingSeverity.warning),
        ],
      );
      expect(report.orderedFindings.map((finding) => finding.code), [
        IntegrityCode.selectionEmpty,
        IntegrityCode.monitoringStale,
        IntegrityCode.legacyShield,
        IntegrityCode.timeZoneGrace,
      ]);
      expect(report.hasCritical, isTrue);
    });
  });
}
