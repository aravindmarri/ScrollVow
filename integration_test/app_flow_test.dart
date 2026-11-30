import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollvow/app/app.dart';
import 'package:scrollvow/app/providers.dart';
import 'package:scrollvow/core/database/app_database.dart';
import 'package:scrollvow/core/platform/fake_protection_gateway.dart';
import 'package:scrollvow/core/platform/protection_models.dart';

// An end-to-end pass through the Flutter layer on a simulator or device:
//
//     flutter test integration_test
//
// It runs against the in-memory gateway, so it exercises navigation, state
// and the database - NOT blocking. Whether iOS actually shields an app can
// only be established on a physical iPhone with the Family Controls
// entitlement; those checks are the manual acceptance tests in
// docs/acceptance-tests.md.

const _environment = EnvironmentInfo(
  osVersion: 'integration-test',
  appVersion: '0.1.0',
  buildNumber: '1',
  isSimulator: true,
  appGroupAvailable: true,
  protectedDataDirectory: '',
  diagnosticsEnabled: false,
  reminderMinutes: 0,
  notificationsAuthorized: true,
  aiEnabled: false,
);

Future<void> _settle(WidgetTester tester) async {
  for (var frame = 0; frame < 15; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Waits for any snack bar to time out and leave. Under the live binding an
/// animation only advances on pumped frames, so one long pump is not enough,
/// and a snack bar that is still on screen swallows taps on what is under it.
Future<void> _waitForSnackBars(WidgetTester tester) async {
  for (var frame = 0; frame < 100 && find.byType(SnackBar).evaluate().isNotEmpty; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await _settle(tester);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('onboarding to an activated dashboard, then every tab', (tester) async {
    final gateway = FakeProtectionGateway();
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);

    await tester.pumpWidget(
      ProviderScope(
        retry: (retryCount, error) => null,
        overrides: [
          gatewayProvider.overrideWithValue(gateway),
          databaseProvider.overrideWithValue(database),
          environmentProvider.overrideWithValue(_environment),
        ],
        child: const ScrollVowApp(),
      ),
    );
    await _settle(tester);

    expect(find.text('Get started'), findsOneWidget);
    await _tap(tester, 'onboarding-primary'); // privacy
    await _tap(tester, 'onboarding-primary'); // Screen Time access
    await _tap(tester, 'authorize-button');
    await _tap(tester, 'onboarding-primary'); // office hours
    await _tap(tester, 'onboarding-primary'); // sleeping hours
    await _tap(tester, 'onboarding-primary'); // what to block
    await _tap(tester, 'choose-apps-button');
    await _waitForSnackBars(tester);
    await _tap(tester, 'onboarding-primary'); // strict mode
    await _tap(tester, 'onboarding-primary'); // review
    await _tap(tester, 'confirm-activation');
    await _tap(tester, 'onboarding-primary'); // activate

    expect((await gateway.getPolicy()).isActivated, isTrue);
    expect(find.byType(NavigationBar), findsOneWidget);
    // The simulated engine never looks like real protection.
    expect(find.textContaining('Nothing is being blocked'), findsOneWidget);

    for (final tab in const ['Schedule', 'Vows', 'Insights', 'Settings', 'Home']) {
      await tester.tap(find.widgetWithText(NavigationDestination, tab));
      await _settle(tester);
      expect(tester.takeException(), isNull, reason: 'the $tab tab threw');
    }
  });
}
