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

  group('activation', () {
    late FakeProtectionGateway fresh;

    setUp(() => fresh = FakeProtectionGateway(now: clock.now));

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
