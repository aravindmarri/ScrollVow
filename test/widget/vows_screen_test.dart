import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/features/schedules/presentation/schedule_screen.dart';

import '../support/fixtures.dart';
import '../support/test_app.dart';

Future<void> _openVows(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(NavigationDestination, 'Vows'));
  await settle(tester);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await settle(tester);
  await tester.tap(finder);
  await settle(tester);
}

void main() {
  late TestHarness harness;

  setUp(() => harness = TestHarness());
  tearDown(() => harness.dispose());

  testWidgets('with no vows the tab explains them and offers both ways in', (tester) async {
    useTallSurface(tester);
    harness.gateway.seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
    await harness.pumpApp(tester);
    await _openVows(tester);

    expect(find.text('Commit to a stretch of days'), findsOneWidget);
    expect(find.byKey(const Key('make-vow')), findsOneWidget);
    expect(find.byKey(const Key('focus-session')), findsOneWidget);
  });

  testWidgets('a vow is written as a draft, given a schedule and made', (tester) async {
    useTallSurface(tester);
    harness.gateway.seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
    await harness.pumpApp(tester);
    await _openVows(tester);

    await _tap(tester, find.byKey(const Key('make-vow')));
    await tester.enterText(find.byKey(const Key('vow-name')), 'Reclaim my evenings');
    await tester.enterText(find.byKey(const Key('vow-motivation')), 'More time with the family');
    await settle(tester);
    expect(find.text('2 Mar – 31 Mar'), findsOneWidget, reason: 'thirty days from today');
    await _tap(tester, find.byKey(const Key('save-vow')));

    // The vow's page, as a draft that cannot be made without a schedule.
    expect(find.text('Not made yet'), findsOneWidget);
    expect(find.text('More time with the family'), findsOneWidget);
    final make = find.byKey(const Key('make-this-vow'));
    expect(tester.widget<ButtonStyleButton>(make).onPressed, isNull);

    await _tap(tester, find.byKey(const Key('add-vow-schedule')));
    expect(find.textContaining('Part of the draft “Reclaim my evenings”'), findsOneWidget);
    await _tap(tester, find.text('Save'));

    // Back on the vow, with its schedule, and now it can be made.
    expect(find.text('Not made yet'), findsOneWidget);
    await _tap(tester, make);
    expect(find.text('Make “Reclaim my evenings”?'), findsOneWidget);
    await _tap(tester, find.text('Make the vow'));

    expect(find.text('Day 1 of 30'), findsOneWidget);
    final policy = await harness.gateway.getPolicy();
    final vow = policy.vows.single;
    expect(vow.committedOn, policy.today);
    expect(vow.motivation, 'More time with the family');
    expect(policy.stateOf(vow), VowState.active);
    expect(policy.schedulesOf(vow.id), hasLength(1));
    await letSnackBarsExpire(tester);
  });

  testWidgets('ending a made vow early waits for its delay and can be cancelled', (tester) async {
    useTallSurface(tester);
    harness.gateway.seedActivePolicy(
      schedules: const [Fixtures.office, Fixtures.sleep, Fixtures.vowEvening],
      vows: const [Fixtures.evenings],
    );
    await harness.pumpApp(tester);
    await _openVows(tester);

    expect(find.text('IN FORCE'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('vow-evenings')));
    expect(find.text('Day 1 of 30'), findsOneWidget);
    expect(find.text('Anything that weakens it waits 1 day first.'), findsOneWidget);

    await _tap(tester, find.byKey(const Key('end-vow')));
    // The dialog's action, not the button underneath it.
    await _tap(tester, find.widgetWithText(FilledButton, 'End early'));
    expect(find.text('This change will wait'), findsOneWidget);
    await _tap(tester, find.text('Schedule the change'));

    expect(find.text('Ending early'), findsOneWidget);
    // Waiting, and in the vow's history.
    expect(
      find.descendant(
        of: find.byType(PendingChangeCard),
        matching: find.text('End the vow “Reclaim my evenings” early'),
      ),
      findsOneWidget,
    );
    expect(find.text('Requested, waiting · 10:00 AM'), findsOneWidget);
    expect(find.byKey(const Key('end-vow')), findsNothing);

    await _tap(tester, find.text('Cancel request'));
    expect(find.text('In force'), findsOneWidget);
    expect(find.text('Cancelled · 10:00 AM'), findsOneWidget);
    expect((await harness.gateway.getPolicy()).pendingChanges, isEmpty);
    await letSnackBarsExpire(tester);
  });

  testWidgets('a draft can be deleted with its schedules', (tester) async {
    useTallSurface(tester);
    harness.gateway.seedActivePolicy(
      schedules: const [Fixtures.office, Fixtures.sleep, Fixtures.vowEvening],
      vows: [Fixtures.evenings.copyWith(committedOn: null)],
    );
    await harness.pumpApp(tester);
    await _openVows(tester);

    expect(find.text('DRAFTS'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('vow-evenings')));
    await _tap(tester, find.byKey(const Key('delete-vow')));
    await _tap(tester, find.text('Delete'));

    expect(find.text('Commit to a stretch of days'), findsOneWidget);
    final policy = await harness.gateway.getPolicy();
    expect(policy.vows, isEmpty);
    expect(policy.schedules, [Fixtures.office, Fixtures.sleep]);
    await letSnackBarsExpire(tester);
  });

  testWidgets('a focus session starts now and is a vow in force for today', (tester) async {
    useTallSurface(tester);
    harness.gateway.seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
    await harness.pumpApp(tester);
    await _openVows(tester);

    await _tap(tester, find.byKey(const Key('focus-session')));
    await _tap(tester, find.byKey(const Key('focus-25')));
    expect(find.text('Until 10:25 AM'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('start-focus')));

    expect(find.text('Day 1 of 1'), findsOneWidget);
    final policy = await harness.gateway.getPolicy();
    final session = policy.vows.single;
    expect(session.id, startsWith('focus-'));
    expect(session.mode, VowMode.focus);
    expect(session.cooldownMinutes, 60, reason: 'held to it by default');
    final window = policy.schedulesOf(session.id).single.windows.single;
    expect((window.startMinute, window.endMinute), (600, 625));
    final status = await harness.gateway.getProtectionStatus();
    expect(status.activeScheduleNames, contains('Focus session'));
    await letSnackBarsExpire(tester);
  });

  testWidgets('a vow schedule opened from the Schedule tab stays in its vow', (tester) async {
    useTallSurface(tester);
    harness.gateway.seedActivePolicy(
      schedules: const [Fixtures.office, Fixtures.sleep, Fixtures.vowEvening],
      vows: const [Fixtures.evenings],
    );
    await harness.pumpApp(tester);
    await tester.tap(find.widgetWithText(NavigationDestination, 'Schedule'));
    await settle(tester);

    expect(find.text('Part of the vow “Reclaim my evenings”'), findsOneWidget);
    await _tap(tester, find.text('Quiet evening'));
    expect(
      find.textContaining('Part of the vow “Reclaim my evenings”, on its days only'),
      findsOneWidget,
    );
    await _tap(tester, find.text('Save'));

    // Saved unchanged, back on the vow.
    expect(find.text('Day 1 of 30'), findsOneWidget);
    final policy = await harness.gateway.getPolicy();
    expect(policy.schedulesOf('evenings'), const [Fixtures.vowEvening]);
    await letSnackBarsExpire(tester);
  });

  testWidgets('a vow page holds its milestones, lines for the shield and a journal', (
    tester,
  ) async {
    useTallSurface(tester);
    final semantics = tester.ensureSemantics();
    harness.gateway.seedActivePolicy(
      schedules: const [Fixtures.office, Fixtures.sleep, Fixtures.vowEvening],
      vows: const [Fixtures.evenings],
    );
    await harness.pumpApp(tester);
    await _openVows(tester);
    await _tap(tester, find.byKey(const Key('vow-evenings')));

    expect(find.text('MILESTONES'), findsOneWidget);
    expect(find.bySemanticsLabel('Day 1, reached'), findsOneWidget);
    expect(find.bySemanticsLabel('Day 7, not yet'), findsOneWidget);

    // A line of the user's own, then their reason, both for this vow only.
    await tester.enterText(
      find.byKey(const Key('futureme-field')),
      'Tonight is for the people you love.',
    );
    await _tap(tester, find.byKey(const Key('futureme-add')));
    await _tap(tester, find.byKey(const Key('futureme-reason')));
    expect(harness.gateway.approvedShieldMessages, const [
      ShieldMessage('Tonight is for the people you love.', vowId: 'evenings'),
      ShieldMessage('More time with the family', vowId: 'evenings'),
    ]);
    expect(find.byKey(const Key('futureme-reason')), findsNothing, reason: 'already a line');

    await tester.enterText(find.byKey(const Key('journal-field')), 'Read to the kids instead.');
    await _tap(tester, find.byKey(const Key('journal-save')));
    expect(find.text('Read to the kids instead.'), findsOneWidget);
    await letSnackBarsExpire(tester);
    semantics.dispose();
  });
}
