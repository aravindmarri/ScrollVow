import 'package:flutter_test/flutter_test.dart';
import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/features/schedules/domain/schedule_models.dart';
import 'package:scrollvow/features/schedules/domain/simulation_presentation.dart';

/// Seven empty days starting on [firstWeekday] (0 is Monday).
PolicySimulation _week({DateTime? start, int firstWeekday = 0}) => PolicySimulation(
  days: [
    for (var offset = 0; offset < 7; offset++)
      SimulatedDay(
        weekday: (firstWeekday + offset) % 7,
        lengthMinutes: 1440,
        protectedMinutes: 0,
        segments: const [],
      ),
  ],
  totalProtectedMinutes: 0,
  totalMinutes: 7 * 1440,
  changes: const [],
  notes: const [],
  activitiesRequired: 2,
  activityLimit: 20,
  startOfFirstDay: start,
);

const _names = {'office': 'Office hours', 'study': 'Study', 'sleep': 'Sleep'};

String _schedule(String id) => _names[id] ?? 'A schedule';

String _list(int slot) => slot == 1 ? 'Social' : 'List $slot';

String? _note(SimulationNote note, {PolicySimulation? simulation, bool use24Hour = false}) =>
    SimulationPresentation.note(
      simulation ?? _week(),
      note,
      scheduleName: _schedule,
      listName: _list,
      use24Hour: use24Hour,
      vowName: (id) => id == 'evenings' ? 'Reclaim my evenings' : 'vow',
    );

String _segment(SimulationSegment segment, {bool use24Hour = false}) =>
    SimulationPresentation.segment(
      segment,
      scheduleName: _schedule,
      listName: _list,
      use24Hour: use24Hour,
    );

