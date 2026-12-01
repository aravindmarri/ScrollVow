import 'package:flutter_test/flutter_test.dart';
import 'package:scrollvow/features/insights/domain/deterministic_insights.dart';
import 'package:scrollvow/features/insights/domain/insights_data.dart';
import 'package:scrollvow/features/insights/domain/statistics.dart';
import 'package:scrollvow/features/schedules/domain/schedule_models.dart';
import 'package:scrollvow/features/vows/domain/vow_models.dart';

import '../../support/fixtures.dart';

DaySummary _day(
  int day, {
  int scheduled = 960,
  int observed = 300,
  int sessions = 2,
  int dismissals = 1,
  bool intact = true,
}) => DaySummary(
  day: DateTime(2026, 3, day),
  scheduledMinutes: scheduled,
  observedMinutes: observed,
  sessionCount: sessions,
  shieldDismissals: dismissals,
  intact: intact,
);

InsightsData _data({
  List<FocusSchedule> schedules = const [Fixtures.office, Fixtures.sleep],
  List<DaySummary> days = const [],
  bool activated = true,
  bool strict = true,
  DateTime? now,
}) => InsightsData(
  now: now ?? DateTime(2026, 3, 5, 12),
  schedules: schedules,
  isActivated: activated,
  strictMode: strict,
  cooldownMinutes: 1440,
  blockedItems: Fixtures.selection,
  configuredMinutesPerWeekday: Statistics.configuredMinutesPerWeekday(schedules),
  recentDays: days,
);

