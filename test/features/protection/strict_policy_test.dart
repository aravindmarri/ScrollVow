import 'package:flutter_test/flutter_test.dart';
import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/features/protection/domain/strict_policy.dart';
import 'package:scrollvow/features/schedules/domain/schedule_models.dart';
import 'package:scrollvow/features/schedules/domain/schedule_validator.dart';

import '../../support/fixtures.dart';

/// Monday 2 March 2026. None of these policies has a vow, so the day only
/// has to be a real one.
const int _today = 20514;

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
        today: _today,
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
        today: _today,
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
        final assessment = StrictPolicy.assess(operation, _policy(), today: _today);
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
          today: _today,
        ).willBeDelayed,
        isTrue,
      );
      expect(
        StrictPolicy.assess(
          const StrictOperation(kind: StrictOperationKind.replaceSelection),
          _policy(),
          today: _today,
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
          StrictPolicy.assess(operation, _policy(), today: _today).willBeDelayed,
          isFalse,
          reason: operation.kind.name,
        );
      }
    });

    test('nothing is delayed before activation', () {
      final assessment = StrictPolicy.assess(
        const StrictOperation(kind: StrictOperationKind.deleteSchedule, scheduleId: 'office'),
        _policy(activated: false),
        today: _today,
      );
      expect(assessment.isReduction, isTrue);
      expect(assessment.delaySeconds, 0);
    });

    test('without strict mode reductions are immediate, but PIN recovery still waits', () {
      expect(
        StrictPolicy.assess(
          const StrictOperation(kind: StrictOperationKind.deleteSchedule, scheduleId: 'office'),
          _policy(strict: false),
          today: _today,
        ).delaySeconds,
        0,
      );
      expect(
        StrictPolicy.assess(
          const StrictOperation(kind: StrictOperationKind.removeAccountabilityPin, boolValue: true),
          _policy(strict: false),
          today: _today,
        ).delaySeconds,
        PolicyLimits.pinRecoveryMinimumMinutes * 60,
      );
    });

    test('PIN recovery uses the longer of 72 hours and the change delay', () {
      const recovery = StrictOperation(
        kind: StrictOperationKind.removeAccountabilityPin,
        boolValue: true,
      );
      expect(StrictPolicy.assess(recovery, _policy(), today: _today).delaySeconds, 72 * 3600);
      expect(
        StrictPolicy.assess(recovery, _policy(cooldown: 10080), today: _today).delaySeconds,
        7 * 24 * 3600,
      );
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
      expect(StrictPolicy.assess(late, policy, today: _today).isReduction, isFalse);
    });

    test('invalid requests are rejected', () {
      expect(
        () => StrictPolicy.assess(
          const StrictOperation(kind: StrictOperationKind.deleteSchedule, scheduleId: 'missing'),
          _policy(),
          today: _today,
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
          today: _today,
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

  group('blocked lists', () {
    PolicyRules withSocial({List<FocusSchedule>? schedules}) => PolicyRules(
      activated: true,
      strictMode: true,
      cooldownMinutes: 1440,
      denyAppRemoval: false,
      schedules: schedules ?? const [Fixtures.office, Fixtures.evening],
      selectionLists: const [Fixtures.social],
    );

    test('making, naming and deleting a list is never a reduction', () {
      for (final operation in const [
        StrictOperation(kind: StrictOperationKind.upsertSelectionList, stringValue: 'Games'),
        StrictOperation(
          kind: StrictOperationKind.upsertSelectionList,
          intValue: 1,
          stringValue: 'Evenings',
        ),
      ]) {
        final assessment = StrictPolicy.assess(operation, withSocial(), today: _today);
        expect(assessment.isReduction, isFalse);
        expect(assessment.delaySeconds, 0);
      }
      // A list can only be deleted once nothing uses it, so that is not a
      // reduction either.
      final unused = withSocial(schedules: const [Fixtures.office]);
      final deletion = StrictPolicy.assess(
        const StrictOperation(kind: StrictOperationKind.deleteSelectionList, intValue: 1),
        unused,
        today: _today,
      );
      expect(deletion.isReduction, isFalse);
    });

    test('a new list takes the lowest free slot', () {
      final next = StrictPolicy.applying(
        const StrictOperation(
          kind: StrictOperationKind.upsertSelectionList,
          stringValue: ' Games ',
        ),
        withSocial(),
        today: _today,
      );
      expect(next.selectionLists.last, const SelectionList(slot: 2, name: 'Games'));
    });

    test('a list that a schedule uses cannot be deleted', () {
      expect(
        () => StrictPolicy.applying(
          const StrictOperation(kind: StrictOperationKind.deleteSelectionList, intValue: 1),
          withSocial(),
          today: _today,
        ),
        throwsA(
          isA<ScheduleValidationException>().having((error) => error.code, 'code', 'list_in_use'),
        ),
      );
    });

    test('taking items off a list only counts when a schedule that is on uses it', () {
      const fromSocial = StrictOperation(kind: StrictOperationKind.replaceSelection, intValue: 1);

      final inUse = StrictPolicy.assess(
        fromSocial,
        withSocial(),
        today: _today,
        selectionReduces: true,
      );
      expect(inUse.reasons, [ReductionReason.selectionReduced]);
      expect(inUse.delaySeconds, 24 * 3600);

      final paused = StrictPolicy.assess(
        fromSocial,
        withSocial(schedules: [Fixtures.office, Fixtures.evening.copyWith(isEnabled: false)]),
        today: _today,
        selectionReduces: true,
      );
      expect(paused.isReduction, isFalse);

      // Adding to a list is never a reduction, whoever uses it.
      expect(StrictPolicy.assess(fromSocial, withSocial(), today: _today).isReduction, isFalse);
    });

    test(
      'moving a schedule to another list is a reduction unless that list contains the first',
      () {
        final move = StrictOperation(
          kind: StrictOperationKind.upsertSchedule,
          schedule: Fixtures.office.onList(1),
        );

        final assessment = StrictPolicy.assess(move, withSocial(), today: _today);
        expect(assessment.reasons, [ReductionReason.coverageReduced]);
        expect(assessment.removedMinutesPerWeek, 2400);

        final contained = StrictPolicy.assess(
          move,
          withSocial(),
          today: _today,
          listSupersets: const [
            [0, 1],
          ],
        );
        expect(contained.isReduction, isFalse);
      },
    );

    test('each list has a pending-change target of its own', () {
      expect(
        const StrictOperation(kind: StrictOperationKind.replaceSelection, intValue: 2).targetKey,
        'selection:2',
      );
      expect(
        const StrictOperation(
          kind: StrictOperationKind.upsertSelectionList,
          stringValue: 'Games',
        ).targetKey,
        'list:new',
      );
      expect(
        const StrictOperation(kind: StrictOperationKind.deleteSelectionList, intValue: 3).targetKey,
        'list:3',
      );
    });

    test('a waiting change knows which list it refers to', () {
      expect(
        const StrictOperation(
          kind: StrictOperationKind.replaceSelection,
          intValue: 2,
        ).referencedSlot,
        2,
      );
      expect(
        StrictOperation(
          kind: StrictOperationKind.upsertSchedule,
          schedule: Fixtures.office.onList(4),
        ).referencedSlot,
        4,
      );
      expect(
        const StrictOperation(
          kind: StrictOperationKind.setStrictMode,
          boolValue: false,
        ).referencedSlot,
        isNull,
      );
    });
  });

  group('PolicyChangeRequest', () {
    test('requests about a list carry its slot and its name', () {
      expect(const PolicyChangeRequest.commitSelectionDraft(slot: 2).strictOperation.listSlot, 2);
      expect(const PolicyChangeRequest.commitSelectionDraft(slot: 2).intValue, 2);
      // The main list is written as no slot at all, as it was before lists.
      expect(const PolicyChangeRequest.commitSelectionDraft().intValue, isNull);
      expect(
        const PolicyChangeRequest.commitSelectionDraft().strictOperation.targetKey,
        'selection',
      );

      const create = PolicyChangeRequest.createSelectionList('Social');
      expect(create.kind, PolicyOperationKind.upsertSelectionList);
      expect(create.intValue, isNull, reason: 'the engine picks the slot');
      expect(create.strictOperation.stringValue, 'Social');

      const rename = PolicyChangeRequest.renameSelectionList(2, 'Evenings');
      expect(rename.strictOperation.intValue, 2);
      expect(rename.strictOperation.targetKey, 'list:2');

      expect(
        const PolicyChangeRequest.deleteSelectionList(2).strictOperation.kind,
        StrictOperationKind.deleteSelectionList,
      );
      expect(
        const PolicyChangeRequest.renameSelectionList(2, 'x').withPin('482193').stringValue,
        'x',
      );
    });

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
