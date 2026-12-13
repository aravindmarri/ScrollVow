import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/features/vows/domain/tomorrow_plan.dart';

import '../../support/fixtures.dart';
import '../../support/test_app.dart';

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await settle(tester);
}

void main() {
  group('the planner', () {
    test('accepts separate blocks within the day', () {
      expect(
        TomorrowPlanner.problem(const [PlannedBlock(540, 720), PlannedBlock(840, 1440)]),
        isNull,
      );
    });

    test('refuses what it cannot keep', () {
      expect(TomorrowPlanner.problem(const []), 'Add at least one block.');
      expect(
        TomorrowPlanner.problem(const [PlannedBlock(540, 550)]),
        'Make each block at least 15 minutes.',
      );
      expect(
        TomorrowPlanner.problem(const [PlannedBlock(540, 720), PlannedBlock(700, 800)]),
        'Two blocks overlap.',
      );
      expect(TomorrowPlanner.problem(const [PlannedBlock(720, 540)]), isNotNull);
      expect(
        TomorrowPlanner.problem(const [
          PlannedBlock(0, 60),
          PlannedBlock(120, 180),
          PlannedBlock(240, 300),
          PlannedBlock(360, 420),
          PlannedBlock(480, 540),
        ]),
        'Plan at most 4 blocks.',
      );
    });

    test('makes a one-day Focus vow and a schedule on that weekday only', () {
      const day = Fixtures.today + 1;
      final vow = TomorrowPlanner.vowFor(day, intention: ' Finish the draft ', locked: true);
      expect(vow.id, 'plan-$day');
      expect(vow.mode, VowMode.focus);
      expect((vow.startDay, vow.lastDay), (day, day));
      expect(vow.cooldownMinutes, 60);
      expect(vow.motivation, 'Finish the draft');

      final schedule = TomorrowPlanner.scheduleFor(day, const [
        PlannedBlock(840, 1440),
        PlannedBlock(540, 720),
      ]);
      expect(schedule.vowId, vow.id);
      expect(schedule.windows.map((window) => (window.startMinute, window.endMinute)), [
        (540, 720),
        (840, 0),
      ]);
      expect(
        schedule.windows.every((window) => window.weekdayMask == 1 << LocalDay.weekday(day)),
        isTrue,
      );
      expect(TomorrowPlanner.blocksOf(schedule), const [
        PlannedBlock(540, 720),
        PlannedBlock(840, 1440),
      ]);
    });
  });

  group('the screen', () {
    late TestHarness harness;

    setUp(() => harness = TestHarness());
    tearDown(() => harness.dispose());

    testWidgets('planning tomorrow makes a vow and puts the intention on its shield', (
      tester,
    ) async {
      useTallSurface(tester);
      harness.gateway.seedActivePolicy(schedules: const [Fixtures.office]);
      await harness.pumpApp(tester);
      await tester.tap(find.widgetWithText(NavigationDestination, 'Vows'));
      await settle(tester);
      await _tap(tester, 'plan-tomorrow');

      expect(find.text('Protect 3 h tomorrow'), findsOneWidget);
      await _tap(tester, 'plan-add');
      expect(find.text('Protect 4 h 30 min tomorrow'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('plan-intention')), 'Finish the chapter draft');
      await settle(tester);
      await _tap(tester, 'plan-save');

      final policy = await harness.gateway.getPolicy();
      final today = LocalDay.of(harness.clock.now());
      final vow = policy.vows.singleWhere((vow) => vow.id == TomorrowPlanner.vowId(today + 1));
      expect(vow.committedOn, isNotNull);
      expect(vow.motivation, 'Finish the chapter draft');
      final schedule = policy.schedules.singleWhere((s) => s.vowId == vow.id);
      expect(schedule.windows, hasLength(2));
      expect(
        harness.gateway.approvedShieldMessages,
        contains(ShieldMessage('Finish the chapter draft', vowId: vow.id)),
      );
      expect(find.byKey(const Key('plan-done')), findsOneWidget);
    });
  });
}
