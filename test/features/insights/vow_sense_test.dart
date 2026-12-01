import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/features/insights/domain/statistics.dart';
import 'package:scrollvow/features/insights/domain/vow_sense.dart';
import 'package:scrollvow/features/schedules/domain/schedule_models.dart';

import '../../support/fixtures.dart';
import '../../support/test_app.dart';

/// Monday 30 March 2026, noon. The four weeks run from Tuesday 3 March.
final _now = DateTime(2026, 3, 30, 12);

DateTime _at(int day, int hour, [int minute = 0]) => DateTime(2026, 3, day, hour, minute);

ChangeRecord _change(ChangeEvent event, DateTime at) => ChangeRecord(
  id: '${event.name}-${at.toIso8601String()}',
  at: at,
  event: event,
  summary: 'Delete “Sleep”',
  reasons: const [ReductionReason.coverageReduced],
);

/// [count] intact days in a row, ending today, newest first.
List<DaySummary> _intactDays(int count) => [
  for (var back = 0; back < count; back++)
    DaySummary(
      day: DateTime(2026, 3, 30 - back),
      scheduledMinutes: 480,
      observedMinutes: 0,
      sessionCount: 0,
      shieldDismissals: 0,
      intact: true,
    ),
];

VowSenseReport _analyse({
  List<DateTime> taps = const [],
  List<ChangeRecord> changes = const [],
  List<DaySummary> days = const [],
  List<FocusSchedule> schedules = const [Fixtures.office],
  bool strictMode = true,
  int cooldownMinutes = 60,
}) => VowSense.analyse(
  VowSenseInput(
    now: _now,
    shieldDismissals: taps,
    changes: changes,
    recentDays: days,
    liveSchedules: schedules,
    strictMode: strictMode,
    cooldownMinutes: cooldownMinutes,
  ),
);

VowSensePattern? _pattern(VowSenseReport report, PatternKind kind) {
  for (final pattern in report.patterns) {
    if (pattern.kind == kind) return pattern;
  }
  return null;
}

