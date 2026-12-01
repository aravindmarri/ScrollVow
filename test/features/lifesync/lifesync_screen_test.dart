import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollvow/core/platform/protection_models.dart';

import '../../support/fixtures.dart';
import '../../support/test_app.dart';

// The calendar here is the simulated engine's. On an iPhone the same screen
// reads EventKit through the bridge.

const _monday = 20514;

final _interview = CalendarOccurrence(
  key: 'interview@1',
  calendarId: 'work',
  title: 'Interview',
  start: DateTime(2026, 3, 2, 11),
  end: DateTime(2026, 3, 2, 12),
);

void main() {
  late TestHarness harness;

  setUp(() {
    harness = TestHarness(now: DateTime(2026, 3, 2, 8));
    harness.gateway
      ..seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep])
      ..calendars = const [DeviceCalendar(id: 'work', title: 'Work', source: 'iCloud')]
      ..calendarEvents = [_interview];
  });
  tearDown(() => harness.dispose());

  Future<void> openCalendar(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(NavigationDestination, 'Schedule'));
    await settle(tester);
    await tester.ensureVisible(find.byKey(const Key('lifesync-link')));
    await tester.tap(find.byKey(const Key('lifesync-link')));
    await settle(tester);
  }

  testWidgets('nothing is read until access is allowed and a calendar is chosen', (tester) async {
    useTallSurface(tester);
    await harness.pumpApp(tester);
    await openCalendar(tester);

    expect(find.byKey(const Key('calendar-access')), findsOneWidget);
    expect(find.text('Interview'), findsNothing);
    await tester.tap(find.text('Allow calendar access'));
    await settle(tester);

    expect(find.text('Choose at least one calendar above.'), findsOneWidget);
    expect(find.text('Interview'), findsNothing);
    await tester.tap(find.byKey(const Key('calendar-work')));
    await settle(tester);

    expect(find.text('Interview'), findsOneWidget);
    expect(find.text('Not protected'), findsOneWidget);
    expect((await harness.gateway.getPolicy()).vows, isEmpty, reason: 'nothing changes by itself');
  });

  testWidgets('protecting a day makes a Focus vow; a deleted event leaves it in place', (
    tester,
  ) async {
    useTallSurface(tester);
    harness.gateway.calendarAccess = CalendarAccess.fullAccess;
    await harness.pumpApp(tester);
    await openCalendar(tester);
    await tester.tap(find.byKey(const Key('calendar-work')));
    await settle(tester);

    expect(find.textContaining('Protection asked for: 10:50 AM – 12:10 PM'), findsOneWidget);
    await tester.tap(find.byKey(const Key('lifesync-act-$_monday')));
    await settle(tester);

    var policy = await harness.gateway.getPolicy();
    final vow = policy.vows.single;
    expect(vow.id, 'lifesync-$_monday');
    expect(vow.committedOn, _monday);
    final window = policy.schedulesOf(vow.id).single.windows.single;
    expect((window.startMinute, window.endMinute), (650, 730));
    expect(find.text('Set up as planned'), findsOneWidget);

    // The interview is cancelled in the calendar.
    harness.gateway.calendarEvents = const [];
    await tester.tap(find.byTooltip('Back'));
    await settle(tester);
    await tester.tap(find.byKey(const Key('lifesync-link')));
    await settle(tester);

    expect(find.text('Calendar changed'), findsOneWidget);
    policy = await harness.gateway.getPolicy();
    expect(policy.vows.single.id, 'lifesync-$_monday', reason: 'still protected');

    await tester.tap(find.byKey(const Key('lifesync-act-$_monday')));
    await settle(tester);
    expect(find.text('This change will wait'), findsOneWidget);
    await tester.tap(find.text('Schedule the change'));
    await settle(tester);

    expect(find.text('Change waiting'), findsOneWidget);
    expect((await harness.gateway.getPolicy()).vows, hasLength(1));
    await letSnackBarsExpire(tester);
  });

  testWidgets('without access it says how to turn it on, and keeps what exists', (tester) async {
    useTallSurface(tester);
    harness.gateway.calendarAccess = CalendarAccess.denied;
    await harness.pumpApp(tester);
    await openCalendar(tester);

    expect(find.textContaining('LifeSync cannot read your calendars'), findsOneWidget);
    expect(find.text('Open Settings'), findsOneWidget);
    expect(find.text('Interview'), findsNothing);
  });
}