void main() {
  group('days', () {
    test('the first two days are today and tomorrow, the rest carry their date', () {
      final week = _week(start: DateTime(2026, 3, 2));
      expect(SimulationPresentation.dayLabel(week, 0), 'Today');
      expect(SimulationPresentation.dayLabel(week, 1), 'Tomorrow');
      expect(SimulationPresentation.dayLabel(week, 2), 'Wednesday 4 Mar');
      expect(SimulationPresentation.dayLabel(week, 6), 'Sunday 8 Mar');
    });

    test('the date runs on across the end of a month', () {
      // Friday 27 February 2026.
      final week = _week(start: DateTime(2026, 2, 27), firstWeekday: 4);
      expect(SimulationPresentation.dayLabel(week, 2), 'Sunday 1 Mar');
    });

    test('without a start date only the weekday is given', () {
      expect(SimulationPresentation.dayLabel(_week(), 2), 'Wednesday');
    });
  });

  group('segments', () {
    test('the main list is not mentioned on its own', () {
      const segment = SimulationSegment(
        startMinute: 540,
        endMinute: 1020,
        scheduleIds: ['office'],
        kinds: [ScheduleKind.office],
        slots: [0],
      );
      expect(_segment(segment), '9:00 AM – 5:00 PM  Office hours');
      expect(_segment(segment, use24Hour: true), '09:00 – 17:00  Office hours');
    });

    test('another list is named', () {
      const segment = SimulationSegment(
        startMinute: 1080,
        endMinute: 1260,
        scheduleIds: ['study'],
        kinds: [ScheduleKind.study],
        slots: [1],
      );
      expect(_segment(segment), '6:00 PM – 9:00 PM  Study (Social)');
    });

    test('two schedules on two lists name both', () {
      const segment = SimulationSegment(
        startMinute: 960,
        endMinute: 1020,
        scheduleIds: ['office', 'study'],
        kinds: [ScheduleKind.office, ScheduleKind.study],
        slots: [0, 1],
      );
      expect(_segment(segment), '4:00 PM – 5:00 PM  Office hours and Study (main list and Social)');
    });

    test('a stretch that runs to midnight ends at midnight', () {
      const segment = SimulationSegment(
        startMinute: 1380,
        endMinute: 1440,
        scheduleIds: ['sleep'],
        kinds: [ScheduleKind.sleep],
        slots: [0],
      );
      expect(_segment(segment), '11:00 PM – 12:00 AM  Sleep');
    });
  });

  group('changes that are waiting', () {
    const marker = SimulationMarker(
      changeId: 'c1',
      dayIndex: 1,
      minuteOfDay: 600,
      altersTimeline: true,
      summary: 'Delete “Office hours”',
    );

    test('the heading is what the change does', () {
      expect(SimulationPresentation.markerTitle(marker), 'Delete “Office hours”');
      expect(
        SimulationPresentation.markerTitle(
          const SimulationMarker(
            changeId: 'c2',
            dayIndex: 0,
            minuteOfDay: 0,
            altersTimeline: false,
          ),
        ),
        'A change that is waiting',
      );
    });

    test('a change still waiting says when it may apply, at the earliest', () {
      final words = SimulationPresentation.markerDetail(
        _week(),
        marker,
        ready: false,
        use24Hour: false,
      );
      expect(
        words,
        'May take effect tomorrow at 10:00 AM at the earliest, the next time ScrollVow is opened '
        'after that. The days below show it from then.',
      );
    });

    test('a change whose wait is over says it applies on the next check', () {
      final words = SimulationPresentation.markerDetail(
        _week(),
        marker,
        ready: true,
        use24Hour: false,
      );
      expect(words, contains('The wait is over'));
      expect(words, contains('The days below already show it.'));
    });

    test('a change that leaves the hours alone says so', () {
      final words = SimulationPresentation.markerDetail(
        _week(),
        const SimulationMarker(
          changeId: 'c3',
          dayIndex: 3,
          minuteOfDay: 570,
          altersTimeline: false,
          summary: 'Turn off strict mode',
        ),
        ready: false,
        use24Hour: true,
      );
      expect(words, contains('May take effect on Thursday at 09:30 at the earliest'));
      expect(words, contains('It does not change the hours below.'));
    });
  });

  group('notes', () {
    test('one schedule ends while another on the same list carries on', () {
      final words = _note(
        const SimulationNote(
          SimulationNoteCode.overlapExtends,
          dayIndex: 1,
          minuteOfDay: 1020,
          untilDayIndex: 1,
          untilMinute: 1080,
          scheduleId: 'office',
          continuing: ['study'],
          sameList: true,
        ),
      );
      expect(
        words,
        'Office hours ends at 5:00 PM tomorrow, but Study continues. Everything it blocks stays '
        'blocked until 6:00 PM.',
      );
    });

    test('when the lists differ, only what both block stays blocked', () {
      final words = _note(
        const SimulationNote(
          SimulationNoteCode.overlapExtends,
          dayIndex: 0,
          minuteOfDay: 1020,
          untilDayIndex: 1,
          untilMinute: 420,
          scheduleId: 'office',
          continuing: ['sleep'],
          sameList: false,
        ),
      );
      expect(
        words,
        'Office hours ends at 5:00 PM today, but Sleep continues. What only Office hours blocks is '
        'released then; the rest stays blocked until 7:00 AM tomorrow.',
      );
    });

    test('protection that never lifts within the days shown says so', () {
      final words = _note(
        const SimulationNote(
          SimulationNoteCode.overlapExtends,
          dayIndex: 2,
          minuteOfDay: 60,
          scheduleId: 'study',
          continuing: ['sleep'],
          sameList: true,
        ),
      );
      expect(words, contains('Study ends at 1:00 AM on Wednesday, but Sleep continues.'));
      expect(words, contains('stays blocked beyond these days.'));
    });

    test('a short gap is pointed out with its length', () {
      final words = _note(
        const SimulationNote(
          SimulationNoteCode.shortGap,
          dayIndex: 0,
          minuteOfDay: 1020,
          untilDayIndex: 0,
          untilMinute: 1040,
          minutes: 20,
        ),
      );
      expect(
        words,
        'There is a gap of 20 minutes today, from 5:00 PM to 5:20 PM, in which nothing is '
        'blocked.',
      );
    });

    test('the clocks going forward and back are explained', () {
      final forward = _note(
        const SimulationNote(
          SimulationNoteCode.clocksSkipAhead,
          dayIndex: 6,
          minuteOfDay: 120,
          endMinute: 180,
          minutes: 60,
        ),
      );
      expect(
        forward,
        'The clocks go forward on Sunday: 2:00 AM to 3:00 AM does not happen. Protection is 60 '
        'minutes shorter that day.',
      );

      final back = _note(
        const SimulationNote(
          SimulationNoteCode.clocksFallBack,
          dayIndex: 6,
          minuteOfDay: 60,
          endMinute: 120,
          minutes: 0,
        ),
      );
      expect(back, 'The clocks go back on Sunday: 1:00 AM to 2:00 AM happens twice.');
    });

    test('whole-plan observations', () {
      expect(
        _note(const SimulationNote(SimulationNoteCode.nothingScheduled)),
        contains('Nothing is scheduled'),
      );
      expect(_note(const SimulationNote(SimulationNoteCode.alwaysOn)), contains('never lifts'));
      expect(
        _note(const SimulationNote(SimulationNoteCode.redundantSchedule, scheduleId: 'study')),
        startsWith('Study adds nothing of its own'),
      );
      expect(
        _note(const SimulationNote(SimulationNoteCode.listEmpty, scheduleId: 'study', slot: 1)),
        'Study blocks nothing, because “Social” is empty.',
      );
      expect(
        _note(const SimulationNote(SimulationNoteCode.listEmpty, scheduleId: 'office', slot: 0)),
        'Office hours blocks nothing, because the main list is empty.',
      );
      expect(
        _note(const SimulationNote(SimulationNoteCode.capacityHigh, count: 17)),
        startsWith('These schedules need 17 of the 20 time windows'),
      );
      expect(
        _note(const SimulationNote(SimulationNoteCode.changeDropped, changeId: 'c1')),
        contains('can no longer be applied'),
      );
    });

    test('a vow beginning and ending within the days shown is named', () {
      expect(
        _note(const SimulationNote(SimulationNoteCode.vowStarts, dayIndex: 1, vowId: 'evenings')),
        'The vow “Reclaim my evenings” begins tomorrow. Its schedules block nothing before then.',
      );
      expect(
        _note(const SimulationNote(SimulationNoteCode.vowEnds, dayIndex: 0, vowId: 'evenings')),
        startsWith('The vow “Reclaim my evenings” ends today.'),
      );
      expect(_note(const SimulationNote(SimulationNoteCode.vowEnds, dayIndex: 0)), isNull);
    });

    test('a daily limit is named, and the preview says it cannot show when it runs out', () {
      expect(
        _note(const SimulationNote(SimulationNoteCode.budgetLimit, slot: 1, minutes: 30)),
        '“Social” has a daily limit of 30 minutes. Once iOS says it has been used, the list is '
        'blocked for the rest of that day, which these days cannot show.',
      );
      expect(
        _note(const SimulationNote(SimulationNoteCode.budgetLimit, slot: 0, minutes: 15)),
        startsWith('The main list has a daily limit of 15 minutes.'),
      );
      expect(_note(const SimulationNote(SimulationNoteCode.budgetLimit, slot: 1)), isNull);
    });

    test('a note this version does not know is left out, not guessed at', () {
      expect(_note(const SimulationNote('something_new')), isNull);
    });

    test('a note that is missing what its sentence needs is left out', () {
      expect(_note(const SimulationNote(SimulationNoteCode.overlapExtends)), isNull);
      expect(_note(const SimulationNote(SimulationNoteCode.shortGap, dayIndex: 0)), isNull);
      expect(_note(const SimulationNote(SimulationNoteCode.redundantSchedule)), isNull);
    });
  });

  test('the disclaimer says the preview is a plan and not a report', () {
    expect(SimulationPresentation.disclaimer, contains('preview, not a report'));
    expect(SimulationPresentation.disclaimer, contains('cannot see what iOS actually blocks'));
  });
}
