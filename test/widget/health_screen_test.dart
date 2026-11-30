import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollvow/core/platform/fake_protection_gateway.dart';
import 'package:scrollvow/core/platform/protection_models.dart';

import '../support/fixtures.dart';
import '../support/test_app.dart';

// Protection health is where the app says what it knows about its own
// protection. These tests pin down the wording that keeps the plan, the
// app's own records and the evidence from iOS apart.

Future<void> _openHealth(WidgetTester tester, TestHarness harness) async {
  await harness.pumpApp(tester);
  await tester.tap(find.byKey(const Key('health-link')));
  await settle(tester);
}

void main() {
  late TestHarness harness;

  setUp(() {
    harness = TestHarness();
    harness.gateway.seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
  });
  tearDown(() => harness.dispose());

  testWidgets('the plan, the records and the evidence are stated separately', (tester) async {
    useTallSurface(tester);
    await _openHealth(tester, harness);

    expect(find.text('Protection health'), findsOneWidget);
    expect(find.text('Configured and active'), findsOneWidget);
    expect(find.text('The plan says something should be blocked right now.'), findsOneWidget);
    expect(find.textContaining('read back as planned'), findsOneWidget);
    expect(find.textContaining('has not been seen to draw a shield yet'), findsOneWidget);
    expect(find.textContaining('Only the last line is evidence'), findsOneWidget);
    expect(find.text('NOTHING NEEDS ATTENTION'), findsOneWidget);
    expect(find.text('None seen yet'), findsOneWidget);
    // With no shield seen, nothing on the screen says that anything is blocked.
    expect(find.textContaining('is blocked'), findsNothing);
    expect(find.textContaining('are blocked'), findsNothing);
  });

  testWidgets('a shield iOS drew during this stretch is reported as evidence', (tester) async {
    useTallSurface(tester);
    harness.gateway.recordShieldSeen();
    await _openHealth(tester, harness);

    expect(
      find.text('iOS drew a shield 10:00 AM, during this protected stretch.'),
      findsOneWidget,
    );
    expect(find.text('None seen yet'), findsNothing);
  });

  testWidgets('checking again picks up what has changed since', (tester) async {
    useTallSurface(tester);
    await _openHealth(tester, harness);
    expect(find.textContaining('has not been seen to draw a shield yet'), findsOneWidget);

    harness.clock.advance(const Duration(minutes: 5));
    harness.gateway.recordShieldSeen();
    await tester.tap(find.byKey(const Key('health-check-again')));
    await settle(tester);

    expect(
      find.text('iOS drew a shield 10:05 AM, during this protected stretch.'),
      findsOneWidget,
    );
  });

  testWidgets('outside protected hours nothing is expected of iOS', (tester) async {
    useTallSurface(tester);
    harness.clock.set(Fixtures.mondayEvening);
    await _openHealth(tester, harness);

    expect(find.text('Scheduled'), findsOneWidget);
    expect(
      find.text('The plan does not call for anything to be blocked right now.'),
      findsOneWidget,
    );
    expect(
      find.text('Nothing should be blocked right now, so there is nothing to see.'),
      findsOneWidget,
    );
  });

  testWidgets('revoked access is explained and can be put right from the screen', (tester) async {
    useTallSurface(tester);
    harness.gateway.authorization = const AuthorizationStatus(
      state: AuthorizationState.revoked,
      canRequest: true,
    );
    await _openHealth(tester, harness);

    expect(find.text('Awaiting authorization'), findsOneWidget);
    expect(find.textContaining('Not checked'), findsOneWidget);
    expect(find.text('NEEDS ATTENTION'), findsOneWidget);
    expect(find.text('Configured and active'), findsNothing);

    await tester.tap(find.text('Allow Screen Time access'));
    await settle(tester);

    expect(find.text('Configured and active'), findsOneWidget);
    expect(find.text('NOTHING NEEDS ATTENTION'), findsOneWidget);
  });

  testWidgets('an empty list is named, and can be filled from its finding', (tester) async {
    useTallSurface(tester);
    final gateway = FakeProtectionGateway(now: harness.clock.now)
      ..seedActivePolicy(
        schedules: const [Fixtures.office, Fixtures.evening],
        lists: const [SelectionList(slot: 1, name: 'Social')],
      );
    final degraded = TestHarness(gateway: gateway);
    addTearDown(degraded.dispose);
    await _openHealth(tester, degraded);

    expect(find.text('Degraded'), findsOneWidget);
    expect(
      find.text('“Social” is empty, so the schedules that use it block nothing.'),
      findsOneWidget,
    );

    await tester.tap(find.text('Choose what to block'));
    await settle(tester);
    await letSnackBarsExpire(tester);

    expect((await gateway.getSelectionSummary(slot: 1)).total, 4);
    expect(find.text('Configured and active'), findsOneWidget);
  });

  testWidgets('a background check that has not been running is reported with a remedy', (
    tester,
  ) async {
    useTallSurface(tester);
    harness.gateway.missedBoundaries = 3;
    await _openHealth(tester, harness);

    expect(find.text('Configured and active'), findsOneWidget);
    expect(find.textContaining('has not been seen to run'), findsOneWidget);
    expect(find.text('Register schedules again'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
  });

  testWidgets('an unreadable configuration offers recovery', (tester) async {
    useTallSurface(tester);
    harness.gateway.policyReadable = false;
    await _openHealth(tester, harness);

    expect(find.text('Recovery required'), findsOneWidget);
    expect(find.text('Restore configuration'), findsOneWidget);
    expect(find.text('Configured and active'), findsNothing);
  });

  testWidgets('diagnostics leave the app only when asked for', (tester) async {
    useTallSurface(tester);
    await _openHealth(tester, harness);
    expect(harness.gateway.exportCount, 0);

    await tester.tap(find.text('Export diagnostics'));
    await settle(tester);

    expect(harness.gateway.exportCount, 1);
  });

  testWidgets('back returns to Home', (tester) async {
    useTallSurface(tester);
    await _openHealth(tester, harness);

    await tester.tap(find.byTooltip('Back'));
    await settle(tester);

    expect(find.byKey(const Key('health-link')), findsOneWidget);
    expect(find.text('Active'), findsOneWidget);
  });
}
