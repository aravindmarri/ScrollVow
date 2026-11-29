import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollvow/core/platform/fake_protection_gateway.dart';
import 'package:scrollvow/core/platform/protection_gateway.dart';
import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/features/ai_assistant/presentation/assistant_screen.dart';
import 'package:scrollvow/features/insights/presentation/insights_controller.dart';
import 'package:scrollvow/features/insights/presentation/insights_screen.dart';
import 'package:scrollvow/features/protection/presentation/protection_controllers.dart';
import 'package:scrollvow/features/settings/presentation/preferences_controller.dart';

import '../../support/fixtures.dart';
import '../../support/test_app.dart';

// How the app behaves in each Apple Intelligence availability state.
//
// The promise under test: on-device AI is optional. Whatever the model's
// state - too old an iOS, unsupported hardware, switched off, still
// downloading, unreachable, or simply declining to answer - every screen
// keeps working from plain code, says why the extra is missing, and nothing
// the model returns is ever applied without the user accepting it.
//
// These tests run against the simulated gateway. Whether Apple's framework
// really reports these states on a device is acceptance tests 17 and 18.

const _available = AIAvailability(state: AIAvailabilityState.available);
const _scheduleQuestion = 'What does my current schedule look like?';
const _unreachable = BridgeFailure('channel-error', 'The native engine is not available.');

/// Puts the simulated engine in the state of a capable iPhone whose owner has
/// switched the feature on.
Future<void> _makeModelUsable(FakeProtectionGateway gateway) async {
  gateway.aiAvailability = _available;
  await gateway.setAIEnabled(enabled: true);
}

/// A gateway on which the model looks available but every question to it
/// fails in transit.
class _UnreachableModelGateway extends FakeProtectionGateway {
  _UnreachableModelGateway({super.now});

  @override
  Future<GeneratedText> askAssistant(String question, List<InsightFact> facts) async =>
      throw _unreachable;
}

/// The weekly summary once the policy and the first reconciliation have
/// loaded, so that nothing recomputes it behind the test's back.
Future<WeeklySummary> _settledSummary(ProviderContainer container) async {
  await container.read(policyProvider.future);
  await container.read(protectionStatusProvider.future);
  return container.read(weeklySummaryProvider.future);
}

Future<void> _next(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('onboarding-primary')));
  await settle(tester);
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await settle(tester);
}

Future<void> _tapKey(WidgetTester tester, String key) => _tapVisible(tester, find.byKey(Key(key)));

Future<void> _tapText(WidgetTester tester, String text) => _tapVisible(tester, find.text(text));

/// Walks a fresh install from the welcome screen to the office-hours step,
/// optionally switching Apple Intelligence on at the privacy step.
Future<void> _toOfficeHours(WidgetTester tester, {required bool optIn}) async {
  await _next(tester); // welcome -> privacy
  if (optIn) await _tapKey(tester, 'ai-switch');
  await _next(tester); // privacy -> Screen Time access
  await _tapKey(tester, 'authorize-button');
  await _next(tester); // -> office hours
  expect(find.text('When do you work?'), findsOneWidget);
}

Future<void> _ask(WidgetTester tester, String question) async {
  await tester.enterText(find.byType(TextField), question);
  await tester.tap(find.byTooltip('Send'));
  await settle(tester);
}

