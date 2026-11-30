import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollvow/core/platform/fake_protection_gateway.dart';
import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/core/utilities/clock.dart';

import '../../support/fixtures.dart';
import '../../support/test_app.dart';

// The simulated engine keeps a change history the way the native engine does
// (AppEngine.recordChange): every request, and what became of every waiting
// change. These tests pin down what the UI is built on.

void main() {
  group('the simulated engine records', () {
    late ManualClock clock;
    late FakeProtectionGateway gateway;

    setUp(() {
      clock = ManualClock(Fixtures.mondayMorning);
      gateway = FakeProtectionGateway(now: clock.now)
        ..seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
    });

    test('a change that applies at once', () async {
      await gateway.requestPolicyChange(
        const PolicyChangeRequest.upsertSchedule(Fixtures.longerOffice),
      );

      final history = await gateway.getChangeHistory();
      expect(history.single.event, ChangeEvent.applied);
      expect(history.single.kind, PolicyOperationKind.upsertSchedule);
      expect(history.single.targetKey, 'schedule:office');
      expect(history.single.delaySeconds, 0);
      expect(history.single.at, Fixtures.mondayMorning);
    });

    test('a waiting change, and its cancellation, newest first', () async {
      final result = await gateway.requestPolicyChange(
        const PolicyChangeRequest.setStrictMode(enabled: false),
      );
      clock.advance(const Duration(minutes: 5));
      await gateway.cancelPendingChange(result.policy.pendingChanges.single.id);

      final history = await gateway.getChangeHistory();
      expect(
        [for (final record in history) record.event],
        [ChangeEvent.cancelled, ChangeEvent.scheduled],
      );
      final scheduled = history.last;
      expect(scheduled.reasons, [ReductionReason.strictModeDisabled]);
      expect(scheduled.delaySeconds, 24 * 3600);
      expect(history.first.summary, scheduled.summary);
    });

    test('a waiting change applied once its delay has passed', () async {
      await gateway.requestPolicyChange(const PolicyChangeRequest.deleteSchedule('office'));
      clock.advance(const Duration(hours: 25));
      await gateway.getProtectionStatus();

      final history = await gateway.getChangeHistory();
      expect(history.first.event, ChangeEvent.appliedAfterWait);
      expect(history.first.targetKey, 'schedule:office');
      expect(history.first.delaySeconds, 24 * 3600);
    });

    test('a waiting change that can no longer apply is recorded as dropped', () async {
      // Deleting office waits; then the schedule disappears by another route.
      await gateway.requestPolicyChange(const PolicyChangeRequest.deleteSchedule('office'));
      gateway.seedActivePolicy(schedules: const [Fixtures.sleep]);
      clock.advance(const Duration(hours: 25));
      await gateway.getProtectionStatus();

      expect((await gateway.getChangeHistory()).first.event, ChangeEvent.dropped);
    });

    test('nothing that was refused', () async {
      final refused = await gateway.requestPolicyChange(
        const PolicyChangeRequest.deleteSchedule('missing'),
      );
      expect(refused.outcome, PolicyChangeOutcome.rejected);
      expect(await gateway.getChangeHistory(), isEmpty);
    });

    test('activation', () async {
      final fresh = FakeProtectionGateway(now: clock.now);
      await fresh.requestAuthorization();
      await fresh.presentActivityPicker();
      await fresh.activateProtection(
        const ActivationRequest(
          schedules: [Fixtures.office],
          strictMode: true,
          cooldownMinutes: 1440,
          denyAppRemoval: false,
        ),
      );

      final history = await fresh.getChangeHistory();
      expect(history.single.event, ChangeEvent.activated);
      expect(history.single.kind, isNull);
      expect(history.single.summary, 'Protection activated');
    });
  });

  group('the history screen', () {
    late TestHarness harness;

    setUp(() => harness = TestHarness());
    tearDown(() => harness.dispose());

    testWidgets('lists what happened, with the reason a change waited', (tester) async {
      useTallSurface(tester);
      harness.gateway.seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
      await harness.gateway.requestPolicyChange(
        const PolicyChangeRequest.setStrictMode(enabled: false),
      );
      await harness.pumpApp(tester);

      await tester.tap(find.widgetWithText(NavigationDestination, 'Settings'));
      await settle(tester);
      await tester.ensureVisible(find.byKey(const Key('history-link')));
      await tester.tap(find.byKey(const Key('history-link')));
      await settle(tester);

      expect(find.text('TODAY'), findsOneWidget);
      expect(find.text('Turn off strict mode'), findsOneWidget);
      expect(find.text('Requested, waiting · 10:00 AM'), findsOneWidget);
      expect(find.text('Waits 1 day because it turns off strict mode'), findsOneWidget);
      expect(find.textContaining('never in the diagnostics file'), findsOneWidget);
    });

    testWidgets('says so when there is nothing yet', (tester) async {
      useTallSurface(tester);
      harness.gateway.seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
      await harness.pumpApp(tester);

      await tester.tap(find.widgetWithText(NavigationDestination, 'Settings'));
      await settle(tester);
      await tester.ensureVisible(find.byKey(const Key('history-link')));
      await tester.tap(find.byKey(const Key('history-link')));
      await settle(tester);

      expect(find.text('No changes yet.'), findsOneWidget);
    });
  });
}
