import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/features/schedules/data/step_up_store.dart';
import 'package:scrollvow/features/schedules/domain/schedule_models.dart';
import 'package:scrollvow/features/schedules/domain/step_up.dart';

import '../../support/test_app.dart';

const _evening = FocusSchedule(
  id: 'evening',
  name: 'Evening',
  kind: ScheduleKind.custom,
  isEnabled: true,
  windows: [ScheduleWindow(weekdayMask: Weekdays.all, startMinute: 20 * 60, endMinute: 21 * 60)],
);

StepUpPlan _plan({
  int step = 15,
  StepUpEdge edge = StepUpEdge.earlier,
  int target = 120,
  int lastStepOn = 100,
}) => StepUpPlan(
  scheduleId: 'evening',
  stepMinutes: step,
  edge: edge,
  targetMinutes: target,
  lastStepOn: lastStepOn,
);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await settle(tester);
}

void main() {
  group('a step', () {
    test('starts a window earlier or ends it later, and stops at the target', () {
      final window = _evening.windows.single;
      expect(StepUp.stepWindow(window, _plan())!.startMinute, 19 * 60 + 45);
      expect(StepUp.stepWindow(window, _plan(edge: StepUpEdge.later))!.endMinute, 21 * 60 + 15);
      // The last step is only what is left.
      const almost = ScheduleWindow(weekdayMask: Weekdays.all, startMinute: 1150, endMinute: 1260);
      expect(StepUp.lengthOf(StepUp.stepWindow(almost, _plan())!), 120);
      const full = ScheduleWindow(weekdayMask: Weekdays.all, startMinute: 1140, endMinute: 1260);
      expect(StepUp.stepWindow(full, _plan()), isNull);
    });

    test('never moves a start past midnight, and may carry an end past it', () {
      const early = ScheduleWindow(weekdayMask: Weekdays.all, startMinute: 10, endMinute: 60);
      expect(StepUp.stepWindow(early, _plan()), isNull);
      const late = ScheduleWindow(weekdayMask: Weekdays.all, startMinute: 23 * 60, endMinute: 0);
      final grown = StepUp.stepWindow(late, _plan(edge: StepUpEdge.later))!;
      expect((grown.startMinute, grown.endMinute), (23 * 60, 15));
      expect(StepUp.lengthOf(grown), 75);
    });

    test('is due once a week and catches up on missed weeks', () {
      expect(StepUp.stepsDue(_plan(), 106), 0);
      expect(StepUp.stepsDue(_plan(), 107), 1);
      expect(StepUp.stepsDue(_plan(), 122), 3);
      final outcome = StepUp.catchUp(_evening, _plan(), 122);
      expect(outcome.steps, 3);
      expect(outcome.schedule!.windows.single.startMinute, 20 * 60 - 45);
      expect(StepUp.weeksLeft(_evening, _plan()), 4);
      expect(StepUp.isFinished(outcome.schedule!, _plan(target: 105)), isTrue);
    });

    test('plans survive being stored and a damaged record is dropped', () {
      final plans = [_plan(), _plan(edge: StepUpEdge.later, step: 30)];
      expect(StepUp.decode(StepUp.encode(plans)), plans);
      expect(StepUp.decode('not json'), isEmpty);
    });
  });

  group('the screen', () {
    late TestHarness harness;

    setUp(() => harness = TestHarness());
    tearDown(() => harness.dispose());

    testWidgets('a schedule grows by its step each week the app is opened', (tester) async {
      useTallSurface(tester);
      harness.gateway.seedActivePolicy(schedules: const [_evening]);
      await harness.pumpApp(tester);
      await tester.tap(find.widgetWithText(NavigationDestination, 'Schedule'));
      await settle(tester);
      await _tap(tester, find.text('Evening'));
      await _tap(tester, find.byKey(const Key('step-up-link')));

      await _tap(tester, find.byKey(const Key('step-up-step-30')));
      await _tap(tester, find.byKey(const Key('step-up-target-180')));
      expect(find.textContaining('4 weeks to reach 3 h'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('step-up-start')));
      expect(find.byKey(const Key('step-up-running')), findsOneWidget);

      // Two weeks later the app comes back to the foreground.
      harness.clock.advance(const Duration(days: 14));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);

      final policy = await harness.gateway.getPolicy();
      final window = policy.schedules.singleWhere((s) => s.id == 'evening').windows.single;
      expect((window.startMinute, window.endMinute), (19 * 60, 21 * 60));
      final plan = (await StepUpStore(harness.database).plans()).single;
      expect(plan.lastStepOn, LocalDay.of(harness.clock.now()));

      await _tap(tester, find.byKey(const Key('step-up-stop')));
      expect(await StepUpStore(harness.database).plans(), isEmpty);
    });
  });
}