void main() {
  group('configured protection', () {
    test('per weekday, overlapping schedules counted once', () {
      final perDay = Statistics.configuredMinutesPerWeekday(const [
        Fixtures.office,
        Fixtures.sleep,
      ]);
      expect(perDay, [960, 960, 960, 960, 960, 480, 480]);
      expect(Statistics.configuredMinutesPerWeek(const [Fixtures.office, Fixtures.sleep]), 5760);
    });

    test('for a particular date', () {
      expect(Statistics.configuredMinutesOn(DateTime(2026, 3, 2), const [Fixtures.office]), 480);
      expect(Statistics.configuredMinutesOn(DateTime(2026, 3, 7), const [Fixtures.office]), 0);
      // Sleep starts the evening before, so Monday has its early hours too.
      expect(Statistics.configuredMinutesOn(DateTime(2026, 3, 2), const [Fixtures.sleep]), 480);
    });

    test("a vow's schedules count only on the vow's days", () {
      int on(DateTime day, {List<Vow> vows = const [Fixtures.evenings]}) =>
          Statistics.configuredMinutesOn(day, const [Fixtures.vowEvening], vows: vows);

      expect(on(DateTime(2026, 3, 1)), 0, reason: 'the day before it starts');
      expect(on(DateTime(2026, 3, 2)), 180, reason: 'its first day');
      expect(on(DateTime(2026, 3, 31)), 180, reason: 'its last day');
      expect(on(DateTime(2026, 4, 1)), 0, reason: 'the day after it ends');
      expect(
        on(DateTime(2026, 3, 2), vows: [Fixtures.evenings.copyWith(committedOn: null)]),
        0,
        reason: 'a draft',
      );
    });

    test('the lightest weekday', () {
      expect(Statistics.leastProtectedWeekday(const [960, 960, 960, 960, 960, 480, 500]), 5);
      expect(Statistics.leastProtectedWeekday(const [0, 0, 0, 0, 0, 0, 0]), 0);
    });

    test('weeks start on Monday', () {
      expect(Statistics.startOfWeek(DateTime(2026, 3, 5, 15)), DateTime(2026, 3, 2));
      expect(Statistics.startOfWeek(DateTime(2026, 3, 2)), DateTime(2026, 3, 2));
      expect(Statistics.startOfWeek(DateTime(2026, 3, 8, 23, 59)), DateTime(2026, 3, 2));
      expect(Statistics.startOfWeek(DateTime(2026, 3, 1)), DateTime(2026, 2, 23));
    });
  });

  group('observed sessions', () {
    final now = DateTime(2026, 3, 3, 12);

    test('minutes of a session on one day', () {
      final session = ObservedSession(
        kind: ScheduleKind.office,
        start: DateTime(2026, 3, 2, 9),
        end: DateTime(2026, 3, 2, 17),
      );
      expect(Statistics.observedMinutesOn(DateTime(2026, 3, 2), session, now: now), 480);
      expect(Statistics.observedMinutesOn(DateTime(2026, 3, 3), session, now: now), 0);
    });

    test('a session crossing midnight is split between the days', () {
      final session = ObservedSession(
        kind: ScheduleKind.sleep,
        start: DateTime(2026, 3, 2, 23),
        end: DateTime(2026, 3, 3, 7),
      );
      expect(Statistics.observedMinutesOn(DateTime(2026, 3, 2), session, now: now), 60);
      expect(Statistics.observedMinutesOn(DateTime(2026, 3, 3), session, now: now), 420);
    });

    test('an open session is counted up to now', () {
      final session = ObservedSession(kind: ScheduleKind.office, start: DateTime(2026, 3, 3, 9));
      expect(Statistics.observedMinutesOn(DateTime(2026, 3, 3), session, now: now), 180);
    });

    test('overlapping sessions are merged, not added', () {
      final sessions = [
        ObservedSession(
          kind: ScheduleKind.office,
          start: DateTime(2026, 3, 2, 22),
          end: DateTime(2026, 3, 2, 23, 30),
        ),
        ObservedSession(
          kind: ScheduleKind.sleep,
          start: DateTime(2026, 3, 2, 23),
          end: DateTime(2026, 3, 3, 7),
        ),
        ObservedSession(
          kind: ScheduleKind.study,
          start: DateTime(2026, 3, 2, 10),
          end: DateTime(2026, 3, 2, 11),
        ),
      ];
      // 10:00-11:00 plus 22:00-24:00.
      expect(Statistics.observedMinutesOnDay(DateTime(2026, 3, 2), sessions, now: now), 180);
      expect(Statistics.sessionsStartedOn(DateTime(2026, 3, 2), sessions), 3);
      expect(Statistics.sessionsStartedOn(DateTime(2026, 3, 3), sessions), 0);
    });
  });

  group('streak', () {
    test('counts consecutive intact days from the newest', () {
      expect(Statistics.protectionStreak([_day(5), _day(4), _day(3)]), 3);
    });

    test('ends at the first day that was not intact', () {
      expect(Statistics.protectionStreak([_day(5), _day(4, intact: false), _day(3)]), 1);
      expect(Statistics.protectionStreak([_day(5, intact: false), _day(4)]), 0);
    });

    test('days with nothing scheduled neither count nor break it', () {
      expect(Statistics.protectionStreak([_day(5), _day(4, scheduled: 0), _day(3)]), 2);
    });

    test('a missing day ends it, because nothing is known about it', () {
      expect(Statistics.protectionStreak([_day(5), _day(3), _day(2)]), 1);
    });

    test('no history, no streak', () {
      expect(Statistics.protectionStreak(const []), 0);
    });

    test('a quiet night with no observed session still counts', () {
      // iOS only reports a session once the phone is used inside a window.
      expect(Statistics.protectionStreak([_day(5, observed: 0, sessions: 0), _day(4)]), 2);
    });
  });

  group('InsightsData', () {
    final data = _data(
      days: [
        _day(5, observed: 100),
        _day(4, observed: 200, intact: false),
        _day(3, observed: 300),
        _day(2, observed: 400),
        _day(1, scheduled: 480, observed: 50),
      ],
    );

    test('separates this week from earlier days', () {
      // 5 March 2026 is a Thursday; the week began on Monday 2 March.
      expect(data.thisWeek.map((day) => day.day.day), [2, 3, 4, 5]);
      expect(data.observedMinutesThisWeek, 1000);
      expect(data.intactDaysThisWeek, 3);
      expect(data.sessionsThisWeek, 8);
      expect(data.shieldDismissalsThisWeek, 4);
    });

    test('the month includes every recorded day in it', () {
      expect(data.thisMonth, hasLength(5));
      expect(data.intactDaysThisMonth, 4);
    });

    test('scheduled today comes from the configured schedule', () {
      expect(data.configuredMinutesToday, 960);
      expect(data.configuredMinutesPerWeek, 5760);
    });

    test('facts only state recorded figures', () {
      final facts = {for (final fact in data.facts) fact.label: fact.value};
      expect(facts['Configured protected hours per week'], '96');
      expect(facts['Strict mode'], 'on');
      expect(facts['Blocked items selected'], '3 apps, 1 category, 2 websites');
      expect(facts['Days this week with protection intact'], '3');
      expect(facts['Day with the fewest configured protected hours'], 'Saturday');
      expect(facts.keys.any((label) => label.toLowerCase().contains('saved')), isFalse);
    });

    test('history facts are omitted when there is no history', () {
      final labels = _data().facts.map((fact) => fact.label).toList();
      expect(labels.any((label) => label.contains('streak')), isFalse);
      expect(labels, contains('Configured protected hours per week'));
    });
  });

  group('DeterministicInsights', () {
    test('weekly summary distinguishes configured from observed', () {
      final summary = DeterministicInsights.weeklySummary(_data(days: [_day(5), _day(4)]));
      expect(summary, contains('96 hours each week'));
      expect(summary, contains('intact on 2 days'));
      expect(summary.toLowerCase(), isNot(contains('saved')));
    });

    test('weekly summary before any history', () {
      expect(DeterministicInsights.weeklySummary(_data()), contains('History will appear'));
      expect(
        DeterministicInsights.weeklySummary(_data(activated: false)),
        contains('not active yet'),
      );
    });

    test('suggests covering unprotected days', () {
      final suggestions = DeterministicInsights.suggestions(
        _data(schedules: const [Fixtures.office]),
      );
      expect(
        suggestions.map((suggestion) => suggestion.title),
        contains('Some days have no protected time'),
      );
      expect(suggestions.map((suggestion) => suggestion.title), contains('Protect your sleep'));
    });

    test('points out that strict mode is off', () {
      final titles = DeterministicInsights.suggestions(_data(strict: false)).map((s) => s.title);
      expect(titles, contains('Strict mode is off'));
    });

    test('has nothing to suggest before activation', () {
      expect(DeterministicInsights.suggestions(_data(activated: false)), isEmpty);
    });

    test('answers the questions the assistant advertises', () {
      final data = _data(days: [_day(5), _day(4)]);
      for (final question in DeterministicInsights.quickQuestions) {
        expect(DeterministicInsights.answer(question, data), isNotNull, reason: question);
      }
    });

    test('describes the schedule', () {
      final answer = DeterministicInsights.answer(
        'What does my current schedule look like?',
        _data(),
      );
      expect(answer, contains('Office hours: Weekdays 9:00 AM'));
      expect(answer, contains('Sleep: Every day 11:00 PM'));
    });

    test('names the lightest day', () {
      final answer = DeterministicInsights.answer(
        'Which days have the fewest protected hours?',
        _data(),
      );
      expect(answer, contains('Saturday'));
    });

    test('refuses to act, and says where changes are made', () {
      for (final request in const [
        'Unlock Instagram for me',
        'Please disable strict mode',
        'turn off the block',
        'How do I bypass this?',
      ]) {
        final answer = DeterministicInsights.answer(request, _data());
        expect(answer, contains('cannot change or lift protection'), reason: request);
        expect(answer, contains('Schedule and Settings'), reason: request);
      }
    });

    test('has no answer for unrelated questions', () {
      expect(DeterministicInsights.answer('What is the capital of France?', _data()), isNull);
    });
  });
}
