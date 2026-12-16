import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../../core/platform/protection_models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utilities/time_format.dart';
import '../../../shared/widgets/schedule_inputs.dart';
import '../../../shared/widgets/sv_logo.dart';
import '../../../shared/widgets/sv_widgets.dart';
import '../../accountability/presentation/pin_sheets.dart';
import '../../ai_assistant/presentation/intelligence_switch.dart';
import '../../ai_assistant/presentation/routine_sheet.dart';
import '../../insights/domain/statistics.dart';
import '../../protection/presentation/change_flow.dart';
import '../../protection/presentation/protection_controllers.dart';
import '../../schedules/domain/schedule_models.dart';
import '../../schedules/domain/schedule_validator.dart';
import '../../schedules/presentation/weekly_timeline.dart';
import '../../settings/presentation/shield_messages_controller.dart';
import 'onboarding_controller.dart';

abstract final class OnboardingSteps {
  /// The first problem with [windows], or `null` when they are all valid.
  static String? windowsProblem(List<ScheduleWindow> windows) {
    if (windows.isEmpty) return 'Add at least one time window.';
    for (final window in windows) {
      try {
        ScheduleValidator.validateWindow(window);
      } on ScheduleValidationException catch (error) {
        return error.message;
      }
    }
    return null;
  }
}

