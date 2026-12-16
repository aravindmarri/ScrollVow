import 'package:flutter_test/flutter_test.dart';
import 'package:scrollvow/features/dashboard/domain/today_plan.dart';
import 'package:scrollvow/features/dashboard/presentation/today_card.dart';
import 'package:scrollvow/features/protection/domain/policy_simulator.dart';
import 'package:scrollvow/features/schedules/domain/schedule_models.dart';

SimulationSegment _segment(int start, int end) => SimulationSegment(
  startMinute: start,
  endMinute: end,
  scheduleIds: const ['s'],
  kinds: const [ScheduleKind.custom],
  slots: const [0],
);

SimulatedDay _day(List<SimulationSegment> segments, {int length = 1440}) => SimulatedDay(
  weekday: 0,
  lengthMinutes: length,
  protectedMinutes: segments.fold(0, (sum, s) => sum + s.minutes),
  segments: segments,
);

PolicySimulation _simulation(List<SimulatedDay> days) => PolicySimulation(
  days: days,
  totalProtectedMinutes: 0,
  totalMinutes: 0,
  changes: const [],
  notes: const [],
  activitiesRequired: 0,
  activityLimit: 20,
);

DateTime _at(int hour, int minute) => DateTime(2026, 12, 14, hour, minute);

void main() {
  test('an empty day says so', () {
    final plan = TodayPlan.from(_simulation([_day(const [])]), _at(9, 0));
    expect(plan.isEmpty, isTrue);
    expect(todaySummary(plan, use24Hour: true), 'Nothing is scheduled to be protected today.');
  });

  test('overlapping and touching segments become one window', () {
    final plan = TodayPlan.from(
      _simulation([
        _day([_segment(540, 720), _segment(600, 780), _segment(780, 840), _segment(1200, 1260)]),
      ]),
      _at(8, 0),
    );
    expect(plan.windows, const [
      TodayWindow(startMinute: 540, endMinute: 840),
      TodayWindow(startMinute: 1200, endMinute: 1260),
    ]);
    expect(plan.protectedMinutes, 360);
  });

  test('inside a window: protected now, until its end, with what is left', () {
    final plan = TodayPlan.from(
      _simulation([
        _day([_segment(540, 1020), _segment(1320, 1440)]),
      ]),
      _at(10, 0),
    );
    expect(plan.current, const TodayWindow(startMinute: 540, endMinute: 1020));
    expect(plan.next, const TodayWindow(startMinute: 1320, endMinute: 1440));
    expect(plan.protectedMinutesLeft, 420 + 120);
    expect(plan.freeMinutesLeft, 840 - 540);
    expect(
      todaySummary(plan, use24Hour: true),
      'Protected now, until 17:00. 9 h of protection left today.',
    );
  });

  test('between windows: free until the next one', () {
    final plan = TodayPlan.from(
      _simulation([
        _day([_segment(540, 1020)]),
      ]),
      _at(7, 30),
    );
    expect(plan.current, isNull);
    expect(todaySummary(plan, use24Hour: true), startsWith('Free until 09:00.'));
  });

  test('after the last window: nothing more today', () {
    final plan = TodayPlan.from(
      _simulation([
        _day([_segment(540, 1020)]),
      ]),
      _at(18, 0),
    );
    expect(plan.protectedMinutesLeft, 0);
    expect(todaySummary(plan, use24Hour: true), 'Nothing more is protected today.');
  });

  test('a night window carries on past midnight only when tomorrow starts protected', () {
    final carried = TodayPlan.from(
      _simulation([
        _day([_segment(1320, 1440)]),
        _day([_segment(0, 420)]),
      ]),
      _at(23, 0),
    );
    expect(carried.current?.runsPastMidnight, isTrue);
    expect(todaySummary(carried, use24Hour: true), startsWith('Protected now, past midnight.'));

    final ends = TodayPlan.from(
      _simulation([
        _day([_segment(1320, 1440)]),
        _day(const []),
      ]),
      _at(23, 0),
    );
    expect(ends.current?.runsPastMidnight, isFalse);
  });
}
