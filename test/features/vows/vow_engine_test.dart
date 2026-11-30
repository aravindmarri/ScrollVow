import 'package:flutter_test/flutter_test.dart';
import 'package:scrollvow/core/platform/fake_protection_gateway.dart';
import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/core/utilities/clock.dart';
import 'package:scrollvow/features/protection/domain/strict_policy.dart';
import 'package:scrollvow/features/schedules/domain/schedule_evaluator.dart';
import 'package:scrollvow/features/schedules/domain/schedule_validator.dart';
import 'package:scrollvow/features/vows/domain/vow_engine.dart';

import '../../support/fixtures.dart';

// The vow rules themselves are held to the native engine by the shared
// vectors (test/shared_vectors_test.dart). These tests cover what the vectors
// cannot: the calendar arithmetic against Dart's own dates, the model's JSON,
// and whole lifecycles through the simulated engine the UI is tested with.

void main() {
  group('LocalDay', () {
    test('day numbers agree with the calendar', () {
      final epoch = DateTime.utc(1970);
      for (
        var date = DateTime.utc(1999, 12, 25);
        date.year < 2061;
        date = date.add(const Duration(days: 11))
      ) {
        expect(LocalDay.number(date.year, date.month, date.day), date.difference(epoch).inDays);
      }
      expect(LocalDay.number(2026, 3, 2), Fixtures.today);
      expect(LocalDay.weekday(Fixtures.today), 0, reason: '2 March 2026 is a Monday');
      expect(LocalDay.weekday(Fixtures.today + 6), 6);
    });

    test('a local date maps to its day and back to its midnight', () {
      expect(LocalDay.of(DateTime(2026, 3, 2, 23, 59)), Fixtures.today);
      expect(LocalDay.of(DateTime(2026, 3, 3)), Fixtures.today + 1);
      expect(LocalDay.start(Fixtures.today), DateTime(2026, 3, 2));
      expect(ScheduleEvaluator.calendarPosition(DateTime(2026, 3, 2, 19, 30)), (
        Fixtures.today,
        1170,
      ));
    });
  });

  group('Vow', () {
    test('survives a trip through JSON', () {
      final archived = Fixtures.evenings.copyWith(
        endedEarlyOn: Fixtures.today + 3,
        archivedSchedules: const [Fixtures.vowEvening],
      );
      expect(Vow.fromJson(archived.toJson()), archived);
      expect(Vow.fromJson(Fixtures.evenings.toJson()), Fixtures.evenings);
    });

    test('a mode this version does not know is refused as it is read', () {
      final json = {...Fixtures.evenings.toJson(), 'mode': 'strict'};
      expect(
        () => Vow.fromJson(json),
        throwsA(
          isA<ScheduleValidationException>().having(
            (error) => error.code,
            'code',
            'invalid_vow_mode',
          ),
        ),
      );
    });

    test('knows its period', () {
      const vow = Fixtures.evenings;
      expect(vow.isInForce(Fixtures.today - 1), isFalse);
      expect(vow.isInForce(Fixtures.today), isTrue);
      expect(vow.isInForce(Fixtures.today + 29), isTrue);
      expect(vow.isInForce(Fixtures.today + 30), isFalse);
      expect(vow.lengthInDays, 30);

      final ended = vow.copyWith(endedEarlyOn: Fixtures.today + 5);
      expect(ended.isInForce(Fixtures.today + 4), isTrue);
      expect(ended.isInForce(Fixtures.today + 5), isFalse);
      expect(ended.lastInForceDay, Fixtures.today + 4);
      expect(ended.isFinished(Fixtures.today), isTrue);
      expect(vow.copyWith(committedOn: null).isInForce(Fixtures.today), isFalse);
    });

    test('progress counts its days and stops at an early end', () {
      const vow = Fixtures.evenings;
      expect(VowEngine.dayNumber(vow, Fixtures.today - 1), isNull);
      expect(VowEngine.dayNumber(vow, Fixtures.today), 1);
      expect(VowEngine.dayNumber(vow, Fixtures.today + 11), 12);
      expect(VowEngine.dayNumber(vow, Fixtures.today + 90), 30);
      final ended = vow.copyWith(endedEarlyOn: Fixtures.today + 5);
      expect(VowEngine.dayNumber(ended, Fixtures.today + 20), 5);
      expect(VowEngine.dayNumber(vow.copyWith(lastDay: null), Fixtures.today + 400), 401);
    });
  });

  group('lifecycle through the simulated engine', () {
    late ManualClock clock;
    late FakeProtectionGateway gateway;

    // A draft of the thirty-day vow, with no schedules yet.
    final draft = Fixtures.evenings.copyWith(committedOn: null);

    setUp(() {
      clock = ManualClock(Fixtures.mondayMorning);
      gateway = FakeProtectionGateway(now: clock.now)
        ..seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
    });

    Future<PolicyChangeResult> request(PolicyChangeRequest change) =>
        gateway.requestPolicyChange(change);

    Future<VowState> stateNow() async {
      final policy = await gateway.getPolicy();
      return policy.stateOf(policy.vowWithId('evenings')!);
    }

    Future<void> makeTheVow() async {
      expect(
        (await request(PolicyChangeRequest.upsertVow(draft))).outcome,
        PolicyChangeOutcome.applied,
      );
      expect(
        (await request(const PolicyChangeRequest.upsertSchedule(Fixtures.vowEvening))).outcome,
        PolicyChangeOutcome.applied,
      );
      expect(
        (await request(const PolicyChangeRequest.commitVow('evenings'))).outcome,
        PolicyChangeOutcome.applied,
      );
    }

    test('a draft is free to change and shields nothing', () async {
      await request(PolicyChangeRequest.upsertVow(draft));
      await request(const PolicyChangeRequest.upsertSchedule(Fixtures.vowEvening));
      expect(await stateNow(), VowState.draft);

      // Nothing about a draft waits, not even deleting it with its schedule.
      final deleted = await request(const PolicyChangeRequest.deleteVow('evenings'));
      expect(deleted.outcome, PolicyChangeOutcome.applied);
      expect(deleted.policy.vows, isEmpty);
      expect(deleted.policy.schedules, [Fixtures.office, Fixtures.sleep]);
    });

    test('a vow cannot be made without a schedule', () async {
      await request(PolicyChangeRequest.upsertVow(draft));
      final result = await request(const PolicyChangeRequest.commitVow('evenings'));
      expect(result.outcome, PolicyChangeOutcome.rejected);
      expect(result.errorCode, 'vow_has_no_schedules');
    });

    test('making a vow applies at once and puts it in force', () async {
      await makeTheVow();
      final policy = await gateway.getPolicy();
      expect(policy.vowWithId('evenings')!.committedOn, Fixtures.today);
      expect(policy.today, Fixtures.today);
      expect(await stateNow(), VowState.active);

      clock.set(DateTime(2026, 3, 2, 20));
      final status = await gateway.getProtectionStatus();
      expect(status.activeScheduleNames, contains('Quiet evening'));
    });

    test('ending a vow early waits for its delay, then its schedules stop', () async {
      await makeTheVow();

      final end = await request(const PolicyChangeRequest.endVow('evenings'));
      expect(end.outcome, PolicyChangeOutcome.scheduled);
      expect(end.effectiveAt, clock.now().add(const Duration(hours: 24)));
      expect(end.reasons, contains(ReductionReason.commitmentShortened));
      expect(await stateNow(), VowState.recoveryPending);

      // Still in force tonight.
      clock.set(DateTime(2026, 3, 2, 20));
      expect((await gateway.getProtectionStatus()).activeScheduleNames, contains('Quiet evening'));

      // A day later the early end has applied: from that day on, nothing.
      clock.set(DateTime(2026, 3, 3, 20));
      final status = await gateway.getProtectionStatus();
      expect(status.activeScheduleNames, isNot(contains('Quiet evening')));
      expect(await stateNow(), VowState.interrupted);
    });

    test('a vow in force cannot be deleted; once it has finished it can', () async {
      await makeTheVow();

      final refused = await request(const PolicyChangeRequest.deleteVow('evenings'));
      expect(refused.outcome, PolicyChangeOutcome.rejected);
      expect(refused.errorCode, 'vow_in_force');

      // Two days after its last day its schedule is filed away with it.
      clock.set(DateTime(2026, 4, 2, 9));
      await gateway.getProtectionStatus();
      final settled = await gateway.getPolicy();
      expect(settled.stateOf(settled.vowWithId('evenings')!), VowState.completed);
      expect(settled.schedules, [Fixtures.office, Fixtures.sleep]);
      expect(settled.vowWithId('evenings')!.archivedSchedules, const [Fixtures.vowEvening]);

      final deleted = await request(const PolicyChangeRequest.deleteVow('evenings'));
      expect(deleted.outcome, PolicyChangeOutcome.applied);
      expect(deleted.policy.vows, isEmpty);
    });

    test('a Vow-mode vow stays strict with strict mode off', () async {
      gateway.seedActivePolicy(
        schedules: const [Fixtures.office, Fixtures.sleep],
        strictMode: false,
      );
      await makeTheVow();

      final shorten = await request(
        PolicyChangeRequest.upsertVow(Fixtures.evenings.copyWith(lastDay: Fixtures.today + 6)),
      );
      expect(shorten.outcome, PolicyChangeOutcome.scheduled);
      expect(shorten.reasons, contains(ReductionReason.commitmentShortened));
    });

    test('a mindful vow ends at once', () async {
      final mindful = draft.copyWith(mode: VowMode.mindful, cooldownMinutes: 0);
      await request(PolicyChangeRequest.upsertVow(mindful));
      await request(const PolicyChangeRequest.upsertSchedule(Fixtures.vowEvening));
      await request(const PolicyChangeRequest.commitVow('evenings'));

      final end = await request(const PolicyChangeRequest.endVow('evenings'));
      expect(end.outcome, PolicyChangeOutcome.applied);
      expect(await stateNow(), VowState.interrupted);
    });

    test('extending a vow is a strengthening and applies at once', () async {
      await makeTheVow();
      final extend = await request(
        PolicyChangeRequest.upsertVow(Fixtures.evenings.copyWith(lastDay: Fixtures.today + 59)),
      );
      expect(extend.outcome, PolicyChangeOutcome.applied);
      expect(extend.policy.vowWithId('evenings')!.lastDay, Fixtures.today + 59);
    });

    test('moving a schedule out of a vow waits for the vow', () async {
      await makeTheVow();
      final moved = await request(
        PolicyChangeRequest.upsertSchedule(Fixtures.vowEvening.inVow(null)),
      );
      // Strict mode is on with the same delay, so the policy's own rules are
      // as strict as the vow's and nothing is lost.
      expect(moved.outcome, PolicyChangeOutcome.applied);

      gateway.seedActivePolicy(
        schedules: const [Fixtures.office, Fixtures.sleep, Fixtures.vowEvening],
        strictMode: false,
        vows: const [Fixtures.evenings],
      );
      final loosened = await request(
        PolicyChangeRequest.upsertSchedule(Fixtures.vowEvening.inVow(null)),
      );
      expect(loosened.outcome, PolicyChangeOutcome.scheduled);
      expect(loosened.reasons, [ReductionReason.coverageReduced]);
    });

    test('deleting a finished vow drops changes waiting on its schedules', () async {
      gateway.seedActivePolicy(
        schedules: const [Fixtures.office, Fixtures.sleep, Fixtures.vowEvening],
        vows: [Fixtures.evenings.copyWith(lastDay: Fixtures.today + 1)],
      );
      // Pausing its schedule while the vow is in force waits.
      final pause = await request(
        PolicyChangeRequest.upsertSchedule(Fixtures.vowEvening.copyWith(isEnabled: false)),
      );
      expect(pause.outcome, PolicyChangeOutcome.scheduled);

      // Three days on the vow has finished; the pause never applied.
      clock.advance(const Duration(days: 3));
      final policy = await gateway.getPolicy();
      expect(policy.schedulesOf('evenings'), const [Fixtures.vowEvening]);
      expect(policy.pendingChanges, hasLength(1));

      final deleted = await request(const PolicyChangeRequest.deleteVow('evenings'));
      expect(deleted.outcome, PolicyChangeOutcome.applied);
      expect(deleted.policy.pendingChanges, isEmpty);
      expect(deleted.policy.schedules, [Fixtures.office, Fixtures.sleep]);
    });

    test('a vow cannot start more than a year ahead', () async {
      final far = draft.copyWith(startDay: Fixtures.today + 400, lastDay: Fixtures.today + 410);
      await request(PolicyChangeRequest.upsertVow(far));
      await request(const PolicyChangeRequest.upsertSchedule(Fixtures.vowEvening));
      final result = await request(const PolicyChangeRequest.commitVow('evenings'));
      expect(result.errorCode, 'vow_start_too_far');
    });

    test('a simulated week shows the vow starting', () async {
      final soon = draft.copyWith(startDay: Fixtures.today + 2, lastDay: Fixtures.today + 4);
      await request(PolicyChangeRequest.upsertVow(soon));
      await request(const PolicyChangeRequest.upsertSchedule(Fixtures.vowEvening));
      await request(const PolicyChangeRequest.commitVow('evenings'));

      final simulation = await gateway.simulatePolicy();
      final starts = simulation.notes.where((note) => note.code == SimulationNoteCode.vowStarts);
      expect(starts.single.dayIndex, 2);
      expect(starts.single.vowId, 'evenings');
      final ends = simulation.notes.where((note) => note.code == SimulationNoteCode.vowEnds);
      expect(ends.single.dayIndex, 4);
      // The evening is protected only on the vow's three days.
      final eveningDays = [
        for (final (index, day) in simulation.days.indexed)
          if (day.segments.any((segment) => segment.scheduleIds.contains('vow-evening'))) index,
      ];
      expect(eveningDays, [2, 3, 4]);
    });
  });

  group('rules without the engine', () {
    test('a policy without vows assesses exactly as before vows existed', () {
      const policy = PolicyRules(
        activated: true,
        strictMode: true,
        cooldownMinutes: 1440,
        denyAppRemoval: false,
        schedules: [Fixtures.office, Fixtures.sleep],
      );
      const shorten = StrictOperation(
        kind: StrictOperationKind.upsertSchedule,
        schedule: Fixtures.shorterOffice,
      );
      for (final today in const [0, Fixtures.today, Fixtures.today + 1000]) {
        final assessment = StrictPolicy.assess(shorten, policy, today: today);
        expect(assessment.removedMinutesPerWeek, 300);
        expect(assessment.delaySeconds, 24 * 3600);
      }
    });
  });
}
