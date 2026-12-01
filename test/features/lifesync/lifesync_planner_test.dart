import 'package:flutter_test/flutter_test.dart';
import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/features/lifesync/domain/lifesync_planner.dart';
import 'package:scrollvow/features/schedules/domain/schedule_models.dart';
import 'package:scrollvow/features/schedules/domain/schedule_validator.dart';

/// Monday 2 March 2026, 08:00.
final _now = DateTime(2026, 3, 2, 8);
const _monday = 20514;

CalendarOccurrence _event(
  String key,
  DateTime start,
  DateTime end, {
  bool allDay = false,
  bool recurring = false,
}) => CalendarOccurrence(
  key: key,
  calendarId: 'work',
  title: key,
  start: start,
  end: end,
  isAllDay: allDay,
  isRecurring: recurring,
);

DateTime _mar(int day, int hour, [int minute = 0]) => DateTime(2026, 3, day, hour, minute);

const _settings = LifeSyncSettings(calendarIds: ['work']);

List<(int, int)> _windows(DayPlan plan) => [
  for (final window in plan.windows) (window.startMinute, window.endMinute),
];

void main() {
  group('planning', () {
    test('buffers are added and events that touch become one window', () {
      final plan = LifeSyncPlanner.plan(
        [
          _event('standup', _mar(2, 9), _mar(2, 9, 15)),
          _event('meeting', _mar(2, 9, 20), _mar(2, 10)),
        ],
        _settings,
        _now,
      );
      final monday = plan.dayPlan(_monday)!;
      expect(_windows(monday), [(530, 610)], reason: '08:50 to 10:10');
      expect(monday.blocks.single.occurrences, hasLength(2));
      expect(monday.blocks.single.overlapping, isFalse, reason: 'only their buffers meet');
      expect(monday.windows.single.weekdayMask, 1, reason: 'Monday only');
    });

    test('events that overlap in the calendar are pointed out', () {
      final plan = LifeSyncPlanner.plan(
        [
          _event('review', _mar(2, 14), _mar(2, 15)),
          _event('call', _mar(2, 14, 30), _mar(2, 14, 45)),
        ],
        _settings,
        _now,
      );
      final block = plan.dayPlan(_monday)!.blocks.single;
      expect(block.overlapping, isTrue);
      expect((block.start, block.end), (_mar(2, 13, 50), _mar(2, 15, 10)));
    });

    test('what cannot or should not be protected is said, with the reason', () {
      final plan = LifeSyncPlanner.plan(
        [
          _event('over', _mar(2, 6), _mar(2, 7)),
          _event('holiday', DateTime(2026, 3, 3), DateTime(2026, 3, 4), allDay: true),
          _event('left out', _mar(2, 12), _mar(2, 13)),
          _event('marathon', _mar(4, 0), _mar(4, 23, 59)),
          _event('next week', _mar(9, 10), _mar(9, 11)),
        ],
        _settings.copyWith(excludedKeys: {'left out'}),
        _now,
      );
      expect(plan.skipped, {
        'over': SkipReason.finished,
        'holiday': SkipReason.allDay,
        'left out': SkipReason.excluded,
        'marathon': SkipReason.tooLong,
      });
      expect(plan.days, isEmpty, reason: 'next Monday is past the seven days');
    });

    test('an event already under way is protected from now, not from the past', () {
      final plan = LifeSyncPlanner.plan(
        [_event('early', _mar(2, 7, 30), _mar(2, 8, 30))],
        _settings,
        DateTime(2026, 3, 2, 8, 0, 40),
      );
      expect(_windows(plan.dayPlan(_monday)!), [(480, 520)], reason: '08:00 to 08:40');
    });

    test('a short event is lengthened to the shortest window iOS can watch', () {
      final plan = LifeSyncPlanner.plan(
        [_event('quick', _mar(2, 16), _mar(2, 16, 5))],
        _settings.copyWith(minutesBefore: 0, minutesAfter: 0),
        _now,
      );
      final block = plan.dayPlan(_monday)!.blocks.single;
      expect(block.lengthened, isTrue);
      expect(_windows(plan.dayPlan(_monday)!), [(960, 975)]);
    });

    test('a window that runs past midnight belongs to the day it starts on', () {
      final plan = LifeSyncPlanner.plan(
        [_event('late', _mar(2, 23, 30), _mar(3, 0, 30))],
        _settings,
        _now,
      );
      expect(_windows(plan.dayPlan(_monday)!), [(1400, 40)]);
      expect(plan.dayPlan(_monday + 1), isNull);
    });

    test('a day holds at most the windows a schedule can', () {
      final plan = LifeSyncPlanner.plan(
        [
          for (var hour = 8; hour < 17; hour++)
            _event('slot $hour', _mar(4, hour), _mar(4, hour, 20)),
        ],
        _settings.copyWith(minutesBefore: 0, minutesAfter: 0),
        _now,
      );
      expect(plan.dayPlan(_monday + 2)!.windows, hasLength(PolicyLimits.maxWindowsPerSchedule));
      expect(plan.skipped, {'slot 16': SkipReason.tooManyWindows});
    });
  });

  group('the vow for a day', () {
    test('is a Focus vow for that day only, locked for an hour when chosen', () {
      final locked = LifeSyncPlanner.vowFor(_monday, _settings);
      expect(locked.id, 'lifesync-20514');
      expect(locked.name, 'Calendar, Mon 2 Mar');
      expect(locked.mode, VowMode.focus);
      expect((locked.startDay, locked.lastDay), (_monday, _monday));
      expect(locked.cooldownMinutes, 60);
      expect(LifeSyncPlanner.vowFor(_monday, _settings.copyWith(locked: false)).cooldownMinutes, 0);
      expect(LifeSyncPlanner.dayOf(locked), _monday);
    });

    test('its schedule names no event and uses the chosen list', () {
      final plan = LifeSyncPlanner.plan(
        [_event('Interview with Acme', _mar(2, 11), _mar(2, 12))],
        _settings.copyWith(slot: 1),
        _now,
      );
      final schedule = LifeSyncPlanner.scheduleFor(
        plan.dayPlan(_monday)!,
        _settings.copyWith(slot: 1),
      );
      expect(schedule.id, 'lifesync-20514-time');
      expect(schedule.vowId, 'lifesync-20514');
      expect(schedule.name, 'Calendar events');
      expect(schedule.selectionSlot, 1);
      expect(schedule.windows.single.startMinute, 650);
    });
  });

  group('comparing with the calendar as it is now', () {
    const morning = ScheduleWindow(weekdayMask: 1, startMinute: 540, endMinute: 600);
    const longer = ScheduleWindow(weekdayMask: 1, startMinute: 530, endMinute: 620);
    const evening = ScheduleWindow(weekdayMask: 1, startMinute: 1140, endMinute: 1200);
    const lateNight = ScheduleWindow(weekdayMask: 1, startMinute: 1400, endMinute: 40);

    test('each case', () {
      expect(LifeSyncPlanner.compare(null, const [morning]), DaySync.notProtected);
      expect(LifeSyncPlanner.compare(const [morning], const [morning]), DaySync.asPlanned);
      expect(LifeSyncPlanner.compare(const [morning], const [longer, evening]), DaySync.more);
      expect(LifeSyncPlanner.compare(const [longer], const [morning]), DaySync.changed);
      expect(LifeSyncPlanner.compare(const [morning, evening], const [morning]), DaySync.changed);
      expect(LifeSyncPlanner.compare(const [morning], const []), DaySync.changed);
      expect(LifeSyncPlanner.compare(const [lateNight], const [lateNight]), DaySync.asPlanned);
    });
  });

  group('settings', () {
    test('survive being stored', () {
      final settings = _settings.copyWith(
        minutesBefore: 15,
        minutesAfter: 5,
        excludedKeys: {'b', 'a'},
        slot: 2,
        locked: false,
      );
      final restored = LifeSyncSettings.fromJson(settings.toJson());
      expect(restored.toJson(), settings.toJson());
      expect(restored.toJson()['excludedKeys'], ['a', 'b']);
    });

    test('a damaged buffer never reads as more than the choices offered', () {
      final settings = LifeSyncSettings.fromJson({'minutesBefore': 25, 'minutesAfter': -4});
      expect(settings.minutesBefore, 15);
      expect(settings.minutesAfter, 0);
      expect(settings.calendarIds, isEmpty, reason: 'no calendar is read until one is chosen');
    });
  });
}
