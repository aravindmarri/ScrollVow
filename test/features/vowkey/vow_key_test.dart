import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollvow/core/platform/fake_protection_gateway.dart';
import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/core/utilities/clock.dart';
import 'package:scrollvow/features/protection/presentation/change_flow.dart';
import 'package:scrollvow/features/vowkey/presentation/vow_keys_screen.dart';

import '../../support/fixtures.dart';
import '../../support/test_app.dart';

// The native rules (salted digests, the 72-hour reset on both clocks, one use
// per showing) are held by the Swift tests. These cover what the simulated
// engine does with them, which is what the screens are tested against.

void main() {
  group('the simulated engine', () {
    late ManualClock clock;
    late FakeProtectionGateway gateway;
    const weaken = PolicyChangeRequest.deleteSchedule('office');

    setUp(() {
      clock = ManualClock(Fixtures.mondayMorning);
      gateway = FakeProtectionGateway(now: clock.now)
        ..seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
    });

    Future<void> addKey([String payload = 'tag-on-the-fridge']) async {
      gateway.nextScan = payload;
      final result = await gateway.registerVowKey(VowKeyKind.nfc, 'Fridge');
      expect(result.outcome, VowKeyOutcome.done);
    }

    test('without a key nothing extra is asked for', () async {
      expect((await gateway.previewPolicyChange(weaken)).requiresVowKey, isFalse);
      expect((await gateway.requestPolicyChange(weaken)).outcome, PolicyChangeOutcome.scheduled);
    });

    test('with a key, weakening needs it shown and still waits', () async {
      await addKey();
      expect((await gateway.previewPolicyChange(weaken)).requiresVowKey, isTrue);
      final refused = await gateway.requestPolicyChange(weaken);
      expect(refused.outcome, PolicyChangeOutcome.vowKeyRequired);
      expect(refused.policy.pendingChanges, isEmpty);

      expect((await gateway.presentVowKey(VowKeyKind.nfc)).outcome, VowKeyOutcome.done);
      final result = await gateway.requestPolicyChange(weaken);
      expect(result.outcome, PolicyChangeOutcome.scheduled);
    });

    test('strengthening never needs a key', () async {
      await addKey();
      const strengthen = PolicyChangeRequest.upsertSchedule(Fixtures.longerOffice);
      expect((await gateway.previewPolicyChange(strengthen)).requiresVowKey, isFalse);
      expect((await gateway.requestPolicyChange(strengthen)).outcome, PolicyChangeOutcome.applied);
    });

    test('one showing counts for one change, within two minutes', () async {
      await addKey();
      await gateway.presentVowKey(VowKeyKind.nfc);
      expect((await gateway.requestPolicyChange(weaken)).outcome, PolicyChangeOutcome.scheduled);
      expect(
        (await gateway.requestPolicyChange(const PolicyChangeRequest.deleteSchedule('sleep')))
            .outcome,
        PolicyChangeOutcome.vowKeyRequired,
      );

      await gateway.presentVowKey(VowKeyKind.nfc);
      clock.advance(const Duration(minutes: 3));
      expect(
        (await gateway.requestPolicyChange(const PolicyChangeRequest.deleteSchedule('sleep')))
            .outcome,
        PolicyChangeOutcome.vowKeyRequired,
      );
    });

    test('an unknown tag is not accepted', () async {
      await addKey();
      gateway.nextScan = 'some-other-tag';
      final result = await gateway.presentVowKey(VowKeyKind.nfc);
      expect(result.outcome, VowKeyOutcome.notRecognised);
      expect(
        (await gateway.requestPolicyChange(weaken)).outcome,
        PolicyChangeOutcome.vowKeyRequired,
      );
    });

    test('removing a key needs a key shown first', () async {
      await addKey();
      final id = (await gateway.getVowKeyStatus()).keys.single.id;
      expect((await gateway.removeVowKey(id)).outcome, VowKeyOutcome.rejected);
      await gateway.presentVowKey(VowKeyKind.nfc);
      final removed = await gateway.removeVowKey(id);
      expect(removed.outcome, VowKeyOutcome.done);
      expect(removed.status.hasKeys, isFalse);
    });

    test('lost keys are forgotten after 72 hours, and the request can be withdrawn', () async {
      await addKey();
      final requested = await gateway.requestVowKeyReset();
      expect(requested.status.resetDueAt, clock.now().add(const Duration(hours: 72)));

      clock.advance(const Duration(hours: 71));
      expect((await gateway.getVowKeyStatus()).hasKeys, isTrue);
      expect((await gateway.cancelVowKeyReset()).status.resetDueAt, isNull);

      await gateway.requestVowKeyReset();
      clock.advance(const Duration(hours: 72));
      expect((await gateway.getVowKeyStatus()).hasKeys, isFalse);
      expect((await gateway.previewPolicyChange(weaken)).requiresVowKey, isFalse);
    });

    test('at most three keys, each registered once', () async {
      await addKey('one-payload');
      gateway.nextScan = 'one-payload';
      expect(
        (await gateway.registerVowKey(VowKeyKind.nfc, 'Again')).outcome,
        VowKeyOutcome.rejected,
      );
      await addKey('two-payload');
      await addKey('three-payload');
      gateway.nextScan = 'four-payload';
      expect((await gateway.registerVowKey(VowKeyKind.qr, 'Four')).outcome, VowKeyOutcome.rejected);
    });
  });

  group('the screen', () {
    testWidgets('adds a key, and removing it asks for a key first', (tester) async {
      final harness = TestHarness();
      addTearDown(harness.dispose);
      harness.gateway.seedActivePolicy(schedules: const [Fixtures.office]);
      harness.gateway.nextScan = 'tag-on-the-fridge';
      await harness.pumpWidget(tester, const VowKeysScreen());

      expect(find.byKey(const Key('vowkey-empty')), findsOneWidget);
      await tester.tap(find.byKey(const Key('vowkey-add')));
      await settle(tester);
      await tester.enterText(find.byKey(const Key('vowkey-name')), 'Fridge tag');
      await tester.tap(find.byKey(const Key('vowkey-scan')));
      await settle(tester);
      expect(find.text('Fridge tag'), findsOneWidget);

      await tester.tap(find.byKey(const Key('vowkey-remove-key-1')));
      await settle(tester);
      expect(find.byKey(const Key('vowkey-scan-nfc')), findsOneWidget);
      await tester.tap(find.byKey(const Key('vowkey-scan-nfc')));
      await settle(tester);
      expect(find.text('Fridge tag'), findsNothing);
      expect(find.byKey(const Key('vowkey-empty')), findsOneWidget);
    });

    testWidgets('"I lost my VowKeys" shows when they will be forgotten', (tester) async {
      final harness = TestHarness();
      addTearDown(harness.dispose);
      harness.gateway.nextScan = 'tag-on-the-fridge';
      await harness.gateway.registerVowKey(VowKeyKind.nfc, 'Fridge tag');
      await harness.pumpWidget(tester, const VowKeysScreen());

      await tester.tap(find.byKey(const Key('vowkey-reset')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('vowkey-reset-confirm')));
      await settle(tester);
      expect(find.byKey(const Key('vowkey-reset-notice')), findsOneWidget);

      await tester.tap(find.byKey(const Key('vowkey-reset-cancel')));
      await settle(tester);
      expect(find.byKey(const Key('vowkey-reset-notice')), findsNothing);
    });
  });

  group('the change flow', () {
    testWidgets('a weakening change asks for the VowKey, then waits as before', (tester) async {
      final harness = TestHarness();
      addTearDown(harness.dispose);
      harness.gateway.seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
      harness.gateway.nextScan = 'tag-on-the-fridge';
      await harness.gateway.registerVowKey(VowKeyKind.nfc, 'Fridge tag');
      PolicyChangeResult? result;
      await harness.pumpWidget(
        tester,
        Consumer(
          builder: (context, ref, _) => TextButton(
            onPressed: () async => result = await runPolicyChange(
              context,
              ref,
              const PolicyChangeRequest.deleteSchedule('office'),
              description: 'Delete office hours',
            ),
            child: const Text('Weaken'),
          ),
        ),
      );

      await tester.tap(find.text('Weaken'));
      await settle(tester);
      // The delay is explained first.
      await tester.tap(find.text('Schedule the change'));
      await settle(tester);
      expect(find.byKey(const Key('vowkey-scan-nfc')), findsOneWidget);
      await tester.tap(find.byKey(const Key('vowkey-scan-nfc')));
      await settle(tester);

      expect(result?.outcome, PolicyChangeOutcome.scheduled);
    });

    testWidgets('backing out of the scan changes nothing', (tester) async {
      final harness = TestHarness();
      addTearDown(harness.dispose);
      harness.gateway.seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
      harness.gateway.nextScan = 'tag-on-the-fridge';
      await harness.gateway.registerVowKey(VowKeyKind.nfc, 'Fridge tag');
      PolicyChangeResult? result;
      var finished = false;
      await harness.pumpWidget(
        tester,
        Consumer(
          builder: (context, ref, _) => TextButton(
            onPressed: () async {
              result = await runPolicyChange(
                context,
                ref,
                const PolicyChangeRequest.deleteSchedule('office'),
                description: 'Delete office hours',
              );
              finished = true;
            },
            child: const Text('Weaken'),
          ),
        ),
      );

      await tester.tap(find.text('Weaken'));
      await settle(tester);
      await tester.tap(find.text('Schedule the change'));
      await settle(tester);
      await tester.tap(find.text('Cancel'));
      await settle(tester);

      expect(finished, isTrue);
      expect(result, isNull);
      expect((await harness.gateway.getPolicy()).pendingChanges, isEmpty);
    });
  });
}
