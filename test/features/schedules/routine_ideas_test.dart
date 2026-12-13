import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollvow/features/schedules/domain/routine_ideas.dart';
import 'package:scrollvow/features/schedules/domain/schedule_models.dart';
import 'package:scrollvow/features/schedules/domain/schedule_validator.dart';

import '../../support/fixtures.dart';
import '../../support/test_app.dart';

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await settle(tester);
}

void main() {
  group('the ideas', () {
    test('are each a schedule the editor would accept, with distinct keys', () {
      for (final idea in RoutineIdeas.all) {
        expect(
          ScheduleValidator.problemWith(idea.schedule.copyWith(id: idea.key)),
          isNull,
          reason: idea.title,
        );
      }
      expect(RoutineIdeas.all.map((idea) => idea.key).toSet(), hasLength(RoutineIdeas.all.length));
    });

    test('know when the same hours are already protected, whatever the name', () {
      final dinner = RoutineIdeas.all.singleWhere((idea) => idea.key == 'dinner');
      const mine = FocusSchedule(
        id: 'mine',
        name: 'Family meal',
        kind: ScheduleKind.custom,
        isEnabled: true,
        windows: [ScheduleWindow(weekdayMask: Weekdays.all, startMinute: 1140, endMinute: 1200)],
      );
      expect(dinner.isCoveredBy(const [mine]), isTrue);
      expect(dinner.isCoveredBy(const [Fixtures.office]), isFalse);
    });
  });

  group('the screen', () {
    late TestHarness harness;

    setUp(() => harness = TestHarness());
    tearDown(() => harness.dispose());

    testWidgets('a routine opens in the editor and is saved as a new schedule', (tester) async {
      useTallSurface(tester);
      harness.gateway.seedActivePolicy(schedules: const [Fixtures.office]);
      await harness.pumpApp(tester);
      await tester.tap(find.widgetWithText(NavigationDestination, 'Schedule'));
      await settle(tester);
      await _tap(tester, find.byKey(const Key('ideas-link')));

      expect(find.text('Ready-made routines'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('idea-dinner')));

      expect(find.text('New schedule'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Screen-free dinner'), findsOneWidget);
      await _tap(tester, find.text('Save'));
      await letSnackBarsExpire(tester);

      final policy = await harness.gateway.getPolicy();
      final added = policy.schedules.singleWhere(
        (schedule) => schedule.name == 'Screen-free dinner',
      );
      expect(added.id, isNot(isEmpty));
      expect(added.windows.single.startMinute, 19 * 60);
      expect(policy.schedules, hasLength(2));

      // Back on the list of ideas, it is now marked as already protected.
      await tester.tap(find.widgetWithText(NavigationDestination, 'Schedule'));
      await settle(tester);
      await _tap(tester, find.byKey(const Key('ideas-link')));
      expect(find.byKey(const Key('idea-covered-dinner')), findsOneWidget);
    });
  });
}