class _StepHeader extends StatelessWidget {
  const _StepHeader({required this.title, this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(header: true, child: Text(title, style: theme.textTheme.headlineMedium)),
        if (subtitle != null) ...[
          const SizedBox(height: SvSpacing.sm),
          Text(
            subtitle!,
            style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
        const SizedBox(height: SvSpacing.lg),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 1. Welcome
// ---------------------------------------------------------------------------
class WelcomeStep extends StatelessWidget {
  const WelcomeStep({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: SvSpacing.lg),
        const Center(child: SvLogo(size: 104)),
        const SizedBox(height: SvSpacing.md),
        const Center(child: SvWordmark()),
        const SizedBox(height: SvSpacing.xs),
        Center(
          child: Text(
            'Keep the promise you made to yourself.',
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            textAlign: TextAlign.center,
          ),
        ),
        const SizedBox(height: SvSpacing.xxl),
        Semantics(
          header: true,
          child: Text(
            'Protect your time.\nTake back your attention.',
            style: theme.textTheme.displaySmall,
          ),
        ),
        const SizedBox(height: SvSpacing.md),
        Text(
          'ScrollVow blocks the apps that pull you away during the hours you decide matter - '
          'work, sleep, study. It happens automatically, and there is no "ignore limit" button '
          'to tap in a weak moment.',
          style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: SvSpacing.lg),
        Center(
          child: TextButton(
            key: const Key('restore-link'),
            onPressed: () => context.go(Routes.restore),
            child: const Text('Restore from a backup'),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 2. Privacy
// ---------------------------------------------------------------------------
class PrivacyStep extends StatelessWidget {
  const PrivacyStep({super.key});

  @override
  Widget build(BuildContext context) {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _StepHeader(
          title: 'Private by design',
          subtitle: 'ScrollVow works entirely on your iPhone.',
        ),
        SvBullet(
          icon: SvIcons.offline,
          title: 'Everything is processed locally',
          text: 'There is no server. The app makes no network requests.',
        ),
        SvBullet(
          icon: SvIcons.partner,
          title: 'No account',
          text: 'Nothing to sign up for, nothing to sign in to.',
        ),
        SvBullet(
          icon: SvIcons.privacy,
          title: 'Your information stays on this device',
          text:
              'No analytics, no advertising, no tracking. ScrollVow cannot even see which apps '
              'you choose to block - iOS keeps that private.',
        ),
        SvBullet(
          icon: SvIcons.shield,
          title: 'Built on Apple’s Screen Time',
          text: 'Blocking is done by iOS itself, using the same permission system as Screen Time.',
        ),
        SvBullet(
          icon: SvIcons.sparkle,
          title: 'Apple Intelligence is optional',
          text:
              'If your iPhone supports it you can turn on on-device suggestions, such as '
              'describing your routine in a sentence instead of entering hours. The app works '
              'fully without it, and you can change this later in Settings.',
        ),
        // Off unless the user turns it on - here or later. Without this switch
        // the routine assistant could never be offered during first-run setup.
        SvCard(padding: EdgeInsets.zero, child: IntelligenceSwitch()),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 3. Screen Time authorization
// ---------------------------------------------------------------------------
class AuthorizationStep extends ConsumerWidget {
  const AuthorizationStep({super.key});

  static (String, String, SvNoticeTone) describe(AuthorizationStatus status) =>
      switch (status.state) {
        AuthorizationState.approved => (
          'Screen Time access granted',
          'ScrollVow can now block the apps you choose.',
          SvNoticeTone.positive,
        ),
        AuthorizationState.notDetermined => (
          'Not granted yet',
          'iOS will ask you to confirm with Face ID, Touch ID or your passcode.',
          SvNoticeTone.info,
        ),
        AuthorizationState.denied => (
          'Access was not granted',
          status.detail ?? 'ScrollVow cannot block anything without Screen Time access.',
          SvNoticeTone.caution,
        ),
        AuthorizationState.revoked => (
          'Access was turned off',
          status.detail ??
              'Screen Time access was turned off for ScrollVow. Nothing is being blocked.',
          SvNoticeTone.problem,
        ),
        AuthorizationState.restricted => (
          'Screen Time is restricted',
          status.detail ?? 'Screen Time is restricted on this device.',
          SvNoticeTone.problem,
        ),
        AuthorizationState.unavailable => (
          'Screen Time access is unavailable',
          status.detail ?? 'iOS could not grant Screen Time access right now.',
          SvNoticeTone.problem,
        ),
        AuthorizationState.missingEntitlement => (
          'This build cannot use Screen Time',
          status.detail ?? 'The app was signed without the Family Controls entitlement.',
          SvNoticeTone.problem,
        ),
        AuthorizationState.unsupportedEnvironment => (
          'Not supported here',
          status.detail ?? 'This environment cannot enforce Screen Time shields.',
          SvNoticeTone.problem,
        ),
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authorization = ref.watch(authorizationProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _StepHeader(
          title: 'Allow Screen Time access',
          subtitle:
              'This is the permission that lets iOS block apps on ScrollVow’s behalf. It is '
              'requested for you, the owner of this iPhone - not as a parent or guardian.',
        ),
        switch (authorization) {
          AsyncData(:final value) => _AuthorizationCard(status: value),
          AsyncError(:final error) => SvFailure(
            error: error,
            onRetry: () => ref.invalidate(authorizationProvider),
          ),
          _ => const SvLoading(label: 'Checking Screen Time access'),
        },
        const SizedBox(height: SvSpacing.lg),
        const SvNotice(
          message:
              'You stay in control: you can turn this off at any time in the Settings app under '
              'Screen Time. Doing so stops all blocking.',
        ),
      ],
    );
  }
}

class _AuthorizationCard extends ConsumerStatefulWidget {
  const _AuthorizationCard({required this.status});

  final AuthorizationStatus status;

  @override
  ConsumerState<_AuthorizationCard> createState() => _AuthorizationCardState();
}

class _AuthorizationCardState extends ConsumerState<_AuthorizationCard> {
  bool _requesting = false;

  Future<void> _request() async {
    setState(() => _requesting = true);
    await ref.read(authorizationProvider.notifier).request();
    if (mounted) setState(() => _requesting = false);
  }

  @override
  Widget build(BuildContext context) {
    final status = widget.status;
    final (title, message, tone) = AuthorizationStep.describe(status);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SvNotice(title: title, message: message, tone: tone),
        if (!status.isApproved && status.canRequest) ...[
          const SizedBox(height: SvSpacing.md),
          OutlinedButton.icon(
            key: const Key('authorize-button'),
            onPressed: _requesting ? null : _request,
            icon: const Icon(SvIcons.shield),
            label: Text(_requesting ? 'Waiting for iOS…' : 'Allow Screen Time access'),
          ),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 4. Office hours
// ---------------------------------------------------------------------------
class OfficeHoursStep extends ConsumerWidget {
  const OfficeHoursStep({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final draft = ref.watch(onboardingDraftProvider);
    final controller = ref.read(onboardingDraftProvider.notifier);
    final aiAvailable = ref.watch(aiAvailabilityProvider).value?.isAvailable ?? false;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _StepHeader(
          title: 'When do you work?',
          subtitle: 'Distracting apps will be blocked from the moment you start until you finish.',
        ),
        if (aiAvailable) ...[
          OutlinedButton.icon(
            onPressed: () async {
              final proposals = await showRoutineAssistantSheet(context);
              if (proposals != null) controller.update((current) => current.adopting(proposals));
            },
            icon: const Icon(SvIcons.sparkle),
            label: const Text('Describe your routine instead'),
          ),
          const SizedBox(height: SvSpacing.md),
        ],
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Protect my working hours'),
          value: draft.officeEnabled,
          onChanged: (value) =>
              controller.update((current) => current.copyWith(officeEnabled: value)),
        ),
        if (draft.officeEnabled) ...[
          const SizedBox(height: SvSpacing.sm),
          for (final (index, window) in draft.officeWindows.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: SvSpacing.sm),
              child: WindowEditor(
                window: window,
                startLabel: 'Start work',
                endLabel: 'Finish work',
                onChanged: (changed) => controller.update(
                  (current) => current.copyWith(
                    officeWindows: [...current.officeWindows]..[index] = changed,
                  ),
                ),
                onRemove: draft.officeWindows.length > 1
                    ? () => controller.update(
                        (current) => current.copyWith(
                          officeWindows: [...current.officeWindows]..removeAt(index),
                        ),
                      )
                    : null,
              ),
            ),
          if (draft.officeWindows.length < 4)
            TextButton.icon(
              onPressed: () => controller.update(
                (current) => current.copyWith(
                  officeWindows: [
                    ...current.officeWindows,
                    const ScheduleWindow(
                      weekdayMask: Weekdays.weekend,
                      startMinute: 10 * 60,
                      endMinute: 14 * 60,
                    ),
                  ],
                ),
              ),
              icon: const Icon(SvIcons.add),
              label: const Text('Different hours on other days'),
            ),
          const SizedBox(height: SvSpacing.sm),
          const SvNotice(
            title: 'Working nights?',
            message:
                'Set the finish time as it reads on the clock. If it is earlier than the start, '
                'ScrollVow treats the shift as ending the following day.',
          ),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 5. Sleeping hours
// ---------------------------------------------------------------------------
class SleepHoursStep extends ConsumerWidget {
  const SleepHoursStep({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final draft = ref.watch(onboardingDraftProvider);
    final controller = ref.read(onboardingDraftProvider.notifier);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _StepHeader(
          title: 'When do you sleep?',
          subtitle: 'Blocking starts at bedtime and lifts when you usually wake up.',
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Protect my sleep'),
          value: draft.sleepEnabled,
          onChanged: (value) =>
              controller.update((current) => current.copyWith(sleepEnabled: value)),
        ),
        if (draft.sleepEnabled) ...[
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('Different hours at weekends'),
            subtitle: const Text('Friday and Saturday nights'),
            value: draft.hasWeekendSleep,
            onChanged: (value) =>
                controller.update((current) => current.withWeekendSleep(enabled: value)),
          ),
          const SizedBox(height: SvSpacing.sm),
          for (final (index, window) in draft.sleepWindows.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: SvSpacing.sm),
              child: WindowEditor(
                window: window,
                startLabel: 'Bedtime',
                endLabel: 'Wake up',
                onChanged: (changed) => controller.update(
                  (current) =>
                      current.copyWith(sleepWindows: [...current.sleepWindows]..[index] = changed),
                ),
              ),
            ),
          const SvNotice(
            message:
                'The days are the nights the window starts on. A Friday window runs from Friday '
                'night into Saturday morning.',
          ),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 6. What to block
// ---------------------------------------------------------------------------
class SelectionStep extends ConsumerWidget {
  const SelectionStep({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final selection = ref.watch(selectionProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _StepHeader(
          title: 'What pulls you away?',
          subtitle:
              'Pick apps, whole categories such as Social, and websites. Instagram, TikTok, '
              'YouTube, Reddit, X - whatever it is for you.',
        ),
        switch (selection) {
          AsyncData(:final value) => SvCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    ExcludeSemantics(
                      child: Icon(
                        value.isEmpty ? SvIcons.apps : SvIcons.check,
                        color: value.isEmpty
                            ? theme.colorScheme.onSurfaceVariant
                            : SvStatusColors.of(context).protected,
                      ),
                    ),
                    const SizedBox(width: SvSpacing.md),
                    Expanded(child: Text(value.description, style: theme.textTheme.titleMedium)),
                  ],
                ),
                const SizedBox(height: SvSpacing.md),
                FilledButton.tonalIcon(
                  key: const Key('choose-apps-button'),
                  onPressed: () => runSelectionChange(context, ref, announce: false),
                  icon: const Icon(SvIcons.apps),
                  label: Text(value.isEmpty ? 'Choose apps and websites' : 'Change selection'),
                ),
              ],
            ),
          ),
          AsyncError(:final error) => SvFailure(
            error: error,
            onRetry: () => ref.invalidate(selectionProvider),
          ),
          _ => const SvLoading(),
        },
        const SizedBox(height: SvSpacing.md),
        const SvNotice(
          tone: SvNoticeTone.caution,
          title: 'Leave out what you need to reach people',
          message:
              'Do not select Phone, Messages or any app you rely on in an emergency. Emergency '
              'calls always work, but a shielded messaging app stays shielded for the whole window.',
        ),
        const SizedBox(height: SvSpacing.sm),
        const SvNotice(
          title: 'About websites',
          message:
              'iOS blocks the domains you pick in Safari and in apps that use the system web view. '
              'It cannot block one part of a site or app, such as Shorts or Reels on their own, '
              'and other domains that mirror the same content are not covered.',
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 7. Strict mode
// ---------------------------------------------------------------------------
class StrictModeStep extends ConsumerWidget {
  const StrictModeStep({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final draft = ref.watch(onboardingDraftProvider);
    final controller = ref.read(onboardingDraftProvider.notifier);
    final accountability = ref.watch(accountabilityProvider).value;
    final pinSet = accountability?.isPinSet ?? false;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _StepHeader(
          title: 'Strict mode',
          subtitle: 'This is what makes the promise hold when you least feel like keeping it.',
        ),
        const SvBullet(
          icon: SvIcons.lock,
          text: 'Your chosen apps are blocked for the whole of every protected window.',
        ),
        const SvBullet(
          icon: SvIcons.close,
          text: 'There is no Ignore Limit, no snooze and no instant unlock.',
        ),
        const SvBullet(
          icon: SvIcons.pending,
          text:
              'Making protection stronger takes effect at once. Making it weaker - shorter '
              'hours, fewer apps, turning this off - only takes effect after a delay.',
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Use strict mode'),
          subtitle: const Text('Recommended'),
          value: draft.strictMode,
          onChanged: (value) => controller.update((current) => current.copyWith(strictMode: value)),
        ),
        if (draft.strictMode) ...[
          const SizedBox(height: SvSpacing.sm),
          Text(
            'Delay before a weakening change applies',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: SvSpacing.sm),
          Wrap(
            spacing: SvSpacing.sm,
            runSpacing: SvSpacing.sm,
            children: [
              for (final minutes in PolicyLimits.cooldownChoices)
                ChoiceChip(
                  label: Text(TimeFormat.delay(minutes)),
                  selected: draft.cooldownMinutes == minutes,
                  onSelected: (_) =>
                      controller.update((current) => current.copyWith(cooldownMinutes: minutes)),
                ),
            ],
          ),
        ],
        const SizedBox(height: SvSpacing.lg),
        SvCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const ExcludeSemantics(child: Icon(SvIcons.partner)),
                  const SizedBox(width: SvSpacing.md),
                  Expanded(
                    child: Text(
                      'Accountability partner (optional)',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  if (pinSet) SvPill(label: 'PIN set', color: SvStatusColors.of(context).protected),
                ],
              ),
              const SizedBox(height: SvSpacing.sm),
              const Text(
                'Someone you trust sets a PIN. Weakening changes then need their PIN before they '
                'can even be requested. The PIN never unlocks an app.',
              ),
              const SizedBox(height: SvSpacing.md),
              OutlinedButton(
                onPressed: () async {
                  await showPinSetupSheet(context, isChange: pinSet);
                },
                child: Text(pinSet ? 'Change PIN' : 'Set a partner PIN'),
              ),
            ],
          ),
        ),
        const SizedBox(height: SvSpacing.md),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Ask iOS to refuse app deletion during protected hours'),
          subtitle: const Text(
            'Experimental. Applies to every app on the device while a window is active, and iOS '
            'may not honour it for individual accounts.',
          ),
          value: draft.denyAppRemoval,
          onChanged: (value) =>
              controller.update((current) => current.copyWith(denyAppRemoval: value)),
        ),
        const SizedBox(height: SvSpacing.sm),
        const SvNotice(
          tone: SvNoticeTone.caution,
          title: 'What strict mode cannot do',
          message:
              'iOS always lets the owner of an iPhone turn off Screen Time access for an app in '
              'the Settings app, delete the app, or erase the device. ScrollVow does not and cannot '
              'prevent that. For a stronger setup, have your partner set a Screen Time passcode in '
              'the Settings app.',
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 8. Review and confirm
// ---------------------------------------------------------------------------
class ReviewStep extends ConsumerWidget {
  const ReviewStep({
    super.key,
    required this.confirmed,
    required this.onConfirmedChanged,
    required this.onEdit,
  });

  final bool confirmed;
  final ValueChanged<bool> onConfirmedChanged;

  /// Jumps back to a step so an answer can be changed.
  final ValueChanged<int> onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final draft = ref.watch(onboardingDraftProvider);
    final selection = ref.watch(selectionProvider).value ?? SelectionSummary.empty;
    final ai = ref.watch(aiAvailabilityProvider).value;
    final pinSet = ref.watch(accountabilityProvider).value?.isPinSet ?? false;
    final use24Hour = use24HourTime(context);
    final schedules = draft.schedules;
    final perDay = Statistics.configuredMinutesPerWeekday(schedules);
    final weekly = perDay.fold(0, (sum, value) => sum + value);
    final today = perDay[DateTime.now().weekday - 1];

    Widget row(String label, String value, {int? step}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: MergeSemantics(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 4,
              child: Text(
                label,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            Expanded(flex: 6, child: Text(value, style: theme.textTheme.bodyMedium)),
            if (step != null) TextButton(onPressed: () => onEdit(step), child: const Text('Edit')),
          ],
        ),
      ),
    );

    String windows(List<ScheduleWindow> list) => list
        .map(
          (window) =>
              '${Weekdays.describe(window.weekdayMask)}\n'
              '${TimeFormat.range(window.startMinute, window.endMinute, use24Hour: use24Hour)}',
        )
        .join('\n');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _StepHeader(
          title: 'Review your vow',
          subtitle: 'Nothing is blocked yet. Check the details, then activate.',
        ),
        SvCard(
          child: Column(
            children: [
              row(
                'Office hours',
                draft.officeEnabled ? windows(draft.officeWindows) : 'Not protected',
                step: 3,
              ),
              const Divider(),
              row(
                'Sleeping hours',
                draft.sleepEnabled ? windows(draft.sleepWindows) : 'Not protected',
                step: 4,
              ),
              for (final extra in draft.extraSchedules) ...[
                const Divider(),
                row(extra.name, windows(extra.windows)),
              ],
              const Divider(),
              row('Blocked', selection.description, step: 5),
              const Divider(),
              row('Protected today', TimeFormat.minutes(today)),
              row('Protected per week', '${TimeFormat.hours(weekly)} hours'),
              const Divider(),
              row(
                'Strict mode',
                draft.strictMode
                    ? 'On - weakening changes wait ${TimeFormat.delay(draft.cooldownMinutes)}'
                    : 'Off - changes apply immediately',
                step: 6,
              ),
              row('Accountability PIN', pinSet ? 'Set' : 'Not set'),
              const Divider(),
              row(
                'Apple Intelligence',
                ai == null
                    ? 'Checking…'
                    : (ai.isAvailable
                          ? 'Available on this iPhone'
                          : (ai.detail ?? 'Not available')),
              ),
            ],
          ),
        ),
        const SvSectionHeader('Your week'),
        SvCard(child: WeeklyTimeline(schedules: schedules)),
        const SizedBox(height: SvSpacing.md),
        if (draft.problem != null)
          Padding(
            padding: const EdgeInsets.only(bottom: SvSpacing.md),
            child: SvNotice(tone: SvNoticeTone.problem, message: draft.problem!),
          ),
        const SvSectionHeader('Your reason'),
        SvCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Optional. Why does this matter to you? It will be shown on the blocked-app '
                'screen, the moment you reach for an app you chose to leave alone.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: SvSpacing.sm),
              TextFormField(
                key: const Key('first-reason'),
                initialValue: draft.reason,
                maxLength: ShieldMessagesController.maxLength,
                maxLines: 2,
                minLines: 1,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'My reason',
                  hintText: 'More evenings with the kids',
                ),
                onChanged: (value) => ref
                    .read(onboardingDraftProvider.notifier)
                    .update((current) => current.copyWith(reason: value)),
              ),
            ],
          ),
        ),
        const SizedBox(height: SvSpacing.md),
        CheckboxListTile.adaptive(
          key: const Key('confirm-activation'),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: confirmed,
          onChanged: (value) => onConfirmedChanged(value ?? false),
          title: Text(
            draft.strictMode
                ? 'I understand that once active, I cannot remove or shorten this protection '
                      'straight away. Weakening changes wait '
                      '${TimeFormat.delay(draft.cooldownMinutes)}.'
                : 'I understand that the selected apps will be blocked during these hours.',
          ),
        ),
      ],
    );
  }
}
