import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollvow/core/database/app_database.dart';
import 'package:scrollvow/features/reset/data/reset_store.dart';
import 'package:scrollvow/features/reset/domain/vow_reset.dart';
import 'package:scrollvow/features/reset/presentation/reset_screen.dart';

import '../../support/test_app.dart';

ResetEntry _entry(int id, String label, DateTime at) =>
    ResetEntry(id: id, label: label, doneAt: at);

void main() {
  // Monday 2 March 2026, 10:00.
  final now = DateTime(2026, 3, 2, 10);

  group('labels', () {
    test('are trimmed and their spaces collapsed', () {
      expect(VowReset.acceptLabel('  Go   for a walk ', const []), 'Go for a walk');
    });

    test('empty, too long or repeated labels are refused', () {
      expect(VowReset.acceptLabel('   ', const []), isNull);
      expect(VowReset.acceptLabel('x' * (VowReset.maxLabelLength + 1), const []), isNull);
      expect(VowReset.acceptLabel('x' * VowReset.maxLabelLength, const []), isNotNull);
      expect(VowReset.acceptLabel('read a book', const ['Read a book']), isNull);
    });
  });

  group('the summary', () {
    test('is empty with nothing recorded', () {
      final summary = VowReset.summarise(const [], now);
      expect(summary.isEmpty, isTrue);
      expect(summary.favourite, isNull);
    });

    test('counts today, seven days and 28 days by local day', () {
      final summary = VowReset.summarise([
        _entry(1, 'Walk', DateTime(2026, 3, 2, 8)),
        _entry(2, 'Walk', DateTime(2026, 3, 1, 23, 59)),
        _entry(3, 'Read', DateTime(2026, 2, 24, 9)), // six days ago
        _entry(4, 'Read', DateTime(2026, 2, 23, 9)), // seven days ago
        _entry(5, 'Read', DateTime(2026, 2, 3, 9)), // 27 days ago
        _entry(6, 'Read', DateTime(2026, 2, 2, 9)), // 28 days ago: outside
      ], now);
      expect(summary.today, 1);
      expect(summary.lastSevenDays, 3);
      expect(summary.lastTwentyEightDays, 5);
    });

    test('ignores entries after now', () {
      final summary = VowReset.summarise([_entry(1, 'Walk', DateTime(2026, 3, 2, 11))], now);
      expect(summary.today, 0);
    });

    test('days in a row end today, or yesterday when today has none yet', () {
      final days = [
        _entry(1, 'Walk', DateTime(2026, 3, 1, 9)),
        _entry(2, 'Walk', DateTime(2026, 2, 28, 9)),
        _entry(3, 'Walk', DateTime(2026, 2, 26, 9)),
      ];
      expect(VowReset.summarise(days, now).daysInARow, 2);
      final withToday = [...days, _entry(4, 'Walk', DateTime(2026, 3, 2, 9))];
      expect(VowReset.summarise(withToday, now).daysInARow, 3);
      // A gap of two days breaks it.
      expect(VowReset.summarise([days.last], now).daysInARow, 0);
    });

    test('a run of days is counted across a daylight-saving change', () {
      // Europe and the US move their clocks in late March; local dates are used either way.
      final at = DateTime(2026, 3, 30, 10);
      final entries = [
        for (var day = 25; day <= 30; day++) _entry(day, 'Walk', DateTime(2026, 3, day, 9)),
      ];
      expect(VowReset.summarise(entries, at).daysInARow, 6);
    });

    test('a favourite needs two entries and no tie', () {
      expect(
        VowReset.summarise([_entry(1, 'Walk', DateTime(2026, 3, 2, 8))], now).favourite,
        isNull,
      );
      final tied = [
        _entry(1, 'Walk', DateTime(2026, 3, 2, 8)),
        _entry(2, 'Walk', DateTime(2026, 3, 1, 8)),
        _entry(3, 'Read', DateTime(2026, 3, 2, 9)),
        _entry(4, 'Read', DateTime(2026, 3, 1, 9)),
      ];
      expect(VowReset.summarise(tied, now).favourite, isNull);
      final clear = [...tied, _entry(5, 'Read', DateTime(2026, 2, 28, 9))];
      expect(VowReset.summarise(clear, now).favourite, 'Read');
    });
  });

  group('the store', () {
    late AppDatabase database;
    late ResetStore store;

    setUp(() {
      database = AppDatabase(NativeDatabase.memory());
      store = ResetStore(database);
    });
    tearDown(() => database.close());

    test('offers the starter list once, and removing them does not bring them back', () async {
      final first = await store.alternatives();
      expect(first.map((alternative) => alternative.label), VowReset.starterAlternatives);
      for (final alternative in first) {
        await store.removeAlternative(alternative.id);
      }
      expect(await store.alternatives(), isEmpty);
    });

    test('adds at the end, refuses duplicates and stops when full', () async {
      await store.alternatives();
      expect(await store.addAlternative('Water the plants'), isTrue);
      expect((await store.alternatives()).last.label, 'Water the plants');
      expect(await store.addAlternative('water the PLANTS'), isFalse);
      var count = (await store.alternatives()).length;
      while (count < VowReset.maxAlternatives) {
        expect(await store.addAlternative('Thing $count'), isTrue);
        count++;
      }
      expect(await store.addAlternative('One too many'), isFalse);
    });

    test('keeps what was recorded when an alternative is removed or renamed', () async {
      final walk = (await store.alternatives()).first;
      await store.record(walk.label, at: now);
      await store.removeAlternative(walk.id);
      final entries = await store.entriesSince(now.subtract(const Duration(days: 1)));
      expect(entries.single.label, walk.label);
    });

    test('takes an entry back, and forgets entries older than 90 days', () async {
      final old = await store.record('Walk', at: now.subtract(const Duration(days: 91)));
      expect(old, isPositive);
      final id = await store.record('Read', at: now);
      final all = await store.entriesSince(DateTime(2000));
      expect(all.map((entry) => entry.label), ['Read']);
      await store.deleteEntry(id);
      expect(await store.entriesSince(DateTime(2000)), isEmpty);
    });
  });

  group('the screen', () {
    testWidgets('records only when "Did it" is tapped, and can undo it', (tester) async {
      final harness = TestHarness();
      addTearDown(harness.dispose);
      await harness.pumpWidget(tester, const ResetScreen());

      expect(find.text(VowReset.starterAlternatives.first), findsOneWidget);
      await tester.scrollUntilVisible(find.byKey(const Key('reset-summary-empty')), 200);
      expect(find.byKey(const Key('reset-summary-empty')), findsOneWidget);
      expect(await harness.database.select(harness.database.resetEntries).get(), isEmpty);

      final first = (await harness.database.select(harness.database.resetAlternatives).get()).last;
      await tester.ensureVisible(find.byKey(Key('reset-did-${first.id}')));
      await tester.tap(find.byKey(Key('reset-did-${first.id}')));
      await settle(tester);

      expect(await harness.database.select(harness.database.resetEntries).get(), hasLength(1));
      await tester.scrollUntilVisible(find.byKey(const Key('reset-summary')), 200);
      expect(find.byKey(const Key('reset-summary')), findsOneWidget);
      expect(find.textContaining('1 today'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await settle(tester);
      expect(await harness.database.select(harness.database.resetEntries).get(), isEmpty);
    });

    testWidgets('adds and removes an alternative', (tester) async {
      final harness = TestHarness();
      addTearDown(harness.dispose);
      await harness.pumpWidget(tester, const ResetScreen());

      await tester.tap(find.byKey(const Key('reset-add')));
      await settle(tester);
      await tester.enterText(find.byKey(const Key('reset-add-field')), 'Water the plants');
      await tester.tap(find.byKey(const Key('reset-add-save')));
      await settle(tester);
      await tester.scrollUntilVisible(find.text('Water the plants'), 200);
      expect(find.text('Water the plants'), findsOneWidget);

      final added = (await harness.database.select(harness.database.resetAlternatives).get()).last;
      await tester.tap(find.byKey(Key('reset-remove-${added.id}')));
      await settle(tester);
      expect(find.text('Water the plants'), findsNothing);
    });
  });
}
