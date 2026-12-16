import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/features/schedules/domain/schedule_models.dart';

import '../support/test_app.dart';

const _primary = Key('onboarding-primary');

bool _primaryEnabled(WidgetTester tester) =>
    tester.widget<FilledButton>(find.byKey(_primary)).onPressed != null;

Future<void> _next(WidgetTester tester) async {
  await tester.tap(find.byKey(_primary));
  await settle(tester);
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await settle(tester);
}

/// Walks from the welcome screen to the Screen Time step.
Future<void> _toAuthorization(WidgetTester tester) async {
  await _next(tester); // welcome -> privacy
  await _next(tester); // privacy -> authorization
}

void main() {
  late TestHarness harness;

  setUp(() => harness = TestHarness());
  tearDown(() => harness.dispose());

  testWidgets('a new install starts at the welcome screen', (tester) async {
    usePhoneSurface(tester);
    await harness.pumpApp(tester);

    expect(find.text('Keep the promise you made to yourself.'), findsOneWidget);
    expect(find.text('Get started'), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
  });

  testWidgets('the privacy screen states what stays on the device', (tester) async {
    usePhoneSurface(tester);
    await harness.pumpApp(tester);
    await _next(tester);

    expect(find.text('Private by design'), findsOneWidget);
    expect(find.text('Everything is processed locally'), findsOneWidget);
    expect(find.text('No account'), findsOneWidget);
    expect(find.text('Apple Intelligence is optional'), findsOneWidget);
  });

  testWidgets('cannot continue past Screen Time access until it is granted', (tester) async {
    usePhoneSurface(tester);
    await harness.pumpApp(tester);
    await _toAuthorization(tester);

    expect(find.text('Not granted yet'), findsOneWidget);
    expect(_primaryEnabled(tester), isFalse);

    await _tapKey(tester, 'authorize-button');

    expect(find.text('Screen Time access granted'), findsOneWidget);
    expect(_primaryEnabled(tester), isTrue);
  });

  testWidgets('a declined request keeps the flow blocked and explains why', (tester) async {
    usePhoneSurface(tester);
    harness.gateway.authorizationAfterRequest = const AuthorizationStatus(
      state: AuthorizationState.denied,
      canRequest: true,
      detail: 'The request was cancelled.',
    );
    await harness.pumpApp(tester);
    await _toAuthorization(tester);

    await _tapKey(tester, 'authorize-button');

    expect(find.text('Access was not granted'), findsOneWidget);
    expect(find.text('The request was cancelled.'), findsOneWidget);
    expect(_primaryEnabled(tester), isFalse);
    // The user can try again.
    expect(find.byKey(const Key('authorize-button')), findsOneWidget);
  });

  testWidgets('a build without the entitlement says so and offers no retry', (tester) async {
    usePhoneSurface(tester);
    harness.gateway.authorization = const AuthorizationStatus(
      state: AuthorizationState.missingEntitlement,
      canRequest: false,
      detail: 'This build was signed without the Family Controls entitlement.',
    );
    await harness.pumpApp(tester);
    await _toAuthorization(tester);

    expect(find.text('This build cannot use Screen Time'), findsOneWidget);
    expect(find.byKey(const Key('authorize-button')), findsNothing);
    expect(_primaryEnabled(tester), isFalse);
  });

  testWidgets('cannot continue past app selection with nothing selected', (tester) async {
    usePhoneSurface(tester);
    await harness.pumpApp(tester);
    await _toAuthorization(tester);
    await _tapKey(tester, 'authorize-button');
    await _next(tester); // -> office hours
    expect(find.text('When do you work?'), findsOneWidget);
    await _next(tester); // -> sleep
    expect(find.text('When do you sleep?'), findsOneWidget);
    await _next(tester); // -> selection
    expect(find.text('What pulls you away?'), findsOneWidget);

    expect(find.text('Nothing selected'), findsOneWidget);
    expect(_primaryEnabled(tester), isFalse);

    await _tapKey(tester, 'choose-apps-button');
    await letSnackBarsExpire(tester);

    expect(find.text('3 apps, 1 category'), findsOneWidget);
    expect(_primaryEnabled(tester), isTrue);
  });

  testWidgets('choosing apps does not put a snack bar over Continue', (tester) async {
    // Found on the iOS simulator: the confirmation used to cover the button
    // for four seconds, so the next tap landed on the snack bar instead.
    usePhoneSurface(tester);
    await harness.pumpApp(tester);
    await _toAuthorization(tester);
    await _tapKey(tester, 'authorize-button');
    await _next(tester); // -> office hours
    await _next(tester); // -> sleep
    await _next(tester); // -> selection

    await _tapKey(tester, 'choose-apps-button');

    expect(find.byType(SnackBar), findsNothing);
    expect(find.text('3 apps, 1 category'), findsOneWidget);
    await _next(tester); // straight on, with no waiting
    expect(find.text('Use strict mode'), findsOneWidget);
  });

  testWidgets('the full flow activates protection only after explicit confirmation', (
    tester,
  ) async {
    usePhoneSurface(tester);
    await harness.pumpApp(tester);
    await _toAuthorization(tester);
    await _tapKey(tester, 'authorize-button');
    await _next(tester); // office
    await _next(tester); // sleep
    await _next(tester); // selection
    await _tapKey(tester, 'choose-apps-button');
    await letSnackBarsExpire(tester);
    await _next(tester); // strict mode
    expect(find.text('Use strict mode'), findsOneWidget);
    expect(find.textContaining('no Ignore Limit'), findsOneWidget);
    await _next(tester); // review

    expect(find.text('Review your vow'), findsOneWidget);
    expect(find.text('Activate protection'), findsOneWidget);
    expect(_primaryEnabled(tester), isFalse, reason: 'the confirmation has not been ticked');
    expect((await harness.gateway.getPolicy()).isActivated, isFalse);

    await _tapKey(tester, 'confirm-activation');
    expect(_primaryEnabled(tester), isTrue);
    expect(
      (await harness.gateway.getPolicy()).isActivated,
      isFalse,
      reason: 'ticking is not activating',
    );

    await _next(tester);

    final policy = await harness.gateway.getPolicy();
    expect(policy.isActivated, isTrue);
    expect(policy.strictMode, isTrue);
    expect(policy.schedules.map((schedule) => schedule.kind), [
      ScheduleKind.office,
      ScheduleKind.sleep,
    ]);
    // Onboarding is left for the tabbed app, on the Home tab.
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('Active'), findsOneWidget);
  });

  testWidgets('a reason written at the review goes on the shield once activated', (tester) async {
    usePhoneSurface(tester);
    await harness.pumpApp(tester);
    await _toAuthorization(tester);
    await _tapKey(tester, 'authorize-button');
    await _next(tester); // office
    await _next(tester); // sleep
    await _next(tester); // selection
    await _tapKey(tester, 'choose-apps-button');
    await letSnackBarsExpire(tester);
    await _next(tester); // strict mode
    await _next(tester); // review

    final field = find.byKey(const Key('first-reason'));
    await tester.ensureVisible(field);
    await tester.enterText(field, 'More evenings with the kids');
    await settle(tester);
    expect(
      harness.gateway.approvedShieldMessages,
      isEmpty,
      reason: 'nothing is kept before activation',
    );

    await _tapKey(tester, 'confirm-activation');
    await _next(tester);

    expect((await harness.gateway.getPolicy()).isActivated, isTrue);
    expect(harness.gateway.approvedShieldMessages.map((message) => message.text), [
      'More evenings with the kids',
    ]);
  });

  testWidgets('back returns to the previous step without losing answers', (tester) async {
    usePhoneSurface(tester);
    await harness.pumpApp(tester);
    await _toAuthorization(tester);
    await _tapKey(tester, 'authorize-button');
    await _next(tester); // office

    await tester.tap(find.byTooltip('Back'));
    await settle(tester);

    expect(find.text('Screen Time access granted'), findsOneWidget);
    expect(_primaryEnabled(tester), isTrue);
  });

  testWidgets('an already activated install skips onboarding', (tester) async {
    usePhoneSurface(tester);
    harness.gateway.seedActivePolicy(
      schedules: const [
        FocusSchedule(
          id: 'office',
          name: 'Office hours',
          kind: ScheduleKind.office,
          isEnabled: true,
          windows: [
            ScheduleWindow(weekdayMask: Weekdays.workdays, startMinute: 540, endMinute: 1020),
          ],
        ),
      ],
    );
    await harness.pumpApp(tester);

    expect(find.text('Get started'), findsNothing);
    expect(find.byType(NavigationBar), findsOneWidget);
  });
}
