import 'package:flutter_test/flutter_test.dart';
import 'package:scrollvow/features/vows/domain/vow_models.dart';
import 'package:scrollvow/features/vows/domain/vow_presentation.dart';

import '../../support/fixtures.dart';

void main() {
  const vow = Fixtures.evenings; // 2 to 31 March 2026, made on the 2nd.
  const today = Fixtures.today;

  group('period', () {
    test('a bounded vow names its first and last day', () {
      expect(VowPresentation.period(vow), '2 Mar – 31 Mar');
    });

    test('an open-ended vow says so', () {
      expect(VowPresentation.period(vow.copyWith(lastDay: null)), 'From 2 Mar, open-ended');
    });

    test('a one-day vow names its day', () {
      expect(VowPresentation.period(vow.copyWith(lastDay: today)), 'Only on Mon 2 Mar');
    });

    test('a vow across the new year gives the years', () {
      final winter = vow.copyWith(
        startDay: LocalDay.number(2026, 12, 20),
        lastDay: LocalDay.number(2027, 1, 10),
      );
      expect(VowPresentation.period(winter), '20 Dec 2026 – 10 Jan 2027');
    });
  });

  group('progress', () {
    test('by state', () {
      expect(VowPresentation.progress(vow, VowState.draft, today), 'Not made yet');
      expect(VowPresentation.progress(vow, VowState.active, today + 11), 'Day 12 of 30');
      expect(
        VowPresentation.progress(vow.copyWith(lastDay: null), VowState.active, today + 39),
        'Day 40 · open-ended',
      );
      expect(
        VowPresentation.progress(vow, VowState.completed, today + 40),
        'Completed all 30 days',
      );
      expect(
        VowPresentation.progress(
          vow.copyWith(endedEarlyOn: today + 5),
          VowState.interrupted,
          today + 9,
        ),
        'Ended early on day 5 of 30',
      );
    });

    test('a vow that has not started says when it does', () {
      final later = vow.copyWith(startDay: today + 1, lastDay: today + 30);
      expect(VowPresentation.progress(later, VowState.scheduled, today), 'Starts tomorrow');
      final much = vow.copyWith(startDay: today + 4, lastDay: today + 30);
      expect(VowPresentation.progress(much, VowState.scheduled, today), 'Starts Fri 6 Mar');
    });

    test('the share of the period passed', () {
      expect(VowPresentation.fraction(vow, today + 14), 0.5);
      expect(VowPresentation.fraction(vow.copyWith(lastDay: null), today), isNull);
      expect(VowPresentation.fraction(vow.copyWith(committedOn: null), today), isNull);
    });
  });

  group('rules', () {
    test('what a change waits for, by mode', () {
      expect(VowPresentation.rule(vow), 'Anything that weakens it waits 1 day first.');
      expect(
        VowPresentation.rule(vow.copyWith(mode: VowMode.mindful, cooldownMinutes: 0)),
        'Changes to it apply at once.',
      );
      expect(
        VowPresentation.rule(vow.copyWith(mode: VowMode.focus, cooldownMinutes: 0)),
        'Changes to it apply at once.',
      );
      expect(
        VowPresentation.rule(vow.copyWith(mode: VowMode.focus, cooldownMinutes: 240)),
        'Anything that weakens it waits 4 hours first.',
      );
    });

    test('making a vow says what will wait', () {
      final text = VowPresentation.commitment(vow);
      expect(text, startsWith('Its schedules will hold for 30 days (2 Mar – 31 Mar).'));
      expect(text, contains('ending it early'));
      expect(text, contains('wait 1 day'));
      expect(text, contains('Adding protection applies at once.'));
    });
  });

  group('milestones', () {
    test('only those within the vow', () {
      expect(VowPresentation.milestones(vow), [1, 7, 14, 30]);
      expect(
        VowPresentation.milestones(vow.copyWith(lastDay: null)),
        VowPresentation.milestoneDays,
      );
    });

    test('reached by day, stopped by an early end, none for a draft', () {
      expect(VowPresentation.reached(vow, today), [1]);
      expect(VowPresentation.reached(vow, today + 13), [1, 7, 14]);
      expect(VowPresentation.reached(vow, today + 400), [1, 7, 14, 30]);
      expect(VowPresentation.reached(vow.copyWith(endedEarlyOn: today + 10), today + 20), [1, 7]);
      expect(VowPresentation.reached(vow.copyWith(committedOn: null), today + 20), isEmpty);
    });
  });
}
