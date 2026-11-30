import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollvow/app/app.dart';
import 'package:scrollvow/app/providers.dart';
import 'package:scrollvow/core/database/app_database.dart';
import 'package:scrollvow/core/platform/fake_protection_gateway.dart';
import 'package:scrollvow/core/theme/app_theme.dart';
import 'package:scrollvow/core/utilities/clock.dart';

import 'fixtures.dart';

/// Everything a test needs to run the app (or part of it) against the
/// in-memory gateway and an in-memory database.
class TestHarness {
  TestHarness({DateTime? now, FakeProtectionGateway? gateway})
    : clock = ManualClock(now ?? Fixtures.mondayMorning),
      database = AppDatabase(NativeDatabase.memory()) {
    this.gateway = gateway ?? FakeProtectionGateway(now: clock.now);
  }

  final ManualClock clock;
  final AppDatabase database;
  late final FakeProtectionGateway gateway;

  /// Declared as an initialised field so its type is inferred, which keeps
  /// this file independent of where Riverpod exports its `Override` type.
  late final overrides = [
    gatewayProvider.overrideWithValue(gateway),
    databaseProvider.overrideWithValue(database),
    environmentProvider.overrideWithValue(Fixtures.environment),
    clockProvider.overrideWithValue(clock),
  ];

  /// A container for testing providers without widgets.
  ProviderContainer container() {
    final container = ProviderContainer(overrides: overrides, retry: (retryCount, error) => null);
    addTearDown(container.dispose);
    return container;
  }

  /// Pumps the whole app.
  Future<void> pumpApp(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        retry: (retryCount, error) => null,
        overrides: overrides,
        child: const ScrollVowApp(),
      ),
    );
    await settle(tester);
  }

  /// Pumps a single widget inside the app's theme and providers.
  Future<void> pumpWidget(WidgetTester tester, Widget child, {ThemeData? theme}) async {
    await tester.pumpWidget(
      ProviderScope(
        retry: (retryCount, error) => null,
        overrides: overrides,
        child: MaterialApp(
          theme: theme ?? AppTheme.dark(),
          home: Scaffold(body: child),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> dispose() => database.close();
}

/// Lets futures complete and transitions finish.
///
/// `pumpAndSettle` is avoided on purpose: a progress indicator that is still
/// (legitimately) on screen would keep it waiting until it times out.
Future<void> settle(WidgetTester tester, {int frames = 12}) async {
  for (var frame = 0; frame < frames; frame++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

/// Lets any snack bar run its course. A snack bar holds a timer for several
/// seconds, and a test that ends while it is pending is reported as failed.
Future<void> letSnackBarsExpire(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 6));
  await settle(tester);
}

/// A phone-wide surface tall enough for a long screen to be on stage all at
/// once.
///
/// Finders skip list rows that are scrolled out of view, so a test that looks
/// at a whole screen either scrolls to each row or uses this.
void useTallSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(1170, 9000);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

/// A tall phone-sized surface so long screens fit without scrolling surprises.
void usePhoneSurface(WidgetTester tester, {double textScale = 1}) {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(() {
    tester.view.reset();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
}
