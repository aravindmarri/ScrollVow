import 'package:flutter_test/flutter_test.dart';
import 'package:scrollvow/core/platform/fake_protection_gateway.dart';
import 'package:scrollvow/core/platform/gateway_selector.dart';
import 'package:scrollvow/core/platform/pigeon_protection_gateway.dart';
import 'package:scrollvow/core/platform/protection_gateway.dart';
import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/core/utilities/clock.dart';
import 'package:flutter/foundation.dart';

import '../../support/fixtures.dart';

// The debug gateway follows the same strict-mode rules as the native engine
// (both use the rules checked by the shared vectors). These tests exercise the
// flows the UI relies on: pending changes, cancelling, the PIN gate.

void main() {
  late ManualClock clock;
  late FakeProtectionGateway gateway;

  setUp(() {
    clock = ManualClock(Fixtures.mondayMorning);
    gateway = FakeProtectionGateway(now: clock.now)
      ..seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
  });

  group('pending changes', () {
    test('a reduction is scheduled and the current schedule stays in force', () async {
      final result = await gateway.requestPolicyChange(
        const PolicyChangeRequest.upsertSchedule(Fixtures.shorterOffice),
      );

      expect(result.outcome, PolicyChangeOutcome.scheduled);
      expect(result.effectiveAt, clock.now().add(const Duration(hours: 24)));
      expect(result.policy.schedules.first, Fixtures.office);
      expect(result.policy.pendingChanges, hasLength(1));
      expect(result.policy.pendingChanges.single.targetKey, 'schedule:office');
      expect(result.policy.pendingChanges.single.isReady, isFalse);
    });

    test('it takes effect only after the delay has passed', () async {
      await gateway.requestPolicyChange(
        const PolicyChangeRequest.upsertSchedule(Fixtures.shorterOffice),
      );

      clock.advance(const Duration(hours: 23));
      await gateway.reconcileProtection();
      expect((await gateway.getPolicy()).schedules.first, Fixtures.office);

      clock.advance(const Duration(hours: 2));
      expect((await gateway.getPendingChanges()).single.isReady, isTrue);
      await gateway.reconcileProtection();
      final policy = await gateway.getPolicy();
      expect(policy.schedules.first, Fixtures.shorterOffice);
      expect(policy.pendingChanges, isEmpty);
    });

    test('an increase applies immediately', () async {
      final result = await gateway.requestPolicyChange(
        const PolicyChangeRequest.upsertSchedule(Fixtures.longerOffice),
      );
      expect(result.outcome, PolicyChangeOutcome.applied);
      expect(result.policy.schedules.first, Fixtures.longerOffice);
      expect(result.policy.pendingChanges, isEmpty);
    });

    test('cancelling a pending change keeps protection as it was', () async {
      final scheduled = await gateway.requestPolicyChange(
        const PolicyChangeRequest.setStrictMode(enabled: false),
      );
      final changeId = scheduled.policy.pendingChanges.single.id;

      final policy = await gateway.cancelPendingChange(changeId);

      expect(policy.pendingChanges, isEmpty);
      expect(policy.strictMode, isTrue);
      clock.advance(const Duration(days: 2));
      await gateway.reconcileProtection();
      expect((await gateway.getPolicy()).strictMode, isTrue);
    });

    test('a newer request for the same target replaces the older one', () async {
      await gateway.requestPolicyChange(
        const PolicyChangeRequest.upsertSchedule(Fixtures.shorterOffice),
      );
      clock.advance(const Duration(hours: 1));
      final second = await gateway.requestPolicyChange(
        const PolicyChangeRequest.deleteSchedule('office'),
      );

      expect(second.policy.pendingChanges, hasLength(1));
      expect(second.policy.pendingChanges.single.kind, PolicyOperationKind.deleteSchedule);
    });

    test('progress never exceeds the requirement', () async {
      await gateway.requestPolicyChange(const PolicyChangeRequest.setStrictMode(enabled: false));
      clock.advance(const Duration(hours: 12));
      expect((await gateway.getPendingChanges()).single.progress, closeTo(0.5, 0.01));
      clock.advance(const Duration(days: 3));
      expect((await gateway.getPendingChanges()).single.progress, 1);
    });

    test('preview reports the delay without changing anything', () async {
      final preview = await gateway.previewPolicyChange(
        const PolicyChangeRequest.deleteSchedule('office'),
      );
      expect(preview.isValid, isTrue);
      expect(preview.willBeDelayed, isTrue);
      expect(preview.delaySeconds, 24 * 3600);
      expect(preview.removedMinutesPerWeek, 2400);
      expect((await gateway.getPolicy()).pendingChanges, isEmpty);
    });

    test('invalid requests are refused', () async {
      final result = await gateway.requestPolicyChange(
        const PolicyChangeRequest.deleteSchedule('missing'),
      );
      expect(result.outcome, PolicyChangeOutcome.rejected);
      expect(result.errorCode, 'schedule_not_found');
    });
  });

  group('accountability PIN', () {
    setUp(() => gateway.seedPin('482193'));

    test('a reducing change needs the PIN before it can even be scheduled', () async {
      const request = PolicyChangeRequest.deleteSchedule('office');
      expect((await gateway.previewPolicyChange(request)).requiresPin, isTrue);

      final withoutPin = await gateway.requestPolicyChange(request);
      expect(withoutPin.outcome, PolicyChangeOutcome.pinRequired);
      expect(withoutPin.policy.pendingChanges, isEmpty);

      final wrongPin = await gateway.requestPolicyChange(request.withPin('000001'));
      expect(wrongPin.outcome, PolicyChangeOutcome.pinInvalid);
      expect(wrongPin.policy.pendingChanges, isEmpty);
    });

    test('the correct PIN schedules the change - it does not skip the delay', () async {
      final result = await gateway.requestPolicyChange(
        const PolicyChangeRequest.deleteSchedule('office').withPin('482193'),
      );
      expect(result.outcome, PolicyChangeOutcome.scheduled);
      expect(result.policy.schedules, hasLength(2));
    });

    test('an increase never needs the PIN', () async {
      final result = await gateway.requestPolicyChange(
        const PolicyChangeRequest.upsertSchedule(Fixtures.longerOffice),
      );
      expect(result.outcome, PolicyChangeOutcome.applied);
    });

    test('repeated wrong PINs lock entry', () async {
      const request = PolicyChangeRequest.deleteSchedule('office');
      await gateway.requestPolicyChange(request.withPin('000001'));
      await gateway.requestPolicyChange(request.withPin('000002'));
      final third = await gateway.requestPolicyChange(request.withPin('000003'));
      expect(third.outcome, PolicyChangeOutcome.pinLockedOut);

      final locked = await gateway.requestPolicyChange(request.withPin('482193'));
      expect(locked.outcome, PolicyChangeOutcome.pinLockedOut);

      clock.advance(const Duration(seconds: 61));
      final unlocked = await gateway.requestPolicyChange(request.withPin('482193'));
      expect(unlocked.outcome, PolicyChangeOutcome.scheduled);
    });

    test('forgotten-PIN recovery needs no PIN and waits 72 hours', () async {
      final result = await gateway.requestPolicyChange(
        const PolicyChangeRequest.resetAccountabilityPin(),
      );
      expect(result.outcome, PolicyChangeOutcome.scheduled);
      expect(result.effectiveAt, clock.now().add(const Duration(hours: 72)));

      final status = await gateway.getAccountabilityStatus();
      expect(status.isPinSet, isTrue);
      expect(status.resetPending, isTrue);

      clock.advance(const Duration(hours: 73));
      await gateway.reconcileProtection();
      expect((await gateway.getAccountabilityStatus()).isPinSet, isFalse);
    });

    test('changing the PIN requires the current one', () async {
      expect((await gateway.setAccountabilityPin('907351')).result, PinResult.currentPinRequired);
      expect(
        (await gateway.setAccountabilityPin('907351', currentPin: '000001')).result,
        PinResult.incorrect,
      );
      expect(
        (await gateway.setAccountabilityPin('907351', currentPin: '482193')).isSuccess,
        isTrue,
      );
      expect((await gateway.verifyAccountabilityPin('907351')).isSuccess, isTrue);
    });
  });

  group('selection', () {
    test('additions apply immediately', () async {
      gateway.nextPickerSelection = const SelectionSummary(
        applicationCount: 5,
        categoryCount: 2,
        webDomainCount: 1,
      );
      final summary = await gateway.presentActivityPicker();
      expect(summary.outcome, SelectionOutcome.applied);
      expect(summary.applicationCount, 5);
    });

    test('removals wait, while additions in the same edit apply now', () async {
      gateway.nextPickerSelection = const SelectionSummary(
        applicationCount: 1,
        categoryCount: 1,
        webDomainCount: 4,
      );
      final summary = await gateway.presentActivityPicker();

      expect(summary.outcome, SelectionOutcome.reductionScheduled);
      expect(summary.applicationCount, 3, reason: 'the removal has not happened yet');
      expect(summary.webDomainCount, 4, reason: 'the addition is already in force');
      expect(summary.hasPendingReduction, isTrue);

      clock.advance(const Duration(hours: 25));
      await gateway.reconcileProtection();
      expect((await gateway.getSelectionSummary()).applicationCount, 1);
    });

    test('cancelling the picker changes nothing', () async {
      gateway.nextPickerSelection = null;
      final summary = await gateway.presentActivityPicker();
      expect(summary.outcome, SelectionOutcome.cancelled);
      expect(summary.applicationCount, 3);
    });

    test('more than iOS can shield is refused', () async {
      gateway.nextPickerSelection = const SelectionSummary(
        applicationCount: 51,
        categoryCount: 0,
        webDomainCount: 0,
      );
      expect((await gateway.presentActivityPicker()).outcome, SelectionOutcome.limitExceeded);
    });
  });

  group('status', () {
    test('active inside a protected window', () async {
      final status = await gateway.getProtectionStatus();
      expect(status.state, ProtectionState.active);
      expect(status.activeScheduleNames, ['Office hours']);
      expect(status.releaseAt, DateTime(2026, 3, 2, 17));
    });

    test('scheduled between windows', () async {
      clock.set(Fixtures.mondayEvening);
      final status = await gateway.getProtectionStatus();
      expect(status.state, ProtectionState.scheduled);
      expect(status.nextStartAt, DateTime(2026, 3, 2, 23));
      expect(status.nextScheduleName, 'Sleep');
    });

    test('never active without authorization', () async {
      gateway.authorization = const AuthorizationStatus(
        state: AuthorizationState.revoked,
        canRequest: true,
      );
      final status = await gateway.getProtectionStatus();
      expect(status.state, ProtectionState.authorizationRequired);
      expect(status.activeKinds, isEmpty);
    });

    test('degraded when nothing is selected', () async {
      gateway = FakeProtectionGateway(now: clock.now)
        ..seedActivePolicy(schedules: const [Fixtures.office], selection: SelectionSummary.empty);
      expect((await gateway.getProtectionStatus()).state, ProtectionState.degraded);
    });

    test('sessions are recorded on transitions', () async {
      await gateway.getProtectionStatus();
      clock.set(Fixtures.mondayEvening);
      await gateway.getProtectionStatus();
      final types = (await gateway.getProtectionEvents()).map((event) => event.type).toList();
      expect(types, [ProtectionEventType.sessionStarted, ProtectionEventType.sessionEnded]);
    });
  });

  group('blocked lists', () {
    const createSocial = PolicyChangeRequest.createSelectionList('Social');

    /// Office hours on the main list, evenings on "Social" (two apps).
    FakeProtectionGateway withSocialInUse() => FakeProtectionGateway(now: clock.now)
      ..seedActivePolicy(
        schedules: const [Fixtures.office, Fixtures.evening],
        lists: const [Fixtures.social],
      );

    test('a new list takes the lowest free slot and starts empty', () async {
      final first = await gateway.requestPolicyChange(
        const PolicyChangeRequest.createSelectionList('  Social  '),
      );
      expect(first.outcome, PolicyChangeOutcome.applied);
      expect(first.policy.selectionLists, const [SelectionList(slot: 1, name: 'Social')]);

      await gateway.requestPolicyChange(const PolicyChangeRequest.createSelectionList('Games'));
      await gateway.requestPolicyChange(const PolicyChangeRequest.deleteSelectionList(1));
      final reused = await gateway.requestPolicyChange(
        const PolicyChangeRequest.createSelectionList('News'),
      );
      expect(reused.policy.selectionLists, const [
        SelectionList(slot: 1, name: 'News'),
        SelectionList(slot: 2, name: 'Games'),
      ]);
    });

    test('names must differ, whatever their case', () async {
      await gateway.requestPolicyChange(createSocial);
      final duplicate = await gateway.requestPolicyChange(
        const PolicyChangeRequest.createSelectionList('social'),
      );
      expect(duplicate.outcome, PolicyChangeOutcome.rejected);
      expect(duplicate.errorCode, 'duplicate_list_name');
      expect(duplicate.policy.selectionLists, hasLength(1));
    });

    test('there is room for eight lists and no more', () async {
      for (var index = 1; index <= 8; index++) {
        final result = await gateway.requestPolicyChange(
          PolicyChangeRequest.createSelectionList('List $index'),
        );
        expect(result.outcome, PolicyChangeOutcome.applied, reason: 'list $index');
      }
      final ninth = await gateway.requestPolicyChange(
        const PolicyChangeRequest.createSelectionList('One too many'),
      );
      expect(ninth.outcome, PolicyChangeOutcome.rejected);
      expect(ninth.errorCode, 'too_many_lists');
    });

    test('renaming a list changes nothing that is blocked, so it never waits', () async {
      await gateway.requestPolicyChange(createSocial);
      const rename = PolicyChangeRequest.renameSelectionList(1, 'Evenings');

      final preview = await gateway.previewPolicyChange(rename);
      expect(preview.isValid, isTrue);
      expect(preview.isReduction, isFalse);
      expect(preview.willBeDelayed, isFalse);

      final renamed = await gateway.requestPolicyChange(rename);
      expect(renamed.outcome, PolicyChangeOutcome.applied);
      expect(renamed.policy.listName(1), 'Evenings');
    });

    test('each list has a selection of its own', () async {
      await gateway.requestPolicyChange(createSocial);
      gateway.nextPickerSelection = const SelectionSummary(
        applicationCount: 2,
        categoryCount: 0,
        webDomainCount: 1,
      );

      final summary = await gateway.presentActivityPicker(slot: 1);

      expect(summary.outcome, SelectionOutcome.applied);
      expect(summary.slot, 1);
      expect(summary.total, 3);
      expect((await gateway.getSelectionSummary()).total, 4, reason: 'the main list is untouched');
      final policy = await gateway.getPolicy();
      expect(policy.selectionLists.single.itemCount, 3);
      expect(policy.applicationCount, 3);
    });

    test('the picker refuses a list that does not exist', () async {
      final summary = await gateway.presentActivityPicker(slot: 4);
      expect(summary.outcome, SelectionOutcome.failed);
    });

    test('taking items off a list no schedule uses applies at once', () async {
      await gateway.requestPolicyChange(createSocial);
      gateway.nextPickerSelection = const SelectionSummary(
        applicationCount: 5,
        categoryCount: 0,
        webDomainCount: 0,
      );
      await gateway.presentActivityPicker(slot: 1);

      gateway.nextPickerSelection = const SelectionSummary(
        applicationCount: 1,
        categoryCount: 0,
        webDomainCount: 0,
      );
      final summary = await gateway.presentActivityPicker(slot: 1);

      expect(summary.outcome, SelectionOutcome.applied);
      expect(summary.applicationCount, 1);
      expect((await gateway.getPolicy()).pendingChanges, isEmpty);
    });

    test('taking items off a list a schedule uses waits for the delay', () async {
      gateway = withSocialInUse();
      gateway.nextPickerSelection = const SelectionSummary(
        applicationCount: 1,
        categoryCount: 0,
        webDomainCount: 0,
      );

      final summary = await gateway.presentActivityPicker(slot: 1);

      expect(summary.outcome, SelectionOutcome.reductionScheduled);
      expect(summary.applicationCount, 2, reason: 'the removal has not happened yet');
      final pending = (await gateway.getPolicy()).pendingChanges.single;
      expect(pending.targetKey, 'selection:1');
      expect(pending.summary, 'Remove items from “Social”');
      expect(
        (await gateway.getSelectionSummary()).hasPendingReduction,
        isFalse,
        reason: 'the main list has nothing waiting',
      );

      clock.advance(const Duration(hours: 25));
      await gateway.reconcileProtection();
      expect((await gateway.getSelectionSummary(slot: 1)).applicationCount, 1);
    });

    test('a list a schedule uses cannot be deleted, even if the schedule is paused', () async {
      gateway = FakeProtectionGateway(now: clock.now)
        ..seedActivePolicy(
          schedules: [Fixtures.office, Fixtures.evening.copyWith(isEnabled: false)],
          lists: const [Fixtures.social],
        );
      const delete = PolicyChangeRequest.deleteSelectionList(1);

      final preview = await gateway.previewPolicyChange(delete);
      expect(preview.isValid, isFalse);
      expect(preview.errorCode, 'list_in_use');

      final result = await gateway.requestPolicyChange(delete);
      expect(result.outcome, PolicyChangeOutcome.rejected);
      expect(result.errorCode, 'list_in_use');
      expect(result.policy.selectionLists, hasLength(1));
    });

    test('deleting an unused list removes it and what was chosen for it', () async {
      await gateway.requestPolicyChange(createSocial);
      await gateway.presentActivityPicker(slot: 1);

      final deleted = await gateway.requestPolicyChange(
        const PolicyChangeRequest.deleteSelectionList(1),
      );

      expect(deleted.outcome, PolicyChangeOutcome.applied);
      expect(deleted.policy.selectionLists, isEmpty);
      expect((await gateway.getSelectionSummary(slot: 1)).total, 0);
    });

    test('moving a schedule to another list counts as removing protection', () async {
      gateway = FakeProtectionGateway(now: clock.now)
        ..seedActivePolicy(
          schedules: const [Fixtures.office, Fixtures.sleep],
          lists: const [Fixtures.social],
        );
      final move = PolicyChangeRequest.upsertSchedule(Fixtures.office.onList(1));

      final preview = await gateway.previewPolicyChange(move);
      expect(preview.isReduction, isTrue);
      expect(preview.removedMinutesPerWeek, 2400);

      final result = await gateway.requestPolicyChange(move);
      expect(result.outcome, PolicyChangeOutcome.scheduled);
      expect(result.policy.schedules.first.selectionSlot, isNull, reason: 'it has not moved yet');
    });

    test('unless the new list is known to contain everything the old one does', () async {
      gateway = FakeProtectionGateway(now: clock.now)
        ..seedActivePolicy(
          schedules: const [Fixtures.office, Fixtures.sleep],
          lists: const [Fixtures.social],
        )
        // The main list (0) is contained in "Social" (1).
        ..listSupersets = const [
          [0, 1],
        ];

      final result = await gateway.requestPolicyChange(
        PolicyChangeRequest.upsertSchedule(Fixtures.office.onList(1)),
      );

      expect(result.outcome, PolicyChangeOutcome.applied);
      expect(result.policy.schedules.first.selectionSlot, 1);
    });

    test('a schedule cannot be put on a list that does not exist', () async {
      final result = await gateway.requestPolicyChange(
        PolicyChangeRequest.upsertSchedule(Fixtures.office.onList(3)),
      );
      expect(result.outcome, PolicyChangeOutcome.rejected);
      expect(result.errorCode, 'unknown_selection_list');
    });

    test('only the lists that should be shielded now are intended', () async {
      gateway = withSocialInUse();

      // Monday 10:00: office hours, on the main list.
      expect((await gateway.getProtectionStatus()).activeScheduleNames, ['Office hours']);

      // Monday 19:00: the evening schedule, on "Social".
      clock.set(DateTime(2026, 3, 2, 19));
      final evening = await gateway.getProtectionStatus();
      expect(evening.state, ProtectionState.active);
      expect(evening.activeScheduleNames, ['Evening']);
    });
  });

  group('protection health', () {
    test('active means the plan and the records agree, not that a shield was seen', () async {
      final report = (await gateway.getProtectionStatus()).integrity;
      expect(report.state, IntegrityState.active);
      expect(report.intended, isTrue);
      expect(report.observed, ObservedState.match);
      expect(report.evidence, EvidenceLevel.never);
      expect(report.findings, isEmpty);
      expect(report.shieldsSeenCount, 0);
    });

    test('a shield seen in this stretch is evidence; one seen before it is not', () async {
      await gateway.getProtectionStatus(); // The stretch is first noticed at 10:00.
      gateway.lastShieldSeenAt = clock.now().subtract(const Duration(hours: 3));
      expect((await gateway.getProtectionStatus()).integrity.evidence, EvidenceLevel.seenEarlier);

      clock.advance(const Duration(minutes: 5));
      gateway.recordShieldSeen();
      final report = (await gateway.getProtectionStatus()).integrity;
      expect(report.evidence, EvidenceLevel.seenThisWindow);
      expect(report.lastShieldSeenAt, clock.now());
      expect(report.protectedSince, Fixtures.mondayMorning);
      expect(report.shieldsSeenCount, 1);
    });

    test('nothing is expected of iOS outside protected hours', () async {
      gateway.recordShieldSeen();
      clock.set(Fixtures.mondayEvening);
      final report = (await gateway.getProtectionStatus()).integrity;
      expect(report.state, IntegrityState.scheduled);
      expect(report.intended, isFalse);
      expect(report.evidence, EvidenceLevel.notApplicable);
    });

    test('revoked access is reported as such, with the way back', () async {
      gateway.authorization = const AuthorizationStatus(
        state: AuthorizationState.revoked,
        canRequest: true,
      );
      final status = await gateway.getProtectionStatus();
      expect(status.integrity.state, IntegrityState.awaitingAuthorization);
      expect(status.integrity.observed, ObservedState.unknown);
      expect(status.integrity.findings, const [
        IntegrityFinding(
          code: IntegrityCode.authorizationRevoked,
          severity: FindingSeverity.critical,
          action: FindingAction.authorize,
        ),
      ]);
      expect(status.issues, ['authorization_revoked']);
    });

    test('an empty list that a schedule uses is named', () async {
      gateway = FakeProtectionGateway(now: clock.now)
        ..seedActivePolicy(
          schedules: const [Fixtures.office, Fixtures.evening],
          lists: const [SelectionList(slot: 1, name: 'Social')],
        );
      final status = await gateway.getProtectionStatus();
      expect(status.state, ProtectionState.degraded);
      expect(status.integrity.findings, const [
        IntegrityFinding(
          code: IntegrityCode.selectionEmpty,
          severity: FindingSeverity.critical,
          action: FindingAction.chooseApps,
          slot: 1,
        ),
      ]);
    });

    test('boundaries the background check missed are reported, not hidden', () async {
      gateway.missedBoundaries = 1;
      expect(
        (await gateway.getProtectionStatus()).integrity.findings.single.code,
        IntegrityCode.monitorLate,
      );

      gateway.missedBoundaries = 3;
      final report = (await gateway.getProtectionStatus()).integrity;
      expect(report.findings.single.code, IntegrityCode.monitorNotRunning);
      expect(report.findings.single.action, FindingAction.reregister);
      expect(report.missedBoundaries, 3);
      expect(report.state, IntegrityState.active, reason: 'a late check does not lift a shield');
    });

    test('an unreadable configuration needs recovery', () async {
      gateway.policyReadable = false;
      final status = await gateway.getProtectionStatus();
      expect(status.state, ProtectionState.configurationError);
      expect(status.integrity.state, IntegrityState.recoveryRequired);
      expect(status.integrity.findings.single.action, FindingAction.restore);
    });

    test('opening Settings is a request the engine carries out', () async {
      expect(await gateway.openSystemSettings(), isTrue);
      expect(gateway.systemSettingsOpened, 1);
    });
  });

  group('simulation', () {
    test('the next seven days start today', () async {
      final simulation = await gateway.simulatePolicy();
      expect(simulation.startOfFirstDay, DateTime(2026, 3, 2));
      expect(simulation.days.map((day) => day.weekday).toList(), [0, 1, 2, 3, 4, 5, 6]);
      expect(simulation.days.first.protectedMinutes, 960);
      expect(simulation.totalProtectedMinutes, 5760);
      expect(simulation.totalMinutes, 7 * 1440);
      expect(simulation.changes, isEmpty);
      expect(simulation.activitiesRequired, 2);
      expect(simulation.activityLimit, 20);
    });

    test('a waiting change is drawn from the moment it may take effect', () async {
      await gateway.requestPolicyChange(const PolicyChangeRequest.deleteSchedule('office'));

      final simulation = await gateway.simulatePolicy();

      final marker = simulation.changes.single;
      expect((marker.dayIndex, marker.minuteOfDay), (1, 600));
      expect(marker.altersTimeline, isTrue);
      expect(marker.summary, 'Delete a schedule');
      // Monday keeps office hours, Tuesday keeps them until 10:00, then none.
      expect(simulation.days.take(3).map((day) => day.protectedMinutes).toList(), [960, 540, 480]);
      expect(
        (await gateway.getPolicy()).schedules,
        hasLength(2),
        reason: 'simulating changes nothing',
      );
    });

    test('a change that leaves the timetable alone is marked and alters nothing', () async {
      await gateway.requestPolicyChange(const PolicyChangeRequest.setStrictMode(enabled: false));
      final simulation = await gateway.simulatePolicy();
      expect(simulation.changes.single.altersTimeline, isFalse);
      expect(simulation.totalProtectedMinutes, 5760);
    });

    test('a draft is simulated in place of the schedules in force', () async {
      await gateway.requestPolicyChange(const PolicyChangeRequest.deleteSchedule('office'));

      final simulation = await gateway.simulatePolicy(draftSchedules: const [Fixtures.sleep]);

      expect(simulation.totalProtectedMinutes, 3360);
      expect(simulation.changes, isEmpty, reason: 'a draft is shown on its own');
      expect((await gateway.getPolicy()).schedules, hasLength(2), reason: 'nothing was saved');
    });

    test('a schedule on an empty list is pointed out', () async {
      gateway = FakeProtectionGateway(now: clock.now)
        ..seedActivePolicy(
          schedules: const [Fixtures.office, Fixtures.evening],
          lists: const [SelectionList(slot: 1, name: 'Social')],
        );
      final simulation = await gateway.simulatePolicy();
      final note = simulation.notes.singleWhere(
        (note) => note.code == SimulationNoteCode.listEmpty,
      );
      expect(note.scheduleId, 'evening');
      expect(note.slot, 1);
    });

    test('the number of days is kept between one and fourteen', () async {
      expect((await gateway.simulatePolicy(dayCount: 0)).days, hasLength(1));
      expect((await gateway.simulatePolicy(dayCount: 100)).days, hasLength(14));
    });
  });

  group('activation', () {
    late FakeProtectionGateway fresh;

    setUp(() => fresh = FakeProtectionGateway(now: clock.now));

    test('a restored configuration brings its lists back with it', () async {
      await fresh.requestAuthorization();
      await fresh.presentActivityPicker();

      final withoutLists = await fresh.activateProtection(
        const ActivationRequest(
          schedules: [Fixtures.office, Fixtures.evening],
          strictMode: true,
          cooldownMinutes: 1440,
          denyAppRemoval: false,
        ),
      );
      expect(withoutLists.errorCode, 'unknown_selection_list');

      final restored = await fresh.activateProtection(
        const ActivationRequest(
          schedules: [Fixtures.office, Fixtures.evening],
          strictMode: true,
          cooldownMinutes: 1440,
          denyAppRemoval: false,
          selectionLists: [Fixtures.social],
        ),
      );
      expect(restored.outcome, PolicyChangeOutcome.applied);
      expect(restored.policy.listName(1), 'Social');
      expect(restored.policy.schedules.last.selectionSlot, 1);
    });

    test('needs authorization, a selection and a schedule', () async {
      const request = ActivationRequest(
        schedules: [Fixtures.office],
        strictMode: true,
        cooldownMinutes: 1440,
        denyAppRemoval: false,
      );
      expect((await fresh.activateProtection(request)).outcome, PolicyChangeOutcome.unauthorized);

      await fresh.requestAuthorization();
      expect((await fresh.activateProtection(request)).errorCode, 'selection_empty');

      await fresh.presentActivityPicker();
      final activated = await fresh.activateProtection(request);
      expect(activated.outcome, PolicyChangeOutcome.applied);
      expect(activated.policy.isActivated, isTrue);
      expect(activated.monitoring?.isHealthy, isTrue);

      expect((await fresh.activateProtection(request)).errorCode, 'already_activated');
    });
  });

  group('bridge failures', () {
    test('a failing call surfaces as BridgeFailure', () async {
      gateway.failNextCallWith = const BridgeFailure(
        'channel-error',
        'Unable to establish connection',
      );
      expect(gateway.getPolicy, throwsA(isA<BridgeFailure>()));
    });
  });

  group('gateway selection', () {
    test('a release build always uses the real engine', () {
      for (final platform in TargetPlatform.values) {
        expect(
          selectGateway(isReleaseMode: true, platform: platform),
          isA<PigeonProtectionGateway>(),
          reason: platform.name,
        );
      }
    });

    test('iOS always uses the real engine', () {
      expect(
        selectGateway(isReleaseMode: false, platform: TargetPlatform.iOS),
        isA<PigeonProtectionGateway>(),
      );
    });

    test('the simulated engine is only for debug builds off iOS, and says so', () {
      final preview = selectGateway(isReleaseMode: false, platform: TargetPlatform.windows);
      expect(preview, isA<FakeProtectionGateway>());
      expect(preview.enforcesProtection, isFalse);
    });

    test('a release build off iOS is reported as unsupported', () {
      expect(isUnsupportedPlatform(isReleaseMode: true, platform: TargetPlatform.windows), isTrue);
      expect(isUnsupportedPlatform(isReleaseMode: true, platform: TargetPlatform.iOS), isFalse);
      expect(
        isUnsupportedPlatform(isReleaseMode: false, platform: TargetPlatform.windows),
        isFalse,
      );
    });
  });
}
