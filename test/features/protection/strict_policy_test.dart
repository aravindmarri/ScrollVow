import 'package:flutter_test/flutter_test.dart';
import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/features/protection/domain/strict_policy.dart';
import 'package:scrollvow/features/schedules/domain/schedule_validator.dart';

import '../../support/fixtures.dart';

PolicyRules _policy({
  bool activated = true,
  bool strict = true,
  int cooldown = 1440,
  bool deny = false,
}) => PolicyRules(
  activated: activated,
  strictMode: strict,
  cooldownMinutes: cooldown,
  denyAppRemoval: deny,
  schedules: const [Fixtures.office, Fixtures.sleep],
);

void main() {
  group('StrictPolicy.assess', () {
    test('adding protected time is never delayed', () {
      final assessment = StrictPolicy.assess(
        const StrictOperation(
          kind: StrictOperationKind.upsertSchedule,
          schedule: Fixtures.longerOffice,
        ),
        _policy(),
      );
      expect(assessment.isReduction, isFalse);
      expect(assessment.willBeDelayed, isFalse);
    });

    test('removing protected time waits for the change delay', () {
      final assessment = StrictPolicy.assess(
        const StrictOperation(
          kind: StrictOperationKind.upsertSchedule,
          schedule: Fixtures.shorterOffice,
        ),
        _policy(),
      );
      expect(assessment.reasons, [ReductionReason.coverageReduced]);
      expect(assessment.removedMinutesPerWeek, 300);
      expect(assessment.delaySeconds, 24 * 3600);
    });

    test('every kind of weakening is delayed under strict mode', () {
      final weakening = <StrictOperation>[
        const StrictOperation(
          kind: StrictOperationKind.upsertSchedule,
          schedule: Fixtures.shorterOffice,
        ),
        const StrictOperation(kind: StrictOperationKind.deleteSchedule, scheduleId: 'office'),
        const StrictOperation(kind: StrictOperationKind.setStrictMode, boolValue: false),
        const StrictOperation(kind: StrictOperationKind.setCooldownMinutes, intValue: 60),
        const StrictOperation(kind: StrictOperationKind.removeAccountabilityPin, boolValue: false),
        const StrictOperation(kind: StrictOperationKind.removeAccountabilityPin, boolValue: true),
      ];
      for (final operation in weakening) {
        final assessment = StrictPolicy.assess(operation, _policy());
        expect(assessment.willBeDelayed, isTrue, reason: operation.kind.name);
        expect(
          assessment.delaySeconds,
          greaterThanOrEqualTo(24 * 3600),
          reason: operation.kind.name,
        );
      }

      expect(
        StrictPolicy.assess(
          const StrictOperation(kind: StrictOperationKind.setDenyAppRemoval, boolValue: false),
          _policy(deny: true),
        ).willBeDelayed,
        isTrue,
      );
      expect(
        StrictPolicy.assess(
          const StrictOperation(kind: StrictOperationKind.replaceSelection),
          _policy(),
          selectionReduces: true,
        ).willBeDelayed,
        isTrue,
      );
    });

    test('strengthening settings applies immediately', () {
      for (final operation in const [
        StrictOperation(kind: StrictOperationKind.setStrictMode, boolValue: true),
        StrictOperation(kind: StrictOperationKind.setCooldownMinutes, intValue: 4320),
        StrictOperation(kind: StrictOperationKind.setDenyAppRemoval, boolValue: true),
        StrictOperation(kind: StrictOperationKind.replaceSelection),
      ]) {
        expect(
          StrictPolicy.assess(operation, _policy()).willBeDelayed,
          isFalse,
          reason: operation.kind.name,
        );
      }
    });

    test('nothing is delayed before activation', () {
      final assessment = StrictPolicy.assess(
        const StrictOperation(kind: StrictOperationKind.deleteSchedule, scheduleId: 'office'),
        _policy(activated: false),
      );
      expect(assessment.isReduction, isTrue);
      expect(assessment.delaySeconds, 0);
    });

    test('without strict mode reductions are immediate, but PIN recovery still waits', () {
      expect(
        StrictPolicy.assess(
          const StrictOperation(kind: StrictOperationKind.deleteSchedule, scheduleId: 'office'),
          _policy(strict: false),
        ).delaySeconds,
        0,
      );
      expect(
        StrictPolicy.assess(
          const StrictOperation(kind: StrictOperationKind.removeAccountabilityPin, boolValue: true),
          _policy(strict: false),
        ).delaySeconds,
        PolicyLimits.pinRecoveryMinimumMinutes * 60,
      );
    });

    test('PIN recovery uses the longer of 72 hours and the change delay', () {
      const recovery = StrictOperation(
        kind: StrictOperationKind.removeAccountabilityPin,
        boolValue: true,
      );
      expect(StrictPolicy.assess(recovery, _policy()).delaySeconds, 72 * 3600);
      expect(StrictPolicy.assess(recovery, _policy(cooldown: 10080)).delaySeconds, 7 * 24 * 3600);
    });

    test('a reduction covered by another schedule is not a reduction', () {
      const late = StrictOperation(kind: StrictOperationKind.deleteSchedule, scheduleId: 'office');
      final policy = PolicyRules(
        activated: true,
        strictMode: true,
        cooldownMinutes: 1440,
        denyAppRemoval: false,
        schedules: [
          Fixtures.office,
          Fixtures.office.copyWith(id: 'duplicate', name: 'Same hours again'),
        ],
      );
      expect(StrictPolicy.assess(late, policy).isReduction, isFalse);
    });

    test('invalid requests are rejected', () {
      expect(
        () => StrictPolicy.assess(
          const StrictOperation(kind: StrictOperationKind.deleteSchedule, scheduleId: 'missing'),
          _policy(),
        ),
        throwsA(
          isA<ScheduleValidationException>().having(
            (error) => error.code,
            'code',
            'schedule_not_found',
          ),
        ),
      );
      expect(
        () => StrictPolicy.assess(
          const StrictOperation(kind: StrictOperationKind.setCooldownMinutes, intValue: 5),
          _policy(),
        ),
        throwsA(
          isA<ScheduleValidationException>().having(
            (error) => error.code,
            'code',
            'cooldown_out_of_range',
          ),
        ),
      );
    });
  });

  group('target keys', () {
    test('one pending change per target', () {
      expect(
        const StrictOperation(
          kind: StrictOperationKind.upsertSchedule,
          schedule: Fixtures.office,
        ).targetKey,
        'schedule:office',
      );
      expect(
        const StrictOperation(
          kind: StrictOperationKind.deleteSchedule,
          scheduleId: 'office',
        ).targetKey,
        'schedule:office',
      );
      expect(
        const StrictOperation(kind: StrictOperationKind.setStrictMode).targetKey,
        'strictMode',
      );
      expect(
        const StrictOperation(kind: StrictOperationKind.replaceSelection).targetKey,
        'selection',
      );
    });
  });

  group('PolicyChangeRequest', () {
    test('maps bridge requests onto strict operations', () {
      expect(
        const PolicyChangeRequest.commitSelectionDraft().strictOperation.kind,
        StrictOperationKind.replaceSelection,
      );
      expect(
        const PolicyChangeRequest.resetAccountabilityPin().strictOperation.isPinRecovery,
        isTrue,
      );
      expect(
        const PolicyChangeRequest.removeAccountabilityPin().strictOperation.isPinRecovery,
        isFalse,
      );
      expect(
        const PolicyChangeRequest.upsertSchedule(Fixtures.office).strictOperation.scheduleId,
        'office',
      );
    });

    test('carries the PIN only on the copy that is submitted', () {
      const request = PolicyChangeRequest.setStrictMode(enabled: false);
      expect(request.accountabilityPin, isNull);
      expect(request.withPin('482193').accountabilityPin, '482193');
      expect(request.withPin('482193').kind, PolicyOperationKind.setStrictMode);
    });
  });
}
