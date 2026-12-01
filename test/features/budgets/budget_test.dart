import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollvow/core/database/app_database.dart';
import 'package:scrollvow/core/logging/app_logger.dart';
import 'package:scrollvow/core/platform/fake_protection_gateway.dart';
import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/core/utilities/clock.dart';
import 'package:scrollvow/features/protection/data/protection_repository.dart';

import '../../support/fixtures.dart';
import '../../support/test_app.dart';

// The rules for changing a budget are held to the native engine by the shared
// vectors. These tests cover what the simulated engine does with a budget iOS
// reports as reached, the screen, and restoring a configuration with budgets.

const _socialLimit = UsageBudget(slot: 1, minutesPerDay: 30);

void main() {
  group('the simulated engine', () {
    late ManualClock clock;
    late FakeProtectionGateway gateway;

    setUp(() {
      // Monday 20:00: outside office hours and before sleep.
      clock = ManualClock(Fixtures.mondayEvening);
      gateway = FakeProtectionGateway(now: clock.now)
        ..seedActivePolicy(
          schedules: const [Fixtures.office, Fixtures.sleep],
          lists: const [Fixtures.social],
        );
    });

    test('a new limit applies at once; raising or removing it waits', () async {
      final added = await gateway.requestPolicyChange(
        const PolicyChangeRequest.upsertBudget(_socialLimit),
      );
      expect(added.outcome, PolicyChangeOutcome.applied);
      expect(added.policy.budgets, const [_socialLimit]);

      final lower = await gateway.requestPolicyChange(
        const PolicyChangeRequest.upsertBudget(UsageBudget(slot: 1, minutesPerDay: 15)),
      );
      expect(lower.outcome, PolicyChangeOutcome.applied);

      final raise = await gateway.requestPolicyChange(
        const PolicyChangeRequest.upsertBudget(UsageBudget(slot: 1, minutesPerDay: 60)),
      );
      expect(raise.outcome, PolicyChangeOutcome.scheduled);
      expect(raise.reasons, [ReductionReason.budgetLoosened]);
      expect(raise.policy.budgets.single.minutesPerDay, 15, reason: 'nothing changes until then');

      final remove = await gateway.requestPolicyChange(const PolicyChangeRequest.deleteBudget(1));
      expect(remove.outcome, PolicyChangeOutcome.scheduled);
      expect(remove.policy.pendingChanges.single.targetKey, 'budget:1');
    });

    test('a list with a limit cannot be deleted', () async {
      await gateway.requestPolicyChange(const PolicyChangeRequest.upsertBudget(_socialLimit));
      final result = await gateway.requestPolicyChange(
        const PolicyChangeRequest.deleteSelectionList(1),
      );
      expect(result.errorCode, 'list_in_use');
    });

    test('once iOS reports the limit, the list is blocked for the rest of that day', () async {
      await gateway.requestPolicyChange(const PolicyChangeRequest.upsertBudget(_socialLimit));
      expect((await gateway.getProtectionStatus()).budgetSlots, isEmpty);

      gateway.reachBudget(1);
      final reached = await gateway.getProtectionStatus();
      expect(reached.state, ProtectionState.active);
      expect(reached.budgetSlots, [1]);
      expect(reached.integrity.intended, isTrue);

      clock.set(DateTime(2026, 3, 3, 9, 30));
      final nextDay = await gateway.getProtectionStatus();
      expect(nextDay.budgetSlots, isEmpty);
    });

    test('taking items off a list with a limit waits', () async {
      await gateway.requestPolicyChange(const PolicyChangeRequest.upsertBudget(_socialLimit));
      gateway.nextPickerSelection = const SelectionSummary(
        applicationCount: 1,
        categoryCount: 0,
        webDomainCount: 0,
      );
      final summary = await gateway.presentActivityPicker(slot: 1);
      expect(summary.outcome, SelectionOutcome.reductionScheduled);
    });

    test('the preview points a limit out, since it cannot know when it runs out', () async {
      await gateway.requestPolicyChange(const PolicyChangeRequest.upsertBudget(_socialLimit));
      final simulation = await gateway.simulatePolicy();
      final note = simulation.notes.singleWhere(
        (note) => note.code == SimulationNoteCode.budgetLimit,
      );
      expect((note.slot, note.minutes), (1, 30));
      expect(simulation.activitiesRequired, 3, reason: 'two windows and the budget activity');
    });
  });

  group('restore', () {
    test('budgets are mirrored and go back with a restored configuration', () async {
      final clock = ManualClock(Fixtures.mondayMorning);
      final gateway = FakeProtectionGateway(now: clock.now)
        ..seedActivePolicy(
          schedules: const [Fixtures.office, Fixtures.sleep],
          lists: const [Fixtures.social],
          budgets: const [_socialLimit],
        );
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = ProtectionRepository(
        gateway: gateway,
        database: database,
        clock: clock,
        logger: AppLogger(gateway),
      );

      await repository.syncPolicy();

      expect(await repository.mirroredBudgets(), const [_socialLimit]);
      final request = await repository.mirroredActivation();
      expect(request!.budgets, const [_socialLimit]);
    });
  });

  group('screens', () {
    late TestHarness harness;

    setUp(() => harness = TestHarness(now: Fixtures.mondayEvening));
    tearDown(() => harness.dispose());

    Future<void> openLimits(WidgetTester tester) async {
      await tester.tap(find.widgetWithText(NavigationDestination, 'Schedule'));
      await settle(tester);
      await tester.ensureVisible(find.byKey(const Key('limits-link')));
      await tester.tap(find.byKey(const Key('limits-link')));
      await settle(tester);
    }

    testWidgets('a limit is set at once and raising it says it will wait', (tester) async {
      useTallSurface(tester);
      harness.gateway.seedActivePolicy(
        schedules: const [Fixtures.office, Fixtures.sleep],
        lists: const [Fixtures.social],
      );
      await harness.pumpApp(tester);
      await openLimits(tester);

      expect(find.text('No daily limit'), findsNWidgets(2));
      await tester.tap(find.byKey(const Key('budget-1')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('budget-choice-30')));
      await settle(tester);
      expect(find.text('30 minutes a day'), findsOneWidget);
      expect((await harness.gateway.getPolicy()).budgets, const [_socialLimit]);

      await tester.tap(find.byKey(const Key('budget-1')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('budget-choice-60')));
      await settle(tester);
      expect(find.text('This change will wait'), findsOneWidget);
      expect(find.textContaining('raises or removes a daily limit'), findsOneWidget);
      await tester.tap(find.text('Schedule the change'));
      await settle(tester);

      expect(find.text('30 minutes a day'), findsOneWidget, reason: 'the limit holds until then');
      expect(find.text('Change waiting'), findsOneWidget);
      await letSnackBarsExpire(tester);
    });

    testWidgets('Home says which list reached its limit', (tester) async {
      useTallSurface(tester);
      harness.gateway
        ..seedActivePolicy(
          schedules: const [Fixtures.office, Fixtures.sleep],
          lists: const [Fixtures.social],
          budgets: const [_socialLimit],
        )
        ..reachBudget(1);
      await harness.pumpApp(tester);

      expect(find.textContaining('A daily limit is active.'), findsOneWidget);
      expect(find.byKey(const Key('budget-notice')), findsOneWidget);
      expect(
        find.text(
          'Daily limit reached: iOS reported that the time on “Social” was used, so ScrollVow '
          'is shielding it until midnight.',
        ),
        findsOneWidget,
      );
    });
  });
}
