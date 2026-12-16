import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/features/insights/domain/statistics.dart';
import 'package:scrollvow/features/insights/domain/week_review.dart';
import 'package:scrollvow/features/reset/data/reset_store.dart';
import 'package:scrollvow/features/reset/domain/vow_reset.dart';
import 'package:scrollvow/features/vows/domain/tomorrow_plan.dart';

import '../../support/fixtures.dart';
import '../../support/test_app.dart';

final _now = DateTime(2026, 3, 15, 20);

DaySummary _day(int day, {int observed = 120, int taps = 0, bool intact = true}) => DaySummary(
  day: DateTime(2026, 3, day),
  scheduledMinutes: 480,
  observedMinutes: observed,
  sessionCount: 1,
  shieldDismissals: taps,
  intact: intact,
);

ChangeRecord _change(int day, ChangeEvent event) => ChangeRecord(
  id: '$day-${event.name}',
  at: DateTime(2026, 3, day, 21),
  event: event,
  summary: 'Turn off Evenings',
);

ResetEntry _reset(int id, int day) =>
    ResetEntry(id: id, label: 'Walk', doneAt: DateTime(2026, 3, day, 18));

Future<void> _open(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await settle(tester);
}

void main() {
  group('the review', () {
    test('counts the last seven days and the seven before apart', () {
      final review = WeekReview.build(
        now: _now,
        days: [
          // The week before: 1 to 8 March.
          _day(2, taps: 3),
          _day(8, taps: 2, observed: 60),
          // This week: 9 to 15 March.
          _day(9, taps: 1),
          _day(12, taps: 2, intact: false),
          _day(15, observed: 180),
        ],
        changes: [
          _change(10, ChangeEvent.scheduled),
          _change(10, ChangeEvent.cancelled),
          _change(13, ChangeEvent.scheduled),
          _change(4, ChangeEvent.scheduled),
        ],
        resets: [_reset(1, 3), _reset(2, 9), _reset(3, 14)],
        vows: [
          TomorrowPlanner.vowFor(
            LocalDay.of(DateTime(2026, 3, 11)),
            intention: '',
            locked: true,
          ).copyWith(committedOn: LocalDay.of(DateTime(2026, 3, 10))),
          TomorrowPlanner.vowFor(
            LocalDay.of(DateTime(2026, 3, 13)),
            intention: '',
            locked: true,
          ).copyWith(
            committedOn: LocalDay.of(DateTime(2026, 3, 12)),
            endedEarlyOn: LocalDay.of(DateTime(2026, 3, 13)),
          ),
          // Planned but never committed: not a plan made.
          TomorrowPlanner.vowFor(LocalDay.of(DateTime(2026, 3, 14)), intention: '', locked: true),
        ],
      );

      expect(review.from, DateTime(2026, 3, 9));
      expect((review.protectedMinutes.thisWeek, review.protectedMinutes.lastWeek), (420, 180));
      expect((review.intactDays, review.recordedDays), (2, 3));
      expect((review.goBackTaps.thisWeek, review.goBackTaps.lastWeek), (3, 5));
      expect((review.resets.thisWeek, review.resets.lastWeek), (2, 1));
      expect((review.weakeningRequested, review.weakeningCancelled), (2, 1));
      expect((review.plansMade, review.plansKept), (2, 1));

      expect(review.sentences(), [
        'Protection held on 2 of 3 protected days, for 7 h in all, 4 h more than the week before.',
        'You turned back from a blocked app 3 times, 2 fewer than the week before. '
            'Each one is a moment you chose your plan.',
        'You did something else instead of scrolling twice, 1 more than the week before.',
        'You asked to weaken protection twice and cancelled 1 during the wait: '
            'the delay did its job.',
        'You planned 2 days the evening before and kept 1.',
      ]);
    });

    test('copies as plain text with no names in it', () {
      final review = WeekReview.build(
        now: _now,
        days: [_day(10, taps: 2)],
        changes: const [],
        resets: const [],
        vows: const [],
      );
      expect(
        review.shareText(period: '9 Mar to 15 Mar'),
        'My week with ScrollVow (9 Mar to 15 Mar)\n'
        '- Protection held on 1 of 1 protected day, for 2 h in all.\n'
        '- You turned back from a blocked app twice. Each one is a moment you chose your plan.',
      );
    });

    test('says so plainly when nothing was recorded', () {
      final review = WeekReview.build(
        now: _now,
        days: const [],
        changes: const [],
        resets: const [],
        vows: const [],
      );
      expect(review.isEmpty, isTrue);
      expect(review.sentences().single, startsWith('Nothing was recorded'));
    });
  });

  group('the screen', () {
    late TestHarness harness;

    setUp(() => harness = TestHarness());
    tearDown(() => harness.dispose());

    testWidgets('is offered on Home on Monday and not midweek', (tester) async {
      useTallSurface(tester);
      harness.gateway.seedActivePolicy(schedules: const [Fixtures.office]);
      // The harness starts on a Monday morning.
      await harness.pumpApp(tester);
      expect(find.byKey(const Key('week-review-home')), findsOneWidget);
      await _open(tester, find.byKey(const Key('week-review-home')));
      expect(find.text('Your week'), findsOneWidget);
    });

    testWidgets('shows the week from Insights and carries a line onto the shield', (tester) async {
      useTallSurface(tester);
      harness.gateway.seedActivePolicy(schedules: const [Fixtures.office]);
      final now = harness.clock.now();
      await ResetStore(harness.database).record('Walk', at: now.subtract(const Duration(days: 1)));
      await harness.pumpApp(tester);
      await tester.tap(find.widgetWithText(NavigationDestination, 'Insights'));
      await settle(tester);
      final link = find.byKey(const Key('week-review-link'));
      await tester.ensureVisible(link);
      await tester.pump();
      await tester.tap(link);
      await settle(tester);

      expect(find.text('Your week'), findsOneWidget);
      expect(find.text('You did something else instead of scrolling once.'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('week-intention')), 'Read before bed');
      await settle(tester);
      final carry = find.byKey(const Key('week-carry'));
      await tester.ensureVisible(carry);
      await tester.pump();
      await tester.tap(carry);
      await settle(tester);

      expect(
        harness.gateway.approvedShieldMessages,
        contains(const ShieldMessage('Read before bed')),
      );
      expect(find.text('It will be shown on the blocked-app screen.'), findsOneWidget);
    });
  });
}