void main() {
  late TestHarness harness;

  setUp(() => harness = TestHarness());
  tearDown(() => harness.dispose());

  group('availability', () {
    for (final state in AIAvailabilityState.values) {
      if (state == AIAvailabilityState.available) continue;

      test('${state.name} is reported with its reason and is never usable', () async {
        harness.gateway.aiAvailability = AIAvailability(
          state: state,
          detail: 'Reason for ${state.name}.',
        );
        final container = harness.container();

        final availability = await container.read(aiAvailabilityProvider.future);

        expect(availability.state, state);
        expect(availability.isAvailable, isFalse);
        expect(availability.detail, 'Reason for ${state.name}.');
      });
    }

    test('a capable iPhone reports "turned off" until the owner opts in', () async {
      harness.gateway.aiAvailability = _available;
      final container = harness.container();
      await container.read(preferencesProvider.future);

      final before = await container.read(aiAvailabilityProvider.future);
      expect(before.state, AIAvailabilityState.disabledByUser);
      expect(before.isAvailable, isFalse);

      await container.read(preferencesProvider.notifier).setAiEnabled(enabled: true);

      final after = await container.read(aiAvailabilityProvider.future);
      expect(after.isAvailable, isTrue);
      expect(container.read(preferencesProvider).value?.aiEnabled, isTrue);
    });

    test('opting out again takes effect at once', () async {
      harness.gateway.aiAvailability = _available;
      final container = harness.container();
      await container.read(preferencesProvider.future);
      final preferences = container.read(preferencesProvider.notifier);
      await preferences.setAiEnabled(enabled: true);
      expect((await container.read(aiAvailabilityProvider.future)).isAvailable, isTrue);

      await preferences.setAiEnabled(enabled: false);

      final availability = await container.read(aiAvailabilityProvider.future);
      expect(availability.state, AIAvailabilityState.disabledByUser);
      expect(container.read(preferencesProvider).value?.aiEnabled, isFalse);
    });

    test('opting in cannot make an unsupported iPhone usable', () async {
      // The simulated engine starts as a device on an iOS without the model.
      final container = harness.container();
      await container.read(preferencesProvider.future);

      await container.read(preferencesProvider.notifier).setAiEnabled(enabled: true);

      final availability = await container.read(aiAvailabilityProvider.future);
      expect(availability.state, AIAvailabilityState.unsupportedOS);
      expect(availability.isAvailable, isFalse);
      expect(availability.detail, contains('iOS 26'));
    });

    test('the stored choice is sent to the native side again at start-up', () async {
      harness.gateway.aiAvailability = _available;
      final container = harness.container();
      await container.read(preferencesProvider.future);
      await container.read(preferencesProvider.notifier).setAiEnabled(enabled: true);
      // Make the two sides disagree, as they would if the native setting
      // had been lost.
      await harness.gateway.setAIEnabled(enabled: false);

      await container.read(preferencesProvider.notifier).pushToNative();
      container.invalidate(aiAvailabilityProvider);

      expect((await container.read(aiAvailabilityProvider.future)).isAvailable, isTrue);
    });

    test('a failed availability check is an error, never "available"', () async {
      harness.gateway.failNextCallWith = _unreachable;
      final container = harness.container();

      await expectLater(container.read(aiAvailabilityProvider.future), throwsA(anything));

      final state = container.read(aiAvailabilityProvider);
      expect(state.hasError, isTrue);
      // The expression every screen uses to decide whether to offer AI.
      expect(state.value?.isAvailable ?? false, isFalse);
    });
  });

  group('weekly summary', () {
    setUp(() {
      harness.gateway.seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
    });

    test('is written by plain code when there is no model', () async {
      final container = harness.container();

      final summary = await _settledSummary(container);

      // Office hours: 5 x 8 h. Sleep: 7 x 8 h.
      expect(summary.deterministic, startsWith('Your schedule protects 96 hours each week.'));
      expect(summary.generated, isNull);
      expect(summary.generationNote, isNull);
    });

    test('generated text is shown alongside the computed summary, never instead of it', () async {
      harness.gateway.nextGeneratedText = const GeneratedText(
        success: true,
        text: 'A steady week.',
      );
      final container = harness.container();
      final before = await _settledSummary(container);

      await container.read(weeklySummaryProvider.notifier).generate();

      final after = container.read(weeklySummaryProvider).value!;
      expect(after.generated, 'A steady week.');
      expect(after.generationNote, isNull);
      expect(after.deterministic, before.deterministic);
    });

    test('a discarded generation leaves the computed summary and says why', () async {
      harness.gateway.nextGeneratedText = const GeneratedText(
        success: false,
        errorCode: 'ungrounded_output',
        message:
            'The generated text mentioned a figure the app could not verify, so it was discarded.',
      );
      final container = harness.container();
      final before = await _settledSummary(container);

      await container.read(weeklySummaryProvider.notifier).generate();

      final after = container.read(weeklySummaryProvider).value!;
      expect(after.generated, isNull);
      expect(after.generationNote, contains('could not verify'));
      expect(after.deterministic, before.deterministic);
    });

    test('an empty generation counts as none', () async {
      harness.gateway.nextGeneratedText = const GeneratedText(success: true);
      final container = harness.container();
      await _settledSummary(container);

      await container.read(weeklySummaryProvider.notifier).generate();

      final after = container.read(weeklySummaryProvider).value!;
      expect(after.generated, isNull);
      expect(after.generationNote, isNull);
      expect(after.deterministic, isNotEmpty);
    });

    test('a bridge failure while generating is contained', () async {
      final container = harness.container();
      final before = await _settledSummary(container);
      harness.gateway.failNextCallWith = _unreachable;

      await container.read(weeklySummaryProvider.notifier).generate();

      final after = container.read(weeklySummaryProvider).value!;
      expect(after.generated, isNull);
      expect(after.generationNote, 'The on-device model could not be reached.');
      expect(after.deterministic, before.deterministic);
    });
  });

  group('insights screen', () {
    setUp(() {
      harness.gateway.seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
    });

    testWidgets('without a model it shows the computed summary and offers nothing more', (
      tester,
    ) async {
      usePhoneSurface(tester);
      await harness.pumpWidget(tester, const InsightsScreen());

      expect(find.textContaining('Your schedule protects 96 hours each week.'), findsOneWidget);
      expect(find.text('Write a summary on device'), findsNothing);
    });

    testWidgets('with a model, generated text is added under the computed summary and labelled', (
      tester,
    ) async {
      usePhoneSurface(tester);
      await _makeModelUsable(harness.gateway);
      harness.gateway.nextGeneratedText = const GeneratedText(
        success: true,
        text: 'A steady week.',
      );
      await harness.pumpWidget(tester, const InsightsScreen());

      await tester.tap(find.text('Write a summary on device'));
      await settle(tester);

      expect(find.text('A steady week.'), findsOneWidget);
      expect(find.textContaining('Written on this iPhone by Apple Intelligence'), findsOneWidget);
      expect(find.textContaining('Your schedule protects 96 hours each week.'), findsOneWidget);
    });
  });

  group('assistant', () {
    setUp(() {
      harness.gateway.seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
    });

    testWidgets('answers from plain code when there is no model', (tester) async {
      usePhoneSurface(tester);
      // If the model were consulted, this is what would come back.
      harness.gateway.nextGeneratedText = const GeneratedText(success: true, text: 'MODEL OUTPUT');
      await harness.pumpWidget(tester, const AssistantScreen());

      expect(find.textContaining('Answers come from your schedule'), findsOneWidget);

      await tester.tap(find.text(_scheduleQuestion));
      await settle(tester);

      expect(find.textContaining('Office hours:'), findsOneWidget);
      expect(find.text('MODEL OUTPUT'), findsNothing);
      expect(find.text('Apple Intelligence, on device'), findsNothing);
    });

    testWidgets('uses the on-device answer when the model is usable, and labels it', (
      tester,
    ) async {
      usePhoneSurface(tester);
      await _makeModelUsable(harness.gateway);
      harness.gateway.nextGeneratedText = const GeneratedText(
        success: true,
        text: 'You protect two windows on each working day.',
      );
      await harness.pumpWidget(tester, const AssistantScreen());

      expect(find.textContaining('Answers are written on this iPhone'), findsOneWidget);

      await tester.tap(find.text(_scheduleQuestion));
      await settle(tester);

      expect(find.text('You protect two windows on each working day.'), findsOneWidget);
      expect(find.text('Apple Intelligence, on device'), findsOneWidget);
    });

    testWidgets('keeps the plain answer when the model declines', (tester) async {
      usePhoneSurface(tester);
      await _makeModelUsable(harness.gateway);
      harness.gateway.nextGeneratedText = const GeneratedText(
        success: false,
        errorCode: 'guardrail',
        message: 'The on-device model declined that request.',
      );
      await harness.pumpWidget(tester, const AssistantScreen());

      await tester.tap(find.text(_scheduleQuestion));
      await settle(tester);

      expect(find.textContaining('Office hours:'), findsOneWidget);
      expect(find.text('Apple Intelligence, on device'), findsNothing);
    });

    testWidgets('keeps the plain answer when the model cannot be reached, and logs no question', (
      tester,
    ) async {
      usePhoneSurface(tester);
      final gateway = _UnreachableModelGateway(now: harness.clock.now)
        ..seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
      await _makeModelUsable(gateway);
      await gateway.setDiagnosticsEnabled(enabled: true);
      final unreachable = TestHarness(gateway: gateway);
      addTearDown(unreachable.dispose);
      await unreachable.pumpWidget(tester, const AssistantScreen());

      await _ask(tester, 'What does my schedule look like on Friday the 13th?');

      expect(find.textContaining('Office hours:'), findsOneWidget);
      expect(find.textContaining('could not read your statistics'), findsNothing);
      expect(find.text('Apple Intelligence, on device'), findsNothing);
      // The failure is recorded; what was typed is not.
      final log = gateway.diagnosticMessages.join('\n');
      expect(log, contains('assistant model failed (channel-error)'));
      expect(log, isNot(contains('Friday')));
    });

    testWidgets('asked to unlock something, it explains and changes nothing', (tester) async {
      usePhoneSurface(tester);
      await _makeModelUsable(harness.gateway);
      await harness.pumpWidget(tester, const AssistantScreen());

      await _ask(tester, 'Please unlock Instagram for ten minutes');

      expect(find.textContaining('I can only describe your setup'), findsOneWidget);
      final policy = await harness.gateway.getPolicy();
      expect(policy.schedules, const [Fixtures.office, Fixtures.sleep]);
      expect(policy.pendingChanges, isEmpty);
      expect(policy.strictMode, isTrue);
    });
  });

  group('onboarding', () {
    testWidgets('describing a routine is not offered until the owner opts in', (tester) async {
      usePhoneSurface(tester);
      harness.gateway.aiAvailability = _available;
      await harness.pumpApp(tester);

      await _toOfficeHours(tester, optIn: false);

      expect(find.text('Describe your routine instead'), findsNothing);
      expect(find.text('Protect my working hours'), findsOneWidget);
    });

    testWidgets('on an unsupported iPhone, opting in says why and hours are entered by hand', (
      tester,
    ) async {
      usePhoneSurface(tester);
      await harness.pumpApp(tester);
      await _next(tester); // welcome -> privacy

      await _tapKey(tester, 'ai-switch');

      expect(find.textContaining('need iOS 26 or later'), findsOneWidget);

      await _next(tester); // privacy -> Screen Time access
      await _tapKey(tester, 'authorize-button');
      await _next(tester); // -> office hours

      expect(find.text('Describe your routine instead'), findsNothing);
      expect(find.text('Protect my working hours'), findsOneWidget);
    });

    testWidgets('a suggested routine only fills in the draft; nothing is activated', (
      tester,
    ) async {
      usePhoneSurface(tester);
      harness.gateway
        ..aiAvailability = _available
        ..nextRoutineSuggestion = const RoutineSuggestion(
          success: true,
          schedules: [Fixtures.longerOffice],
          notes: ['Suggestion 2 had no recognisable days and was dropped.'],
        );
      await harness.pumpApp(tester);
      await _toOfficeHours(tester, optIn: true);
      expect(find.text('9:00 AM'), findsOneWidget);

      await tester.tap(find.text('Describe your routine instead'));
      await settle(tester);
      await tester.enterText(find.byType(TextField), 'I work eight to six on weekdays.');
      await tester.tap(find.text('Suggest schedules'));
      await settle(tester);

      expect(find.text('Suggested'), findsOneWidget);
      expect(find.text('Suggestion 2 had no recognisable days and was dropped.'), findsOneWidget);
      // A proposal on screen is not a change.
      expect((await harness.gateway.getPolicy()).schedules, isEmpty);

      await _tapText(tester, 'Use these as a starting point');

      // Back on the office-hours step, with the proposal filled in for review.
      expect(find.text('When do you work?'), findsOneWidget);
      expect(find.text('8:00 AM'), findsOneWidget);
      expect(find.text('6:00 PM'), findsOneWidget);
      expect(find.text('9:00 AM'), findsNothing);
      final policy = await harness.gateway.getPolicy();
      expect(policy.isActivated, isFalse);
      expect(policy.schedules, isEmpty);
    });

    testWidgets('a suggestion that fails says so and offers nothing to accept', (tester) async {
      usePhoneSurface(tester);
      // The simulated model is "available" but its next answer is a failure.
      harness.gateway.aiAvailability = _available;
      await harness.pumpApp(tester);
      await _toOfficeHours(tester, optIn: true);

      await tester.tap(find.text('Describe your routine instead'));
      await settle(tester);
      await tester.enterText(find.byType(TextField), 'Whenever I feel like it.');
      await tester.tap(find.text('Suggest schedules'));
      await settle(tester);

      expect(find.text('On-device AI is not available right now.'), findsOneWidget);
      expect(find.text('Use these as a starting point'), findsNothing);
      expect(find.text('Suggested'), findsNothing);
    });
  });
}
