import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:scrollvow/core/platform/protection_gateway.dart';
import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/features/insights/presentation/insights_controller.dart';
import 'package:scrollvow/features/onboarding/domain/onboarding_draft.dart';
import 'package:scrollvow/features/onboarding/presentation/onboarding_controller.dart';
import 'package:scrollvow/features/protection/presentation/protection_controllers.dart';
import 'package:scrollvow/features/schedules/domain/schedule_models.dart';
import 'package:scrollvow/features/settings/presentation/preferences_controller.dart';
import 'package:scrollvow/features/settings/presentation/shield_messages_controller.dart';

import '../../support/fixtures.dart';
import '../../support/test_app.dart';

/// Waits until the value returned by [read] has stopped loading.
Future<AsyncValue<T>> _loaded<T>(AsyncValue<T> Function() read) async {
  for (var attempt = 0; attempt < 100 && read().isLoading; attempt++) {
    await Future<void>.delayed(Duration.zero);
  }
  return read();
}

void main() {
  late TestHarness harness;

  setUp(() => harness = TestHarness());
  tearDown(() => harness.dispose());

  group('policy', () {
    test('loads and mirrors the native policy', () async {
      harness.gateway.seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
      final container = harness.container();

      final policy = await _loaded(() => container.read(policyProvider));

      expect(policy.value?.isActivated, isTrue);
      expect(policy.value?.schedules, [Fixtures.office, Fixtures.sleep]);
      final mirrored = await harness.database.select(harness.database.focusSchedules).get();
      expect(mirrored, hasLength(2));
    });

    test('a submitted change updates the state with what the engine decided', () async {
      harness.gateway.seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
      final container = harness.container();
      await _loaded(() => container.read(policyProvider));

      final result = await container
          .read(policyProvider.notifier)
          .submit(const PolicyChangeRequest.upsertSchedule(Fixtures.shorterOffice));

      expect(result.outcome, PolicyChangeOutcome.scheduled);
      final policy = container.read(policyProvider).value!;
      expect(policy.schedules.first, Fixtures.office, reason: 'the reduction has not applied');
      expect(policy.pendingChanges, hasLength(1));
    });

    test('cancelling a pending change clears it from the state', () async {
      harness.gateway.seedActivePolicy(schedules: const [Fixtures.office]);
      final container = harness.container();
      await _loaded(() => container.read(policyProvider));
      final controller = container.read(policyProvider.notifier);
      final result = await controller.submit(
        const PolicyChangeRequest.setStrictMode(enabled: false),
      );

      await controller.cancelPending(result.policy.pendingChanges.single.id);

      expect(container.read(policyProvider).value!.pendingChanges, isEmpty);
      expect(container.read(policyProvider).value!.strictMode, isTrue);
    });

    test('activation turns the draft into an active policy', () async {
      final container = harness.container();
      await harness.gateway.requestAuthorization();
      await harness.gateway.presentActivityPicker();
      await _loaded(() => container.read(policyProvider));

      final result = await container
          .read(policyProvider.notifier)
          .activate(const OnboardingDraft().activationRequest);

      expect(result.outcome, PolicyChangeOutcome.applied);
      expect(container.read(policyProvider).value!.isActivated, isTrue);
      expect(container.read(policyProvider).value!.schedules.map((s) => s.kind), [
        ScheduleKind.office,
        ScheduleKind.sleep,
      ]);
    });
  });

  group('native bridge errors', () {
    test('a failing policy read is an error state, not an empty policy', () async {
      harness.gateway.failNextCallWith = const BridgeFailure('channel-error', 'connection failed');
      final container = harness.container();

      final policy = await _loaded(() => container.read(policyProvider));

      expect(policy.hasError, isTrue);
      expect(policy.error, isA<BridgeFailure>());
      expect(policy.value, isNull);
    });

    test('a failing status check never reports protection', () async {
      harness.gateway.seedActivePolicy(schedules: const [Fixtures.office]);
      harness.gateway.failNextCallWith = const BridgeFailure('channel-error', 'connection failed');
      final container = harness.container();

      final status = await _loaded(() => container.read(protectionStatusProvider));

      expect(status.hasError, isTrue);
      expect(status.value, isNull);
    });

    test('a failing authorization request is reported and leaves no approval', () async {
      final container = harness.container();
      await _loaded(() => container.read(authorizationProvider));
      harness.gateway.failNextCallWith = const BridgeFailure('channel-error', 'connection failed');

      final result = await container.read(authorizationProvider.notifier).request();

      expect(result.isApproved, isFalse);
      expect(container.read(authorizationProvider).hasError, isTrue);
    });

    test('recovering after an error', () async {
      harness.gateway.seedActivePolicy(schedules: const [Fixtures.office]);
      harness.gateway.failNextCallWith = const BridgeFailure('channel-error', 'connection failed');
      final container = harness.container();
      expect((await _loaded(() => container.read(policyProvider))).hasError, isTrue);

      await container.read(policyProvider.notifier).refresh();

      expect(container.read(policyProvider).value?.isActivated, isTrue);
    });
  });

  group('status', () {
    test('reconciles and imports history in one pass', () async {
      harness.gateway.seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
      final container = harness.container();

      final status = await _loaded(() => container.read(protectionStatusProvider));

      expect(status.value?.state, ProtectionState.active);
      // The session that started was pulled into the database and acknowledged.
      expect(await harness.database.select(harness.database.protectionEvents).get(), hasLength(1));
      expect(await harness.gateway.getProtectionEvents(), isEmpty);
      expect(await harness.database.select(harness.database.dailySummaries).get(), hasLength(1));
    });

    test('a refresh picks up a change whose delay has passed', () async {
      harness.gateway.seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
      final container = harness.container();
      await _loaded(() => container.read(policyProvider));
      await _loaded(() => container.read(protectionStatusProvider));
      await container
          .read(policyProvider.notifier)
          .submit(const PolicyChangeRequest.upsertSchedule(Fixtures.shorterOffice));

      harness.clock.advance(const Duration(hours: 25));
      await container.read(protectionStatusProvider.notifier).refresh();
      final policy = await _loaded(() => container.read(policyProvider));

      expect(policy.value?.schedules.first, Fixtures.shorterOffice);
      expect(policy.value?.pendingChanges, isEmpty);
    });
  });

  group('authorization', () {
    test('requesting access updates the state', () async {
      final container = harness.container();
      expect(
        (await _loaded(() => container.read(authorizationProvider))).value?.isApproved,
        isFalse,
      );

      final status = await container.read(authorizationProvider.notifier).request();

      expect(status.isApproved, isTrue);
      expect(container.read(authorizationProvider).value?.isApproved, isTrue);
    });

    test('a denial is kept as a denial', () async {
      harness.gateway.authorizationAfterRequest = const AuthorizationStatus(
        state: AuthorizationState.denied,
        canRequest: true,
        detail: 'The request was cancelled.',
      );
      final container = harness.container();
      await _loaded(() => container.read(authorizationProvider));

      final status = await container.read(authorizationProvider.notifier).request();

      expect(status.state, AuthorizationState.denied);
      expect(container.read(authorizationProvider).value?.isApproved, isFalse);
    });
  });

  group('preferences', () {
    test('defaults are private and quiet', () async {
      final container = harness.container();
      final preferences = (await _loaded(() => container.read(preferencesProvider))).value!;
      expect(preferences.aiEnabled, isFalse);
      expect(preferences.diagnosticsEnabled, isFalse);
      expect(preferences.reminderMinutes, 0);
      expect(preferences.themeMode, ThemeMode.system);
    });

    test('changes persist across a new container', () async {
      final first = harness.container();
      await _loaded(() => first.read(preferencesProvider));
      await first.read(preferencesProvider.notifier).setThemeMode(ThemeMode.dark);
      await first.read(preferencesProvider.notifier).setGoal('  Finish my thesis  ');

      final second = harness.container();
      final preferences = (await _loaded(() => second.read(preferencesProvider))).value!;
      expect(preferences.themeMode, ThemeMode.dark);
      expect(preferences.goalText, 'Finish my thesis');
    });

    test('reminders stay off when notifications are not allowed', () async {
      harness.gateway.notificationsAllowed = false;
      final container = harness.container();
      await _loaded(() => container.read(preferencesProvider));

      final accepted = await container.read(preferencesProvider.notifier).setReminderMinutes(10);

      expect(accepted, isFalse);
      expect(container.read(preferencesProvider).value!.reminderMinutes, 0);
    });

    test('turning diagnostics on tells the native side', () async {
      final container = harness.container();
      await _loaded(() => container.read(preferencesProvider));
      await container.read(preferencesProvider.notifier).setDiagnosticsEnabled(enabled: true);
      expect((await harness.gateway.getEnvironmentInfo()).diagnosticsEnabled, isTrue);
    });
  });

  group('shield messages', () {
    test('only approved messages reach the shield', () async {
      final container = harness.container();
      await _loaded(() => container.read(shieldMessagesProvider));
      final controller = container.read(shieldMessagesProvider.notifier);

      expect(await controller.approve('One quiet hour at a time.', fromModel: false), isTrue);
      expect(await controller.approve('   ', fromModel: false), isFalse);
      expect(await controller.approve('One quiet hour at a time.', fromModel: true), isFalse);
      expect(await controller.approve('x' * 200, fromModel: true), isFalse);

      expect(harness.gateway.approvedShieldMessages, const [
        ShieldMessage('One quiet hour at a time.'),
      ]);

      await controller.remove(const ShieldMessage('One quiet hour at a time.'));
      expect(harness.gateway.approvedShieldMessages, isEmpty);
    });

    test('a vow has messages of its own, kept apart and capped', () async {
      final container = harness.container();
      await _loaded(() => container.read(shieldMessagesProvider));
      final controller = container.read(shieldMessagesProvider.notifier);

      expect(await controller.approve('Any time.', fromModel: false), isTrue);
      for (final line in const ['One', 'Two', 'Three']) {
        expect(await controller.approve(line, fromModel: false, vowId: 'evenings'), isTrue);
      }
      expect(await controller.approve('Four', fromModel: false, vowId: 'evenings'), isFalse);
      // The same words may be used for any time and for a vow.
      expect(await controller.approve('One', fromModel: false), isTrue);

      expect(harness.gateway.approvedShieldMessages, const [
        ShieldMessage('Any time.'),
        ShieldMessage('One', vowId: 'evenings'),
        ShieldMessage('Two', vowId: 'evenings'),
        ShieldMessage('Three', vowId: 'evenings'),
        ShieldMessage('One'),
      ]);

      // Read back from the database as they were written.
      container.invalidate(shieldMessagesProvider);
      expect(
        await container.read(shieldMessagesProvider.future),
        harness.gateway.approvedShieldMessages,
      );

      await container.read(shieldMessagesProvider.notifier).removeForVow('evenings');
      expect(harness.gateway.approvedShieldMessages, const [
        ShieldMessage('Any time.'),
        ShieldMessage('One'),
      ]);
    });
  });

  group('onboarding draft', () {
    test('starts with office and sleep hours and strict mode on', () {
      final container = harness.container();
      final draft = container.read(onboardingDraftProvider);
      expect(draft.schedules.map((schedule) => schedule.kind), [
        ScheduleKind.office,
        ScheduleKind.sleep,
      ]);
      expect(draft.strictMode, isTrue);
      expect(draft.cooldownMinutes, 1440);
      expect(draft.problem, isNull);
    });

    test('nothing to protect is reported as a problem', () {
      final container = harness.container();
      container
          .read(onboardingDraftProvider.notifier)
          .update((draft) => draft.copyWith(officeEnabled: false, sleepEnabled: false));
      expect(container.read(onboardingDraftProvider).problem, isNotNull);
    });

    test('weekend sleep splits and merges the sleep schedule', () {
      const draft = OnboardingDraft();
      final split = draft.withWeekendSleep(enabled: true);
      expect(split.sleepWindows, hasLength(2));
      expect(split.sleepWindows[0].weekdayMask | split.sleepWindows[1].weekdayMask, Weekdays.all);
      expect(split.sleepWindows[0].weekdayMask & split.sleepWindows[1].weekdayMask, 0);
      expect(split.problem, isNull);

      final merged = split.withWeekendSleep(enabled: false);
      expect(merged.sleepWindows.single.weekdayMask, Weekdays.all);
    });

    test('adopting suggested schedules only edits the draft', () {
      const study = FocusSchedule(
        id: 'study',
        name: 'Study',
        kind: ScheduleKind.study,
        isEnabled: true,
        windows: [ScheduleWindow(weekdayMask: 0x0A, startMinute: 960, endMinute: 1080)],
      );
      final draft = const OnboardingDraft().adopting(const [Fixtures.longerOffice, study]);
      expect(draft.officeWindows, Fixtures.longerOffice.windows);
      expect(draft.extraSchedules, [study]);
      expect(draft.schedules, hasLength(3));
    });
  });

  group('insights', () {
    test('are assembled from the policy and recorded history', () async {
      harness.gateway.seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
      final container = harness.container();
      await _loaded(() => container.read(protectionStatusProvider));

      final insights = (await _loaded(() => container.read(insightsProvider))).value!;

      expect(insights.isActivated, isTrue);
      expect(insights.configuredMinutesPerWeek, 5760);
      expect(insights.configuredMinutesToday, 960);
      expect(insights.hasHistory, isTrue);
    });

    test('a generated summary is shown only when the model succeeds', () async {
      harness.gateway.seedActivePolicy(schedules: const [Fixtures.office]);
      final container = harness.container();
      final initial = (await _loaded(() => container.read(weeklySummaryProvider))).value!;
      expect(initial.deterministic, isNotEmpty);
      expect(initial.generated, isNull);

      await container.read(weeklySummaryProvider.notifier).generate();
      final failed = container.read(weeklySummaryProvider).value!;
      expect(failed.generated, isNull);
      expect(failed.generationNote, isNotNull);

      harness.gateway.nextGeneratedText = const GeneratedText(
        success: true,
        text: 'A steady week.',
      );
      await container.read(weeklySummaryProvider.notifier).generate();
      final succeeded = container.read(weeklySummaryProvider).value!;
      expect(succeeded.generated, 'A steady week.');
      expect(succeeded.deterministic, initial.deterministic);
    });
  });
}
