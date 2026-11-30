import 'package:flutter_test/flutter_test.dart';
import 'package:scrollvow/features/schedules/domain/schedule_evaluator.dart';
import 'package:scrollvow/features/schedules/domain/schedule_models.dart';
import 'package:scrollvow/features/schedules/domain/schedule_validator.dart';
import 'package:scrollvow/features/schedules/domain/week_coverage.dart';

import '../../support/fixtures.dart';

// The rules for blocked lists, stated plainly. The shared vectors in
// test_vectors/ check the same rules against the Swift engine; these are the
// cases a reader would ask about first.

Matcher _rejectedWith(String code) =>
    throwsA(isA<ScheduleValidationException>().having((error) => error.code, 'code', code));

void main() {
  group('which list a schedule shields', () {
    test('a schedule with no list of its own shields the main list', () {
      expect(Fixtures.office.listSlot, SelectionList.mainSlot);
      expect(Fixtures.evening.listSlot, 1);
      expect(Fixtures.office.onList(2).listSlot, 2);
    });

    test('the main list is stored as no list at all', () {
      expect(Fixtures.evening.onList(SelectionList.mainSlot).selectionSlot, isNull);
      expect(Fixtures.evening.onList(null).selectionSlot, isNull);
      expect(Fixtures.office.toJson().containsKey('selectionSlot'), isFalse);
      expect(Fixtures.evening.toJson()['selectionSlot'], 1);
    });

    test('a schedule read back from JSON keeps its list', () {
      expect(FocusSchedule.fromJson(Fixtures.evening.toJson()), Fixtures.evening);
      expect(FocusSchedule.fromJson(Fixtures.office.toJson()), Fixtures.office);
    });

    test('two schedules that differ only in their list are different schedules', () {
      expect(Fixtures.office.onList(1), isNot(Fixtures.office));
    });

    test('only lists that a schedule which is switched on shields are in use', () {
      expect(WeekCoverage.slotsInUse(const [Fixtures.office, Fixtures.evening]), [0, 1]);
      expect(
        WeekCoverage.slotsInUse([Fixtures.office, Fixtures.evening.copyWith(isEnabled: false)]),
        [0],
      );
    });

    test('the lists to shield follow the clock', () {
      const schedules = [Fixtures.office, Fixtures.evening];
      // Monday at 10:00, 19:00 and 22:00.
      expect(ScheduleEvaluator.activeSlots(schedules, activated: true, minuteOfWeek: 600), [0]);
      expect(ScheduleEvaluator.activeSlots(schedules, activated: true, minuteOfWeek: 1140), [1]);
      expect(
        ScheduleEvaluator.activeSlots(schedules, activated: true, minuteOfWeek: 1320),
        isEmpty,
      );
      expect(
        ScheduleEvaluator.activeSlots(schedules, activated: false, minuteOfWeek: 600),
        isEmpty,
        reason: 'nothing is shielded before protection is activated',
      );
    });
  });

  group('what counts as removing protection', () {
    test('the same hours on another list do not stand in for the first list', () {
      final moved = [Fixtures.office.onList(1)];
      expect(WeekCoverage.minutesRemoved(const [Fixtures.office], moved), 2400);
    });

    test('unless that list is known to contain everything in the first', () {
      final moved = [Fixtures.office.onList(1)];
      expect(
        WeekCoverage.minutesRemoved(
          const [Fixtures.office],
          moved,
          supersets: const [
            [0, 1],
          ],
        ),
        0,
      );
      // Containment runs one way only.
      expect(
        WeekCoverage.minutesRemoved(
          const [Fixtures.office],
          moved,
          supersets: const [
            [1, 0],
          ],
        ),
        2400,
      );
    });

    test('adding a schedule on another list removes nothing', () {
      expect(
        WeekCoverage.minutesRemoved(
          const [Fixtures.office],
          const [Fixtures.office, Fixtures.evening],
        ),
        0,
      );
    });

    test('a minute that two lists shielded is counted once', () {
      final both = [Fixtures.office, Fixtures.office.copyWith(id: 'office-2').onList(1)];
      expect(WeekCoverage.minutesRemoved(both, const <FocusSchedule>[]), 2400);
    });

    test('a paused schedule shielded nothing, so pausing it again removes nothing', () {
      final paused = [Fixtures.evening.copyWith(isEnabled: false)];
      expect(WeekCoverage.minutesRemoved(paused, const <FocusSchedule>[]), 0);
    });
  });

  group('rules for the lists themselves', () {
    test('a schedule must point at a list that exists', () {
      expect(
        () => ScheduleValidator.validatePolicy(const [Fixtures.evening], cooldownMinutes: 1440),
        _rejectedWith('unknown_selection_list'),
      );
      // With the list, the same schedule is fine.
      ScheduleValidator.validatePolicy(
        const [Fixtures.evening],
        cooldownMinutes: 1440,
        lists: const [Fixtures.social],
      );
    });

    test('a name is needed, and it has a limit', () {
      expect(() => ScheduleValidator.validateListName('   '), _rejectedWith('empty_list_name'));
      expect(
        () => ScheduleValidator.validateListName('x' * (PolicyLimits.maxListNameLength + 1)),
        _rejectedWith('list_name_too_long'),
      );
      // Surrounding space does not count towards the limit.
      ScheduleValidator.validateListName('  ${'x' * PolicyLimits.maxListNameLength}  ');
    });

    test('two lists cannot share a name or a slot', () {
      expect(
        () => ScheduleValidator.validateLists(const [
          SelectionList(slot: 1, name: 'Social'),
          SelectionList(slot: 2, name: ' social'),
        ]),
        _rejectedWith('duplicate_list_name'),
      );
      expect(
        () => ScheduleValidator.validateLists(const [
          SelectionList(slot: 1, name: 'Social'),
          SelectionList(slot: 1, name: 'Games'),
        ]),
        _rejectedWith('duplicate_list_slot'),
      );
    });

    test('the main list has no entry of its own, and slots end at eight', () {
      expect(
        () => ScheduleValidator.validateLists(const [SelectionList(slot: 0, name: 'Main')]),
        _rejectedWith('invalid_list_slot'),
      );
      expect(
        () => ScheduleValidator.validateLists(const [SelectionList(slot: 9, name: 'Ninth')]),
        _rejectedWith('invalid_list_slot'),
      );
    });

    test('a list reports how many items it holds', () {
      const list = SelectionList(
        slot: 1,
        name: 'Social',
        applicationCount: 2,
        categoryCount: 1,
        webDomainCount: 3,
      );
      expect(list.itemCount, 6);
      expect(list.copyWith(name: 'Evenings').itemCount, 6);
      expect(list.copyWith(name: 'Evenings'), isNot(list));
    });
  });
}
