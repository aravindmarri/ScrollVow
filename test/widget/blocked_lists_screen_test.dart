import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollvow/core/platform/protection_models.dart';

import '../support/fixtures.dart';
import '../support/test_app.dart';

// Blocked lists: the main list every schedule uses by default, and the named
// lists a schedule can be given instead. Every change is a request to the
// engine, so these tests check what the engine holds afterwards as well as
// what the screen says.

Future<void> _openSchedule(WidgetTester tester, TestHarness harness) async {
  await harness.pumpApp(tester);
  await tester.tap(find.text('Schedule'));
  await settle(tester);
}

Future<void> _openLists(WidgetTester tester, TestHarness harness) async {
  await _openSchedule(tester, harness);
  await tester.tap(find.byKey(const Key('lists-link')));
  await settle(tester);
}

/// Types [name] into the name dialog and confirms it.
Future<void> _submitName(WidgetTester tester, String name) async {
  await tester.enterText(find.byKey(const Key('list-name-field')), name);
  await tester.pump();
  await tester.tap(find.byKey(const Key('list-name-submit')));
  await settle(tester);
  await letSnackBarsExpire(tester);
}

void main() {
  late TestHarness harness;

  setUp(() {
    harness = TestHarness();
    harness.gateway.seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
  });
  tearDown(() => harness.dispose());

  testWidgets('the schedule says there is one list until another is made', (tester) async {
    useTallSurface(tester);
    await _openSchedule(tester, harness);

    expect(find.text('Blocked lists'), findsOneWidget);
    expect(find.text('Block different things at different times'), findsOneWidget);
  });

  testWidgets('the main list is always there, with who uses it', (tester) async {
    useTallSurface(tester);
    await _openLists(tester, harness);

    expect(find.text('Main list'), findsOneWidget);
    expect(find.text('3 apps, 1 category'), findsOneWidget);
    expect(find.text('Used by Office hours and Sleep.'), findsOneWidget);
    expect(find.textContaining('No other lists yet'), findsOneWidget);
    // The main list can be changed but neither renamed nor deleted.
    expect(find.byKey(const Key('choose-list-0')), findsOneWidget);
    expect(find.byKey(const Key('rename-list-0')), findsNothing);
    expect(find.byKey(const Key('delete-list-0')), findsNothing);
  });

  testWidgets('a list can be created, filled, renamed and deleted', (tester) async {
    useTallSurface(tester);
    await _openLists(tester, harness);

    // Create.
    await tester.tap(find.byKey(const Key('add-list')));
    await settle(tester);
    expect(find.text('New blocked list'), findsOneWidget);
    await _submitName(tester, 'Social');

    expect(find.text('Social'), findsOneWidget);
    expect(find.text('Nothing selected'), findsOneWidget);
    expect(find.text('No schedule uses this list.'), findsOneWidget);
    expect((await harness.gateway.getPolicy()).selectionLists, const [
      SelectionList(slot: 1, name: 'Social'),
    ]);

    // Fill, in Apple's picker.
    harness.gateway.nextPickerSelection = const SelectionSummary(
      applicationCount: 2,
      categoryCount: 0,
      webDomainCount: 1,
    );
    await tester.tap(find.byKey(const Key('choose-list-1')));
    await settle(tester);
    await letSnackBarsExpire(tester);

    expect(find.text('2 apps, 1 website'), findsOneWidget);
    expect(find.text('3 apps, 1 category'), findsOneWidget, reason: 'the main list is untouched');

    // Rename.
    await tester.tap(find.byKey(const Key('rename-list-1')));
    await settle(tester);
    expect(find.text('Rename list'), findsOneWidget);
    await _submitName(tester, 'Evenings');

    expect(find.text('Evenings'), findsOneWidget);
    expect(find.text('Social'), findsNothing);
    expect((await harness.gateway.getPolicy()).selectionLists.single.itemCount, 3);

    // Delete, after being asked.
    await tester.tap(find.byKey(const Key('delete-list-1')));
    await settle(tester);
    expect(find.text('Delete “Evenings”?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('confirm-delete-list')));
    await settle(tester);
    await letSnackBarsExpire(tester);

    expect(find.text('Evenings'), findsNothing);
    expect((await harness.gateway.getPolicy()).selectionLists, isEmpty);
  });

  testWidgets('backing out of the delete question keeps the list', (tester) async {
    useTallSurface(tester);
    harness.gateway.seedActivePolicy(
      schedules: const [Fixtures.office, Fixtures.sleep],
      lists: const [Fixtures.social],
    );
    await _openLists(tester, harness);

    await tester.tap(find.byKey(const Key('delete-list-1')));
    await settle(tester);
    await tester.tap(find.text('Keep it'));
    await settle(tester);

    expect(find.text('Social'), findsOneWidget);
    expect((await harness.gateway.getPolicy()).selectionLists, hasLength(1));
  });

  testWidgets('a name that is taken is refused while it is being typed', (tester) async {
    useTallSurface(tester);
    harness.gateway.seedActivePolicy(
      schedules: const [Fixtures.office, Fixtures.sleep],
      lists: const [Fixtures.social],
    );
    await _openLists(tester, harness);

    await tester.tap(find.byKey(const Key('add-list')));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('list-name-field')), ' social ');
    await tester.pump();

    expect(find.text('Another list already has that name.'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('list-name-submit'))).onPressed,
      isNull,
    );

    await tester.enterText(find.byKey(const Key('list-name-field')), '   ');
    await tester.pump();
    expect(find.text('Give the list a name.'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect((await harness.gateway.getPolicy()).selectionLists, hasLength(1));
  });

  testWidgets('a list that a schedule uses cannot be deleted', (tester) async {
    useTallSurface(tester);
    harness.gateway.seedActivePolicy(
      schedules: const [Fixtures.office, Fixtures.evening],
      lists: const [Fixtures.social],
    );
    await _openLists(tester, harness);

    expect(find.text('Used by Evening.'), findsOneWidget);
    expect(tester.widget<TextButton>(find.byKey(const Key('delete-list-1'))).onPressed, isNull);
    expect(find.textContaining('move its schedules to another list first'), findsOneWidget);
  });

  testWidgets('an empty list that a schedule uses is flagged where it can be filled', (
    tester,
  ) async {
    useTallSurface(tester);
    harness.gateway.seedActivePolicy(
      schedules: const [Fixtures.office, Fixtures.evening],
      lists: const [SelectionList(slot: 1, name: 'Social')],
    );
    await _openLists(tester, harness);

    expect(
      find.text('Nothing is chosen, so the schedules that use this list block nothing.'),
      findsOneWidget,
    );
    expect(find.text('Choose what it blocks'), findsOneWidget);
  });

  testWidgets('taking something off a list in use waits, and the list says so', (tester) async {
    useTallSurface(tester);
    harness.gateway.seedActivePolicy(
      schedules: const [Fixtures.office, Fixtures.evening],
      lists: const [Fixtures.social],
    );
    await _openLists(tester, harness);

    harness.gateway.nextPickerSelection = const SelectionSummary(
      applicationCount: 1,
      categoryCount: 0,
      webDomainCount: 0,
    );
    await tester.tap(find.byKey(const Key('choose-list-1')));
    await settle(tester);

    expect(find.text('Removals will wait'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await settle(tester);

    expect(find.text('Change pending'), findsOneWidget);
    expect(find.text('2 apps'), findsOneWidget, reason: 'nothing has been removed yet');
    expect((await harness.gateway.getPolicy()).pendingChanges.single.targetKey, 'selection:1');
  });

  testWidgets('a schedule can be given a list of its own', (tester) async {
    useTallSurface(tester);
    harness.gateway.seedActivePolicy(
      schedules: const [Fixtures.office, Fixtures.sleep],
      lists: const [Fixtures.social],
    );
    await _openSchedule(tester, harness);
    expect(find.text('1 list besides the main one'), findsOneWidget);

    await tester.tap(find.byTooltip('Add a schedule'));
    await settle(tester);
    expect(find.text('BLOCKS'), findsOneWidget);
    await tester.tap(find.byKey(const Key('list-choice-1')));
    await settle(tester);
    await tester.tap(find.text('Save'));
    await settle(tester);
    await letSnackBarsExpire(tester);

    final added = (await harness.gateway.getPolicy()).schedules.last;
    expect(added.name, 'Focus');
    expect(added.selectionSlot, 1);
    // Back on the schedule, which says what the new schedule blocks.
    expect(find.text('Blocks “Social”'), findsOneWidget);
  });

  testWidgets('with only the main list, the editor does not ask which list', (tester) async {
    useTallSurface(tester);
    await _openSchedule(tester, harness);

    await tester.tap(find.byTooltip('Add a schedule'));
    await settle(tester);

    expect(find.text('New schedule'), findsOneWidget);
    expect(find.text('BLOCKS'), findsNothing);
    expect(find.byKey(const Key('list-choice-0')), findsNothing);
  });

  testWidgets('choosing an empty list for a schedule is pointed out before saving', (
    tester,
  ) async {
    useTallSurface(tester);
    harness.gateway.seedActivePolicy(
      schedules: const [Fixtures.office, Fixtures.sleep],
      lists: const [SelectionList(slot: 1, name: 'Social')],
    );
    await _openSchedule(tester, harness);
    await tester.tap(find.byTooltip('Add a schedule'));
    await settle(tester);

    expect(find.byKey(const Key('list-empty-notice')), findsNothing);
    await tester.tap(find.byKey(const Key('list-choice-1')));
    await settle(tester);

    expect(find.byKey(const Key('list-empty-notice')), findsOneWidget);
  });
}
