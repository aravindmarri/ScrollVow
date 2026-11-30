import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollvow/core/platform/fake_protection_gateway.dart';
import 'package:scrollvow/core/platform/protection_gateway.dart';
import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/core/utilities/clock.dart';

import '../support/fixtures.dart';
import '../support/test_app.dart';

/// A gateway whose status check always fails, as it would if the native side
/// were unreachable.
class _UnreachableStatusGateway extends FakeProtectionGateway {
  _UnreachableStatusGateway({super.now});

  @override
  Future<ProtectionStatus> getProtectionStatus() async =>
      throw const BridgeFailure('channel-error', 'The native engine is not available.');
}

/// Brings a row of the Home list on screen. Rows just below the fold are built
/// but not "on stage", and finders skip those.
Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  final list = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable));
  await tester.scrollUntilVisible(finder, 200, scrollable: list.first);
  await settle(tester);
}

void main() {
  late TestHarness harness;

  setUp(() {
    harness = TestHarness();
    harness.gateway.seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
  });
  tearDown(() => harness.dispose());

  testWidgets('active protection shows what is protected and until when', (tester) async {
    usePhoneSurface(tester);
    await harness.pumpApp(tester);

    expect(find.text('Active'), findsOneWidget);
    expect(find.text('Office hours until 5:00 PM.'), findsOneWidget);
    expect(find.textContaining('There is no override'), findsOneWidget);
    // No shield has been seen, so Home does not say that one is up.
    expect(find.textContaining('cannot see whether iOS is showing a shield'), findsOneWidget);

    await _scrollTo(tester, find.text('Screen Time access'));
    expect(find.text('Granted'), findsOneWidget);
  });

  testWidgets('a shield that iOS drew is reported, with the time it was seen', (tester) async {
    usePhoneSurface(tester);
    harness.gateway.recordShieldSeen();
    await harness.pumpApp(tester);

    expect(find.text('Active'), findsOneWidget);
    expect(find.textContaining('iOS last drew a shield 10:00 AM.'), findsOneWidget);
  });

  testWidgets('Home links to protection health and says what state it is in', (tester) async {
    usePhoneSurface(tester);
    await harness.pumpApp(tester);

    expect(find.byKey(const Key('health-link')), findsOneWidget);
    expect(find.text('Protection health'), findsOneWidget);
    expect(find.text('Nothing needs attention'), findsOneWidget);
  });

  testWidgets('Home says how many things protection health has to show', (tester) async {
    usePhoneSurface(tester);
    harness.gateway.missedBoundaries = 3;
    await harness.pumpApp(tester);

    expect(find.text('1 thing to look at'), findsOneWidget);
    // It does not stop protection, so the status itself is unchanged.
    expect(find.text('Active'), findsOneWidget);
  });

  testWidgets('between windows it shows what comes next', (tester) async {
    usePhoneSurface(tester);
    harness.clock.set(Fixtures.mondayEvening);
    await harness.pumpApp(tester);

    expect(find.text('Scheduled'), findsOneWidget);
    expect(find.textContaining('Sleep starts 11:00 PM'), findsOneWidget);
    expect(find.text('Active'), findsNothing);
  });

  testWidgets('revoked access is never shown as protected', (tester) async {
    usePhoneSurface(tester);
    harness.gateway.authorization = const AuthorizationStatus(
      state: AuthorizationState.revoked,
      canRequest: true,
      detail: 'Screen Time access was turned off for ScrollVow.',
    );
    await harness.pumpApp(tester);

    expect(find.text('Access needed'), findsOneWidget);
    expect(find.text('Active'), findsNothing);
    expect(find.text('Allow Screen Time access'), findsOneWidget);

    await _scrollTo(tester, find.text('Screen Time access'));
    expect(find.text('Not granted'), findsOneWidget);
  });

  testWidgets('re-authorizing from the dashboard restores protection', (tester) async {
    usePhoneSurface(tester);
    harness.gateway.authorization = const AuthorizationStatus(
      state: AuthorizationState.revoked,
      canRequest: true,
    );
    await harness.pumpApp(tester);

    await tester.tap(find.text('Allow Screen Time access'));
    await settle(tester);

    expect(find.text('Active'), findsOneWidget);
    expect(find.text('Access needed'), findsNothing);
  });

  testWidgets('an empty selection is shown as needing attention', (tester) async {
    usePhoneSurface(tester);
    final gateway = FakeProtectionGateway(now: harness.clock.now)
      ..seedActivePolicy(schedules: const [Fixtures.office], selection: SelectionSummary.empty);
    final degraded = TestHarness(gateway: gateway);
    addTearDown(degraded.dispose);
    await degraded.pumpApp(tester);

    expect(find.text('Needs attention'), findsOneWidget);
    expect(find.text('Nothing is selected to block.'), findsOneWidget);
    expect(find.text('Choose what to block'), findsOneWidget);
    expect(find.text('Active'), findsNothing);
  });

  testWidgets('an empty list is named, and choosing fills that list', (tester) async {
    usePhoneSurface(tester);
    final gateway = FakeProtectionGateway(now: harness.clock.now)
      ..seedActivePolicy(
        schedules: const [Fixtures.office, Fixtures.evening],
        lists: const [SelectionList(slot: 1, name: 'Social')],
      );
    final degraded = TestHarness(gateway: gateway);
    addTearDown(degraded.dispose);
    await degraded.pumpApp(tester);

    expect(find.text('Needs attention'), findsOneWidget);
    expect(
      find.text('“Social” is empty, so the schedules that use it block nothing.'),
      findsOneWidget,
    );

    await tester.tap(find.text('Choose what to block'));
    await settle(tester);
    await letSnackBarsExpire(tester);

    expect((await gateway.getSelectionSummary(slot: 1)).total, 4);
    expect((await gateway.getSelectionSummary()).total, 4, reason: 'the main list is untouched');
    expect(find.text('Active'), findsOneWidget);
    expect(find.text('Needs attention'), findsNothing);
  });

  testWidgets('an unreadable configuration offers recovery, not reassurance', (tester) async {
    usePhoneSurface(tester);
    harness.gateway.policyReadable = false;
    await harness.pumpApp(tester);

    expect(find.text('Configuration problem'), findsOneWidget);
    expect(find.text('Restore configuration'), findsOneWidget);
    expect(find.text('Active'), findsNothing);
  });

  testWidgets('a failed status check claims nothing', (tester) async {
    usePhoneSurface(tester);
    final clock = ManualClock(Fixtures.mondayMorning);
    final gateway = _UnreachableStatusGateway(now: clock.now)
      ..seedActivePolicy(schedules: const [Fixtures.office]);
    final unreachable = TestHarness(gateway: gateway);
    addTearDown(unreachable.dispose);
    await unreachable.pumpApp(tester);

    expect(find.text('Status unknown'), findsOneWidget);
    expect(find.text('Active'), findsNothing);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('a simulated engine is labelled as blocking nothing', (tester) async {
    usePhoneSurface(tester);
    await harness.pumpApp(tester);

    expect(find.textContaining('Nothing is being blocked'), findsOneWidget);
  });

  testWidgets('pending changes are surfaced on Home', (tester) async {
    usePhoneSurface(tester);
    await harness.gateway.requestPolicyChange(
      const PolicyChangeRequest.setStrictMode(enabled: false),
    );
    await harness.pumpApp(tester);

    expect(find.text('1 change is waiting to take effect'), findsOneWidget);
  });

  testWidgets('the five tabs are present and navigable', (tester) async {
    usePhoneSurface(tester);
    await harness.pumpApp(tester);

    expect(find.byType(NavigationDestination), findsNWidgets(5));

    await tester.tap(find.text('Schedule'));
    await settle(tester);
    // Section headers are rendered in capitals.
    expect(find.text('YOUR WEEK'), findsOneWidget);
    expect(find.text('Office hours'), findsWidgets);

    await tester.tap(find.widgetWithText(NavigationDestination, 'Vows'));
    await settle(tester);
    expect(find.text('Commit to a stretch of days'), findsOneWidget);

    await tester.tap(find.text('Insights'));
    await settle(tester);
    expect(find.textContaining('hours per week'), findsWidgets);

    await tester.tap(find.text('Settings'));
    await settle(tester);
    expect(find.text('Strict mode'), findsOneWidget);
  });
}
