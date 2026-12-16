import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollvow/app/routes.dart';

import '../support/fixtures.dart';
import '../support/test_app.dart';

// The Phase 5 accessibility review: every screen added since the first
// review (Phases 3 to 5) is held to the same rules as the earlier ones.
// Tap targets of at least 44 points, a label on everything that can be
// tapped, and a layout that survives the largest text sizes people use.

const _screens = <(String, String)>[
  ('Home with today', Routes.home),
  ('Instead of scrolling', Routes.reset),
  ('Daily limits', Routes.dailyLimits),
  ('Calendar', Routes.calendar),
  ('Focus session', Routes.focusSession),
  ('Plan tomorrow', Routes.planTomorrow),
  ('Week in review', Routes.weekReview),
  ('Ready-made routines', Routes.routineIdeas),
  ('Step up gradually', '/schedule/stepup/office'),
  ('Settings', Routes.settings),
  ('VowKeys', Routes.vowKeys),
  ('Approval history', Routes.approvals),
  ('Shortcuts and Siri', Routes.shortcuts),
];

void _useTallSurface(WidgetTester tester, {double textScale = 1}) {
  tester.view.physicalSize = const Size(1170, 9000);
  tester.view.devicePixelRatio = 3;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(() {
    tester.view.reset();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
}

Future<void> _open(WidgetTester tester, String route) async {
  GoRouter.of(tester.element(find.byType(Scaffold).first)).go(route);
  await settle(tester);
}

void main() {
  late TestHarness harness;

  setUp(() {
    harness = TestHarness();
    harness.gateway.seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
  });
  tearDown(() => harness.dispose());

  group('touch targets and labels', () {
    for (final (name, route) in _screens) {
      testWidgets('$name meets the iOS tap target and label guidelines', (tester) async {
        _useTallSurface(tester);
        final handle = tester.ensureSemantics();
        await harness.pumpApp(tester);
        await _open(tester, route);

        expect(tester.takeException(), isNull);
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        handle.dispose();
      });
    }
  });

  group('dynamic type', () {
    for (final scale in const [1.3, 2.0]) {
      for (final (name, route) in _screens) {
        testWidgets('$name lays out at text scale $scale', (tester) async {
          _useTallSurface(tester, textScale: scale);
          await harness.pumpApp(tester);
          await _open(tester, route);
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  testWidgets('the day strip on Home is read out as a sentence', (tester) async {
    _useTallSurface(tester);
    final handle = tester.ensureSemantics();
    await harness.pumpApp(tester);

    expect(find.bySemanticsLabel(RegExp(r'^(Protected now|Free until|Nothing)')), findsOneWidget);
    handle.dispose();
  });
}
