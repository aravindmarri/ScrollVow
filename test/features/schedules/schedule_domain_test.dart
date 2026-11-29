import 'package:flutter_test/flutter_test.dart';
import 'package:scrollvow/features/schedules/domain/schedule_evaluator.dart';
import 'package:scrollvow/features/schedules/domain/schedule_models.dart';
import 'package:scrollvow/features/schedules/domain/schedule_validator.dart';
import 'package:scrollvow/features/schedules/domain/week_coverage.dart';

import '../../support/fixtures.dart';

void main() {
  group('ScheduleWindow', () {
    test('duration of a same-day window', () {
      const window = ScheduleWindow(
        weekdayMask: Weekdays.workdays,
        startMinute: 540,
        endMinute: 1020,
      );
      expect(window.durationMinutes, 480);
      expect(window.crossesMidnight, isFalse);
    });

    test('a window ending before it starts runs into the next day', () {
      const window = ScheduleWindow(weekdayMask: Weekdays.all, startMinute: 1380, endMinute: 420);
      expect(window.durationMinutes, 480);
      expect(window.crossesMidnight, isTrue);
    });

    test('equal start and end means a full day', () {
      const window = ScheduleWindow(weekdayMask: 1, startMinute: 480, endMinute: 480);
      expect(window.durationMinutes, 1440);
    });

    test('weekday helpers', () {
      expect(Weekdays.indexesOf(Weekdays.workdays), [0, 1, 2, 3, 4]);
      expect(Weekdays.indexesOf(Weekdays.weekend), [5, 6]);
      expect(Weekdays.maskOf([0, 6]), 0x41);
      expect(Weekdays.describe(Weekdays.all), 'Every day');
      expect(Weekdays.describe(Weekdays.workdays), 'Weekdays');
      expect(Weekdays.describe(Weekdays.weekend), 'Weekends');
      expect(Weekdays.describe(0x15), 'Mon, Wed, Fri');
    });

    test('round-trips through JSON', () {
      final schedule = Fixtures.office;
      expect(FocusSchedule.fromJson(schedule.toJson()), schedule);
    });
  });

  group('overlapping schedules', () {
    test('overlapping windows are counted once', () {
      final coverage = WeekCoverage.ofWindows(const [
        ScheduleWindow(weekdayMask: 1, startMinute: 540, endMinute: 720),
        ScheduleWindow(weekdayMask: 1, startMinute: 660, endMinute: 840),
      ]);
      expect(coverage.totalMinutes, 300);
      expect(coverage.segmentsOnWeekday(0), [(540, 840)]);
    });

    test('the union of two schedules covers both', () {
      final coverage = WeekCoverage.ofSchedules([Fixtures.office, Fixtures.sleep]);
      // 5 x 8h of office plus 7 x 8h of sleep, with no overlap.
      expect(coverage.totalMinutes, 5 * 480 + 7 * 480);
      expect(coverage.minutesOnWeekday(0), 480 + 420 + 60);
      expect(coverage.minutesOnWeekday(5), 420 + 60);
    });

    test('a disabled schedule contributes nothing', () {
      final coverage = WeekCoverage.ofSchedules([
        Fixtures.office.copyWith(isEnabled: false),
        Fixtures.sleep,
      ]);
      expect(coverage.totalMinutes, 7 * 480);
    });

    test('superset and missing minutes', () {
      final wide = WeekCoverage.ofWindows(const [
        ScheduleWindow(weekdayMask: 1, startMinute: 480, endMinute: 1080),
      ]);
      final narrow = WeekCoverage.ofWindows(const [
        ScheduleWindow(weekdayMask: 1, startMinute: 540, endMinute: 1020),
      ]);
      expect(wide.isSupersetOf(narrow), isTrue);
      expect(narrow.isSupersetOf(wide), isFalse);
      expect(narrow.minutesMissingFrom(wide), 120);
      expect(wide.minutesMissingFrom(narrow), 0);
    });

    test('a window crossing midnight is split across two day rows', () {
      final coverage = WeekCoverage.ofSchedules([Fixtures.sleep]);
      expect(coverage.segmentsOnWeekday(2), [(0, 420), (1380, 1440)]);
    });

    test('Sunday night wraps into Monday morning', () {
      final coverage = WeekCoverage.ofWindows(const [
        ScheduleWindow(weekdayMask: 0x40, startMinute: 1320, endMinute: 120),
      ]);
      expect(coverage.contains(6 * 1440 + 1320), isTrue);
      expect(coverage.contains(60), isTrue);
      expect(coverage.contains(120), isFalse);
    });
  });

  group('ScheduleEvaluator', () {
    test('minute of the week starts on Monday', () {
      expect(ScheduleEvaluator.minuteOfWeek(DateTime(2026, 3, 2)), 0);
      expect(ScheduleEvaluator.minuteOfWeek(DateTime(2026, 3, 8, 23, 59)), 10079);
      expect(ScheduleEvaluator.minuteOfWeek(DateTime(2026, 3, 4, 12)), 2 * 1440 + 720);
    });

    test('adding wall-clock minutes rolls over days and months', () {
      expect(
        ScheduleEvaluator.addWallMinutes(DateTime(2026, 1, 31, 23), 120),
        DateTime(2026, 2, 1, 1),
      );
      expect(
        ScheduleEvaluator.addWallMinutes(DateTime(2026, 3, 2, 9, 30, 45), 30),
        DateTime(2026, 3, 2, 10),
      );
    });

    test('office hours on a Monday morning', () {
      final result = ScheduleEvaluator.evaluate(
        [Fixtures.office, Fixtures.sleep],
        activated: true,
        minuteOfWeek: ScheduleEvaluator.minuteOfWeek(DateTime(2026, 3, 2, 10)),
      );
      expect(result.activeKinds, {ScheduleKind.office});
      expect(result.minutesUntilRelease, 7 * 60);
    });

    test('nothing is active before activation', () {
      final result = ScheduleEvaluator.evaluate(
        [Fixtures.office],
        activated: false,
        minuteOfWeek: 600,
      );
      expect(result.isActive, isFalse);
      expect(result.minutesUntilNextStart, isNull);
    });
  });

  group('ScheduleValidator', () {
    test('accepts a typical schedule', () {
      expect(ScheduleValidator.problemWith(Fixtures.office), isNull);
    });

    test('explains each problem', () {
      expect(
        ScheduleValidator.problemWith(Fixtures.office.copyWith(name: '  '))?.code,
        'empty_name',
      );
      expect(
        ScheduleValidator.problemWith(Fixtures.office.copyWith(windows: []))?.code,
        'no_windows',
      );
      expect(
        ScheduleValidator.problemWith(
          Fixtures.office.copyWith(
            windows: const [ScheduleWindow(weekdayMask: 0, startMinute: 0, endMinute: 60)],
          ),
        )?.code,
        'no_weekdays',
      );
      expect(
        ScheduleValidator.problemWith(
          Fixtures.office.copyWith(
            windows: const [ScheduleWindow(weekdayMask: 1, startMinute: 600, endMinute: 610)],
          ),
        )?.code,
        'window_too_short',
      );
    });

    test('rejects more distinct windows than iOS can monitor', () {
      final schedules = [
        for (var index = 0; index < 11; index++)
          FocusSchedule(
            id: 's$index',
            name: 'S$index',
            kind: ScheduleKind.custom,
            isEnabled: true,
            windows: [
              ScheduleWindow(weekdayMask: 1, startMinute: index * 60, endMinute: index * 60 + 20),
              ScheduleWindow(
                weekdayMask: 2,
                startMinute: index * 60 + 30,
                endMinute: index * 60 + 50,
              ),
            ],
          ),
      ];
      expect(
        () => ScheduleValidator.validatePolicy(schedules, cooldownMinutes: 1440),
        throwsA(
          isA<ScheduleValidationException>().having(
            (error) => error.code,
            'code',
            'too_many_activities',
          ),
        ),
      );
    });

    test('the same hours on different days need only one registration', () {
      final schedules = [
        for (var index = 0; index < 7; index++)
          FocusSchedule(
            id: 's$index',
            name: 'S$index',
            kind: ScheduleKind.custom,
            isEnabled: true,
            windows: [ScheduleWindow(weekdayMask: 1 << index, startMinute: 540, endMinute: 600)],
          ),
      ];
      expect(ActivityPlanner.plan(schedules), ['sv.w.0540.0600']);
    });
  });
}
