import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollvow/core/platform/fake_protection_gateway.dart';
import 'package:scrollvow/core/platform/protection_gateway.dart';
import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/features/schedules/domain/schedule_models.dart';
import 'package:scrollvow/features/schedules/domain/simulation_presentation.dart';

import '../support/fixtures.dart';
import '../support/test_app.dart';

// The seven-day preview. What matters most here is that it is presented as
// what the rules say will happen, never as what the iPhone is doing.

/// A gateway whose simulator always fails, as it would if the native side
/// were unreachable.
class _NoSimulationGateway extends FakeProtectionGateway {
  _NoSimulationGateway({super.now});

  @override
  Future<PolicySimulation> simulatePolicy({
    List<FocusSchedule>? draftSchedules,
    int dayCount = 7,
  }) async => throw const BridgeFailure('channel-error', 'The native engine is not available.');
}

Future<void> _openSchedule(WidgetTester tester, TestHarness harness) async {
  await harness.pumpApp(tester);
  await tester.tap(find.text('Schedule'));
  await settle(tester);
}

Future<void> _openPreview(WidgetTester tester, TestHarness harness) async {
  await _openSchedule(tester, harness);
  await tester.tap(find.byKey(const Key('preview-link')));
  await settle(tester);
}

void main() {
  late TestHarness harness;

  setUp(() {
    harness = TestHarness();
    harness.gateway.seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
  });
  tearDown(() => harness.dispose());

  testWidgets('the preview is labelled as expected behaviour, not as what the iPhone does', (
    tester,
  ) async {
    useTallSurface(tester);
    await _openPreview(tester, harness);

    expect(find.text('Next 7 days'), findsOneWidget);
    expect(find.text('Expected, not observed'), findsOneWidget);
    expect(find.text(SimulationPresentation.disclaimer), findsOneWidget);
    expect(find.byKey(const Key('simulation-draft-notice')), findsNothing);
  });

  testWidgets('it lays out the coming days as they will fall', (tester) async {
    useTallSurface(tester);
    await _openPreview(tester, harness);

    expect(find.text('96 hours scheduled'), findsOneWidget);
    expect(find.text('of 168 hours in these 7 days (57%).'), findsOneWidget);
    expect(find.textContaining('2 of the 20 time windows'), findsOneWidget);
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Tomorrow'), findsOneWidget);
    expect(find.text('Wednesday 4 Mar'), findsOneWidget);
    expect(find.text('Sunday 8 Mar'), findsOneWidget);
    // Office hours on the five working days, sleep on all seven.
    expect(find.text('9:00 AM – 5:00 PM  Office hours'), findsNWidgets(5));
    expect(find.text('12:00 AM – 7:00 AM  Sleep'), findsNWidgets(7));
    expect(find.text('16 h scheduled'), findsNWidgets(5));
    expect(find.text('8 h scheduled'), findsNWidgets(2));
    expect(find.text('WORTH KNOWING'), findsNothing);
  });

  testWidgets('a waiting change is shown from the moment it may take effect', (tester) async {
    useTallSurface(tester);
    await harness.gateway.requestPolicyChange(const PolicyChangeRequest.deleteSchedule('office'));
    await _openPreview(tester, harness);

    expect(find.text('CHANGES THAT ARE WAITING'), findsOneWidget);
    expect(find.text('Delete a schedule'), findsOneWidget);
    expect(
      find.textContaining('May take effect tomorrow at 10:00 AM at the earliest'),
      findsOneWidget,
    );
    // Today keeps its office hours, tomorrow keeps the first of them.
    expect(find.text('9:00 AM – 5:00 PM  Office hours'), findsOneWidget);
    expect(find.text('9:00 AM – 10:00 AM  Office hours'), findsOneWidget);
  });

  testWidgets('what is worth knowing about the plan is put into words', (tester) async {
    useTallSurface(tester);
    harness.gateway.seedActivePolicy(
      schedules: const [Fixtures.office, Fixtures.evening],
      lists: const [SelectionList(slot: 1, name: 'Social')],
    );
    await _openPreview(tester, harness);

    expect(find.text('WORTH KNOWING'), findsOneWidget);
    expect(find.text('Evening blocks nothing, because “Social” is empty.'), findsOneWidget);
    // A schedule on a list of its own says which.
    expect(find.text('6:00 PM – 9:00 PM  Evening (Social)'), findsNWidgets(5));
  });

  testWidgets('a draft can be previewed from the editor without saving it', (tester) async {
    useTallSurface(tester);
    await _openSchedule(tester, harness);
    await tester.tap(find.byTooltip('Add a schedule'));
    await settle(tester);

    await tester.tap(find.byKey(const Key('preview-draft')));
    await settle(tester);

    expect(find.text('Preview of this change'), findsOneWidget);
    expect(find.byKey(const Key('simulation-draft-notice')), findsOneWidget);
    expect(find.text('Expected, not observed'), findsOneWidget);
    expect(find.text('6:00 PM – 8:00 PM  Focus'), findsNWidgets(5));
    expect(
      (await harness.gateway.getPolicy()).schedules,
      hasLength(2),
      reason: 'previewing saves nothing',
    );

    // Back in the editor, with what was entered still there.
    await tester.tap(find.byTooltip('Back'));
    await settle(tester);
    expect(find.text('New schedule'), findsOneWidget);
    expect(find.byKey(const Key('preview-draft')), findsOneWidget);
  });

  testWidgets('a simulator that cannot be reached is reported, and nothing is drawn', (
    tester,
  ) async {
    useTallSurface(tester);
    final gateway = _NoSimulationGateway(now: harness.clock.now)
      ..seedActivePolicy(schedules: const [Fixtures.office]);
    final unreachable = TestHarness(gateway: gateway);
    addTearDown(unreachable.dispose);
    await _openPreview(tester, unreachable);

    expect(find.text('The native engine is not available.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(find.text('Today'), findsNothing);
  });

  testWidgets('back returns to the schedule', (tester) async {
    useTallSurface(tester);
    await _openPreview(tester, harness);

    await tester.tap(find.byTooltip('Back'));
    await settle(tester);

    expect(find.text('YOUR WEEK'), findsOneWidget);
  });
}