void main() {
  group('Go Back taps', () {
    test('a handful of taps is not a pattern', () {
      final report = _analyse(taps: [for (var day = 23; day < 28; day++) _at(day, 21, 30)]);
      expect(report.isEmpty, isTrue);
    });

    test('the three hours holding most of the taps are named', () {
      final report = _analyse(
        taps: [
          _at(10, 21, 10),
          _at(12, 22, 40),
          _at(17, 23, 5),
          _at(20, 21, 55),
          _at(24, 22, 15),
          _at(25, 9),
          _at(26, 14),
        ],
      );
      final pattern = _pattern(report, PatternKind.tapsByTime)!;
      expect((pattern.count, pattern.total, pattern.startHour), (5, 7, 21));
      expect(
        VowSenseWording.pattern(pattern, use24Hour: true),
        startsWith(
          '5 of your 7 Go Back taps on a shield in the last four weeks were between 21:00 and '
          '00:00.',
        ),
      );
    });

    test('a span may run past midnight', () {
      final report = _analyse(
        taps: [
          _at(10, 23, 30),
          _at(11, 0, 20),
          _at(12, 1, 10),
          _at(13, 0, 45),
          _at(14, 23, 5),
          _at(15, 12),
        ],
      );
      final pattern = _pattern(report, PatternKind.tapsByTime)!;
      expect((pattern.count, pattern.startHour), (5, 23));
      expect(
        VowSenseWording.pattern(pattern, use24Hour: false),
        contains('between 11:00 PM and 2:00 AM.'),
      );
    });

    test('taps spread over the day make no pattern', () {
      final report = _analyse(taps: [for (var hour = 0; hour < 24; hour += 3) _at(20, hour)]);
      expect(_pattern(report, PatternKind.tapsByTime), isNull);
    });

    test('a weekday with twice its share, and more than any other, is named', () {
      final report = _analyse(
        taps: [
          // Saturdays.
          _at(7, 10), _at(14, 15), _at(21, 19), _at(28, 9),
          // Monday, Tuesday, Wednesday.
          _at(9, 13), _at(10, 17), _at(11, 8),
        ],
      );
      final pattern = _pattern(report, PatternKind.tapsByWeekday)!;
      expect((pattern.count, pattern.total, pattern.weekday), (4, 7, DateTime.saturday));
      expect(
        VowSenseWording.pattern(pattern, use24Hour: true),
        '4 of your 7 Go Back taps on a shield in the last four weeks were on a Saturday.',
      );
    });

    test('two weekdays level at the top make no pattern', () {
      final report = _analyse(
        taps: [_at(7, 10), _at(14, 15), _at(21, 19), _at(9, 13), _at(16, 17), _at(23, 8)],
      );
      expect(_pattern(report, PatternKind.tapsByWeekday), isNull);
    });

    test('taps older than four weeks, or after now, are left out', () {
      final report = _analyse(
        taps: [
          for (var minute = 0; minute < 5; minute++) DateTime(2026, 3, 2, 21, minute),
          DateTime(2026, 3, 30, 21),
          _at(20, 21),
        ],
      );
      expect(report.isEmpty, isTrue, reason: 'only one tap is inside the four weeks');
    });
  });

  group('requests to weaken protection', () {
    test('mostly late at night: said, with a longer wait suggested', () {
      final report = _analyse(
        changes: [
          _change(ChangeEvent.scheduled, _at(12, 23, 30)),
          _change(ChangeEvent.scheduled, _at(19, 0, 45)),
          _change(ChangeEvent.scheduled, _at(26, 14)),
          _change(ChangeEvent.applied, _at(26, 23)),
        ],
      );
      final pattern = _pattern(report, PatternKind.lateRequests)!;
      expect((pattern.count, pattern.total), (2, 3));
      expect(
        VowSenseWording.pattern(pattern, use24Hour: true),
        '2 of your 3 requests to weaken protection in the last four weeks were made late at '
        'night, between 22:00 and 05:00.',
      );
      final suggestion = report.suggestions.single;
      expect(suggestion.kind, SuggestionKind.longerWait);
      expect(suggestion.cooldownMinutes, VowSense.suggestedCooldownMinutes);
      expect(VowSenseWording.suggestionTitle(suggestion), 'Make weakening changes wait 1 day');
    });

    test('a wait is only ever suggested longer, and only when changes wait at all', () {
      final late = [
        _change(ChangeEvent.scheduled, _at(12, 23, 30)),
        _change(ChangeEvent.scheduled, _at(19, 0, 45)),
      ];
      expect(_analyse(changes: late, cooldownMinutes: 1440).suggestions, isEmpty);
      expect(_analyse(changes: late, cooldownMinutes: 4320).suggestions, isEmpty);
      expect(_analyse(changes: late, strictMode: false).suggestions, isEmpty);
    });

    test('one late request is not a pattern', () {
      final report = _analyse(changes: [_change(ChangeEvent.scheduled, _at(12, 23, 30))]);
      expect(report.isEmpty, isTrue);
    });

    test('requests cancelled while they waited are counted', () {
      final report = _analyse(
        changes: [
          _change(ChangeEvent.scheduled, _at(12, 10)),
          _change(ChangeEvent.scheduled, _at(19, 11)),
          _change(ChangeEvent.cancelled, _at(19, 20)),
        ],
      );
      final pattern = _pattern(report, PatternKind.withdrawnRequests)!;
      expect((pattern.count, pattern.total), (1, 2));
      expect(
        VowSenseWording.pattern(pattern, use24Hour: true),
        'In the last four weeks you asked 2 times to weaken protection and cancelled 1 request '
        'while it waited.',
      );
      expect(_pattern(report, PatternKind.lateRequests), isNull);
    });
  });

  group('steady protection', () {
    test('two weeks intact is pointed out, with a vow suggested', () {
      final report = _analyse(days: _intactDays(14));
      final pattern = _pattern(report, PatternKind.steadyDays)!;
      expect(pattern.count, 14);
      expect(
        VowSenseWording.pattern(pattern, use24Hour: true),
        'Your protection has stayed intact for 14 days in a row.',
      );
      expect(report.suggestions.single.kind, SuggestionKind.makeVow);
    });

    test('no vow is suggested when every schedule already belongs to one', () {
      final report = _analyse(days: _intactDays(20), schedules: const [Fixtures.vowEvening]);
      expect(_pattern(report, PatternKind.steadyDays), isNotNull);
      expect(report.suggestions, isEmpty);
    });

    test('thirteen days is not yet worth saying', () {
      expect(_analyse(days: _intactDays(13)).isEmpty, isTrue);
    });
  });

  group('on the Insights tab', () {
    late TestHarness harness;

    setUp(() => harness = TestHarness(now: DateTime(2026, 3, 2, 23, 30)));
    tearDown(() => harness.dispose());

    Future<void> openInsights(WidgetTester tester) async {
      await tester.tap(find.widgetWithText(NavigationDestination, 'Insights'));
      await settle(tester);
      // Section headers are drawn in capitals.
      await tester.ensureVisible(find.text('PATTERNS'));
      await settle(tester);
    }

    testWidgets('with nothing recorded, it says nothing stands out', (tester) async {
      useTallSurface(tester);
      harness.gateway.seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
      await harness.pumpApp(tester);
      await openInsights(tester);

      expect(find.byKey(const Key('patterns-none')), findsOneWidget);
    });

    testWidgets('late requests lead to a longer wait, once the user agrees', (tester) async {
      useTallSurface(tester);
      harness.gateway.seedActivePolicy(
        schedules: const [Fixtures.office, Fixtures.sleep],
        cooldownMinutes: 60,
      );
      // Two requests that wait, made at 23:30 on two nights.
      await harness.gateway.requestPolicyChange(const PolicyChangeRequest.deleteSchedule('sleep'));
      harness.clock.set(DateTime(2026, 3, 3, 23, 30));
      await harness.gateway.requestPolicyChange(const PolicyChangeRequest.deleteSchedule('office'));
      await harness.pumpApp(tester);
      await openInsights(tester);

      expect(find.byKey(const Key('pattern-lateRequests')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('suggestion-longerWait')));
      await tester.tap(find.byKey(const Key('suggestion-longerWait')));
      await settle(tester);
      expect(find.text('Make weakening changes wait 1 day?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('suggestion-confirm')));
      await settle(tester);

      expect((await harness.gateway.getPolicy()).cooldownMinutes, 1440);
      expect(find.byKey(const Key('suggestion-longerWait')), findsNothing);
      await letSnackBarsExpire(tester);
    });
  });
}
