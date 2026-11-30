import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/core/theme/app_theme.dart';
import 'package:scrollvow/features/dashboard/domain/status_presentation.dart';
import 'package:scrollvow/features/dashboard/presentation/dashboard_screen.dart';
import 'package:scrollvow/features/schedules/domain/schedule_models.dart';
import 'package:scrollvow/features/schedules/presentation/weekly_timeline.dart';
import 'package:scrollvow/shared/widgets/schedule_inputs.dart';
import 'package:scrollvow/shared/widgets/sv_logo.dart';
import 'package:scrollvow/shared/widgets/sv_widgets.dart';

import '../support/fixtures.dart';
import '../support/test_app.dart';

/// Scrolls the screen's list until [finder] is on stage. Rows that are
/// scrolled out of view are skipped by finders.
Future<void> _bringIntoView(WidgetTester tester, Finder finder) async {
  final list = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable));
  await tester.scrollUntilVisible(finder, 200, scrollable: list.first);
  await settle(tester);
}

double _luminance(Color color) => color.computeLuminance();

double _contrast(Color a, Color b) {
  final lighter = _luminance(a) > _luminance(b) ? _luminance(a) : _luminance(b);
  final darker = _luminance(a) > _luminance(b) ? _luminance(b) : _luminance(a);
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  late TestHarness harness;

  setUp(() => harness = TestHarness());
  tearDown(() => harness.dispose());

  group('colour contrast (WCAG AA, 4.5:1)', () {
    void expectReadable(Color foreground, Color background, String what) {
      expect(_contrast(foreground, background), greaterThanOrEqualTo(4.5), reason: what);
    }

    for (final (name, theme) in [('dark', AppTheme.dark()), ('light', AppTheme.light())]) {
      test('$name theme text is readable on its surfaces', () {
        final scheme = theme.colorScheme;
        final status = theme.extension<SvStatusColors>()!;
        for (final surface in [scheme.surface, scheme.surfaceContainer]) {
          expectReadable(scheme.onSurface, surface, '$name: primary text');
          expectReadable(scheme.onSurfaceVariant, surface, '$name: secondary text');
          expectReadable(scheme.primary, surface, '$name: accent text');
          expectReadable(status.protected, surface, '$name: protected status');
          expectReadable(status.attention, surface, '$name: attention status');
          expectReadable(status.problem, surface, '$name: problem status');
        }
        expectReadable(scheme.onPrimary, scheme.primary, '$name: label on a filled button');
      });
    }
  });

  group('screen reader', () {
    testWidgets('the status block is announced as one sentence', (tester) async {
      final handle = tester.ensureSemantics();
      await harness.pumpWidget(
        tester,
        const StatusHero(
          presentation: StatusPresentation(
            tone: StatusTone.active,
            title: 'Active',
            detail: 'Office hours until 5:00 PM.',
          ),
        ),
      );

      expect(find.bySemanticsLabel('Active. Office hours until 5:00 PM.'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('each day of the preview is read out as one description', (tester) async {
      useTallSurface(tester);
      final handle = tester.ensureSemantics();
      harness.gateway.seedActivePolicy(schedules: const [Fixtures.office]);
      await harness.pumpApp(tester);
      await tester.tap(find.text('Schedule'));
      await settle(tester);
      await tester.tap(find.byKey(const Key('preview-link')));
      await settle(tester);

      // The bar is a picture; the words carry everything it shows.
      // The card merges everything inside it into one node, so what a screen
      // reader is given is the merged data, not the node's own (empty) label.
      String spoken(String key) =>
          tester.getSemantics(find.byKey(Key(key))).getSemanticsData().label;

      final today = spoken('simulation-day-0');
      expect(today, contains('Today'));
      expect(today, contains('8 h scheduled'));
      expect(today, contains('9:00 AM – 5:00 PM'));
      expect(today, contains('Office hours'));
      final saturday = spoken('simulation-day-5');
      expect(saturday, contains('Saturday 7 Mar'));
      expect(saturday, contains('Nothing scheduled'));
      handle.dispose();
    });

    testWidgets('the logo has a name', (tester) async {
      final handle = tester.ensureSemantics();
      await harness.pumpWidget(tester, const SvLogo());
      expect(find.bySemanticsLabel('ScrollVow'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('each day of the timeline is described in words', (tester) async {
      final handle = tester.ensureSemantics();
      await harness.pumpWidget(tester, const WeeklyTimeline(schedules: [Fixtures.office]));

      expect(find.bySemanticsLabel('Monday, 8 h protected: 9:00 AM to 5:00 PM'), findsOneWidget);
      expect(find.bySemanticsLabel('Saturday, no protected time'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('weekday toggles are labelled buttons that report selection', (tester) async {
      final handle = tester.ensureSemantics();
      var mask = Weekdays.workdays;
      await harness.pumpWidget(
        tester,
        StatefulBuilder(
          builder: (context, setState) =>
              WeekdaySelector(mask: mask, onChanged: (value) => setState(() => mask = value)),
        ),
      );

      expect(
        tester.getSemantics(find.bySemanticsLabel('Monday')),
        isSemantics(label: 'Monday', isButton: true, isSelected: true, hasTapAction: true),
      );
      expect(
        tester.getSemantics(find.bySemanticsLabel('Saturday')),
        isSemantics(label: 'Saturday', isButton: true, isSelected: false, hasTapAction: true),
      );

      await tester.tap(find.byKey(const Key('weekday-5')));
      await settle(tester);
      expect(mask, Weekdays.workdays | (1 << 5));
      handle.dispose();
    });

    testWidgets('a time field reads out its label and value', (tester) async {
      final handle = tester.ensureSemantics();
      await harness.pumpWidget(
        tester,
        TimeField(label: 'Bedtime', minute: 1380, onChanged: (_) {}),
      );
      expect(
        tester.getSemantics(find.bySemanticsLabel('Bedtime, 11:00 PM')),
        isSemantics(isButton: true, hasTapAction: true),
      );
      handle.dispose();
    });
  });

  group('touch targets', () {
    testWidgets('weekday toggles are at least 44 points square', (tester) async {
      await harness.pumpWidget(
        tester,
        Padding(
          padding: const EdgeInsets.all(SvSpacing.md),
          child: WeekdaySelector(mask: Weekdays.all, onChanged: (_) {}),
        ),
      );
      for (var index = 0; index < 7; index++) {
        final size = tester.getSize(find.byKey(Key('weekday-$index')));
        expect(
          size.width,
          greaterThanOrEqualTo(SvSpacing.minTouchTarget),
          reason: 'day $index width',
        );
        expect(
          size.height,
          greaterThanOrEqualTo(SvSpacing.minTouchTarget),
          reason: 'day $index height',
        );
      }
    });

    testWidgets('weekday toggles keep their size on a narrow screen by wrapping', (tester) async {
      tester.view.physicalSize = const Size(640, 1136);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await harness.pumpWidget(
        tester,
        Padding(
          padding: const EdgeInsets.all(SvSpacing.lg),
          child: WeekdaySelector(mask: Weekdays.all, onChanged: (_) {}),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byKey(const Key('weekday-6'))).width, SvSpacing.minTouchTarget);
    });

    testWidgets('the dashboard meets the iOS tap target guideline', (tester) async {
      usePhoneSurface(tester);
      final handle = tester.ensureSemantics();
      harness.gateway.seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
      await harness.pumpApp(tester);

      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });

    testWidgets('protection health meets the iOS tap target guideline', (tester) async {
      usePhoneSurface(tester);
      final handle = tester.ensureSemantics();
      // Revoked access puts a finding with a button on the screen.
      harness.gateway
        ..seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep])
        ..authorization = const AuthorizationStatus(
          state: AuthorizationState.revoked,
          canRequest: true,
        );
      await harness.pumpApp(tester);
      await tester.tap(find.byKey(const Key('health-link')));
      await settle(tester);

      expect(find.text('Awaiting authorization'), findsOneWidget);
      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });

    testWidgets('blocked lists meet the iOS tap target guideline', (tester) async {
      useTallSurface(tester);
      final handle = tester.ensureSemantics();
      harness.gateway.seedActivePolicy(
        schedules: const [Fixtures.office, Fixtures.sleep],
        lists: const [Fixtures.social],
      );
      await harness.pumpApp(tester);
      await tester.tap(find.text('Schedule'));
      await settle(tester);
      await tester.tap(find.byKey(const Key('lists-link')));
      await settle(tester);

      expect(find.text('Social'), findsOneWidget);
      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });

    testWidgets('vows and a vow meet the iOS tap target guideline', (tester) async {
      useTallSurface(tester);
      final handle = tester.ensureSemantics();
      harness.gateway.seedActivePolicy(
        schedules: const [Fixtures.office, Fixtures.sleep, Fixtures.vowEvening],
        vows: const [Fixtures.evenings],
      );
      await harness.pumpApp(tester);
      await tester.tap(find.widgetWithText(NavigationDestination, 'Vows'));
      await settle(tester);

      expect(find.text('Reclaim my evenings'), findsOneWidget);
      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

      await tester.tap(find.byKey(const Key('vow-evenings')));
      await settle(tester);
      expect(find.text('Day 1 of 30'), findsOneWidget);
      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });
  });

  group('dynamic type', () {
    for (final scale in const [1.0, 1.3, 1.6]) {
      testWidgets('the welcome screen lays out at text scale $scale', (tester) async {
        usePhoneSurface(tester, textScale: scale);
        await harness.pumpApp(tester);
        expect(tester.takeException(), isNull);
        expect(find.text('Get started'), findsOneWidget);
      });

      testWidgets('the dashboard lays out at text scale $scale', (tester) async {
        usePhoneSurface(tester, textScale: scale);
        harness.gateway.seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
        await harness.pumpApp(tester);
        expect(tester.takeException(), isNull);
        expect(find.text('Active'), findsOneWidget);
      });

      testWidgets('protection health lays out at text scale $scale', (tester) async {
        usePhoneSurface(tester, textScale: scale);
        harness.gateway.seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
        await harness.pumpApp(tester);
        // At the largest size the status block fills the screen and the link
        // sits below it.
        await _bringIntoView(tester, find.byKey(const Key('health-link')));
        await tester.tap(find.byKey(const Key('health-link')));
        await settle(tester);
        expect(tester.takeException(), isNull);
        expect(find.text('Configured and active'), findsOneWidget);
      });

      testWidgets('the schedule, its preview and the lists lay out at text scale $scale', (
        tester,
      ) async {
        usePhoneSurface(tester, textScale: scale);
        harness.gateway.seedActivePolicy(
          schedules: const [Fixtures.office, Fixtures.evening],
          lists: const [Fixtures.social],
        );
        await harness.pumpApp(tester);
        await tester.tap(find.text('Schedule'));
        await settle(tester);
        expect(tester.takeException(), isNull);

        await _bringIntoView(tester, find.byKey(const Key('preview-link')));
        await tester.tap(find.byKey(const Key('preview-link')));
        await settle(tester);
        expect(tester.takeException(), isNull);
        expect(find.text('Expected, not observed'), findsOneWidget);

        // Back to the schedule, then on to the lists.
        await tester.tap(find.byTooltip('Back'));
        await settle(tester);
        await _bringIntoView(tester, find.byKey(const Key('lists-link')));
        await tester.tap(find.byKey(const Key('lists-link')));
        await settle(tester);
        await _bringIntoView(tester, find.text('Social'));
        expect(tester.takeException(), isNull);
        expect(find.text('Social'), findsOneWidget);
      });
    }
  });

  group('dynamic type for vows', () {
    for (final scale in const [1.0, 1.3, 1.6]) {
      testWidgets('vows, a vow and a new vow lay out at text scale $scale', (tester) async {
        usePhoneSurface(tester, textScale: scale);
        harness.gateway.seedActivePolicy(
          schedules: const [Fixtures.office, Fixtures.sleep, Fixtures.vowEvening],
          vows: const [Fixtures.evenings],
        );
        await harness.pumpApp(tester);
        await tester.tap(find.widgetWithText(NavigationDestination, 'Vows'));
        await settle(tester);
        expect(tester.takeException(), isNull);

        // The buttons are at the top of the list, so the editor first: the
        // list keeps its scroll position when it is returned to.
        await tester.tap(find.byKey(const Key('make-vow')));
        await settle(tester);
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('vow-name')), findsOneWidget);

        await tester.tap(find.byTooltip('Back'));
        await settle(tester);
        await _bringIntoView(tester, find.byKey(const Key('vow-evenings')));
        await tester.tap(find.byKey(const Key('vow-evenings')));
        await settle(tester);
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('vow-progress')), findsOneWidget);
      });
    }
  });

  group('reduced motion', () {
    testWidgets('animations collapse to zero when the system asks', (tester) async {
      late Duration normal;
      late Duration reduced;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              normal = svMotion(context);
              return MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: Builder(
                  builder: (inner) {
                    reduced = svMotion(inner);
                    return const SizedBox.shrink();
                  },
                ),
              );
            },
          ),
        ),
      );
      expect(normal, greaterThan(Duration.zero));
      expect(reduced, Duration.zero);
    });
  });

  group('light and dark', () {
    for (final (name, theme) in [('dark', AppTheme.dark()), ('light', AppTheme.light())]) {
      testWidgets('shared widgets build in the $name theme', (tester) async {
        await harness.pumpWidget(
          tester,
          const SingleChildScrollView(
            child: Column(
              children: [
                SvWordmark(),
                SvNotice(message: 'A notice', title: 'Title', tone: SvNoticeTone.caution),
                SvBullet(icon: SvIcons.lock, text: 'A bullet'),
                WeeklyTimeline(schedules: [Fixtures.office, Fixtures.sleep], highlightDay: 0),
              ],
            ),
          ),
          theme: theme,
        );
        expect(tester.takeException(), isNull);
        expect(Theme.of(tester.element(find.text('A notice'))).brightness, theme.brightness);
      });
    }
  });
}
