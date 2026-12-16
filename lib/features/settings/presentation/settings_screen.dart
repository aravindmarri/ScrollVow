import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../app/routes.dart';
import '../../../core/platform/protection_models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utilities/time_format.dart';
import '../../../shared/widgets/schedule_inputs.dart';
import '../../../shared/widgets/sv_widgets.dart';
import '../../accountability/presentation/pin_sheets.dart';
import '../../ai_assistant/presentation/intelligence_switch.dart';
import '../../protection/presentation/change_flow.dart';
import '../../protection/presentation/protection_controllers.dart';
import '../../schedules/domain/schedule_validator.dart';
import 'preferences_controller.dart';
import 'shield_messages_controller.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(SvSpacing.md, 0, SvSpacing.md, SvSpacing.xl),
        children: const [
          SvSectionHeader('Protection'),
          _ProtectionSection(),
          SvSectionHeader('Accountability'),
          _AccountabilitySection(),
          SvSectionHeader('Shield message'),
          _ShieldMessagesSection(),
          SvSectionHeader('On-device intelligence'),
          _IntelligenceSection(),
          SvSectionHeader('Reminders and appearance'),
          _GeneralSection(),
          SvSectionHeader('Diagnostics'),
          _DiagnosticsSection(),
          SvSectionHeader('About'),
          _AboutSection(),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Protection
// ---------------------------------------------------------------------------
class _ProtectionSection extends ConsumerWidget {
  const _ProtectionSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final policy = ref.watch(policyProvider).value;
    if (policy == null) return const SvLoading();
    final now = ref.watch(clockProvider).now();
    final use24Hour = use24HourTime(context);

    String? pendingNote(String targetKey) {
      final pending = policy.pendingFor(targetKey);
      if (pending == null) return null;
      return 'Change pending: ${pending.summary.toLowerCase()} from '
          '${TimeFormat.moment(pending.effectiveAt, now, use24Hour: use24Hour)}.';
    }

    return SvCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          SwitchListTile.adaptive(
            secondary: const Icon(SvIcons.lock),
            title: const Text('Strict mode'),
            subtitle: Text(
              pendingNote('strictMode') ??
                  (policy.strictMode
                      ? 'Weakening changes wait before they apply. Turning this off waits too.'
                      : 'Off: changes apply immediately.'),
            ),
            value: policy.strictMode,
            onChanged: (value) => runPolicyChange(
              context,
              ref,
              PolicyChangeRequest.setStrictMode(enabled: value),
              description: value ? 'Turn on strict mode' : 'Turn off strict mode',
            ),
          ),
          const Divider(indent: SvSpacing.md),
          ListTile(
            leading: const Icon(SvIcons.pending),
            title: const Text('Delay before a weakening change'),
            subtitle: Text(pendingNote('cooldown') ?? TimeFormat.delay(policy.cooldownMinutes)),
            trailing: const Icon(SvIcons.chevron),
            onTap: () async {
              final chosen = await _chooseDelay(context, policy.cooldownMinutes);
              if (chosen == null || chosen == policy.cooldownMinutes || !context.mounted) return;
              await runPolicyChange(
                context,
                ref,
                PolicyChangeRequest.setCooldownMinutes(chosen),
                description: 'Change the delay to ${TimeFormat.delay(chosen)}',
              );
            },
          ),
          const Divider(indent: SvSpacing.md),
          ListTile(
            leading: const Icon(SvIcons.apps),
            title: const Text('Blocked apps and websites'),
            subtitle: Text(pendingNote('selection') ?? policy.selection.description),
            trailing: const Icon(SvIcons.chevron),
            onTap: () => runSelectionChange(context, ref),
          ),
          const Divider(indent: SvSpacing.md),
          SwitchListTile.adaptive(
            secondary: const Icon(SvIcons.shield),
            title: const Text('Refuse app deletion during protected hours'),
            subtitle: Text(
              pendingNote('denyAppRemoval') ??
                  'Experimental. Affects every app while a window is active; iOS may not honour it '
                      'for individual accounts.',
            ),
            value: policy.denyAppRemoval,
            onChanged: (value) => runPolicyChange(
              context,
              ref,
              PolicyChangeRequest.setDenyAppRemoval(enabled: value),
              description: value ? 'Refuse app deletion' : 'Allow app deletion',
            ),
          ),
          const Divider(indent: SvSpacing.md),
          ListTile(
            key: const Key('vowkeys-link'),
            leading: const Icon(SvIcons.vowKey),
            title: const Text('VowKeys'),
            subtitle: const Text('An NFC tag or QR code to scan before weakening protection'),
            trailing: const Icon(SvIcons.chevron),
            onTap: () => context.go(Routes.vowKeys),
          ),
          const Divider(indent: SvSpacing.md),
          ListTile(
            key: const Key('history-link'),
            leading: const Icon(SvIcons.clock),
            title: const Text('Change history'),
            subtitle: const Text('What was changed, what waited and what was cancelled'),
            trailing: const Icon(SvIcons.chevron),
            onTap: () => context.go(Routes.history),
          ),
        ],
      ),
    );
  }

  Future<int?> _chooseDelay(BuildContext context, int current) => showModalBottomSheet<int>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(SvSpacing.md, 0, SvSpacing.md, SvSpacing.sm),
            child: Text(
              'A longer delay applies at once. A shorter one waits out the current delay first.',
              style: Theme.of(sheetContext).textTheme.bodyMedium,
            ),
          ),
          for (final minutes in PolicyLimits.cooldownChoices)
            ListTile(
              title: Text(TimeFormat.delay(minutes)),
              trailing: minutes == current ? const Icon(SvIcons.check) : null,
              onTap: () => Navigator.of(sheetContext).pop(minutes),
            ),
        ],
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// Accountability
// ---------------------------------------------------------------------------
class _AccountabilitySection extends ConsumerWidget {
  const _AccountabilitySection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(accountabilityProvider).value;
    if (status == null) return const SvLoading();
    final now = ref.watch(clockProvider).now();
    final resetAt = status.resetEffectiveAt;

    return SvCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          ListTile(
            key: const Key('partner-pin'),
            leading: const Icon(SvIcons.partner),
            title: Text(status.usesPartnerCodes ? 'Partner PIN instead of codes' : 'Partner PIN'),
            subtitle: Text(
              status.usesPartnerCodes
                  ? 'Your partner would type a PIN on this iPhone instead of reading you a code.'
                  : status.isPinSet
                  ? 'Set. Weakening changes need this PIN before they can be requested.'
                  : 'Not set. A trusted person types a PIN here when you want to weaken protection.',
            ),
            trailing: const Icon(SvIcons.chevron),
            onTap: () => showPinSetupSheet(context, isChange: status.isPinSet),
          ),
          const Divider(indent: SvSpacing.md),
          ListTile(
            key: const Key('partner-codes'),
            leading: const Icon(SvIcons.pin),
            title: const Text('Partner codes'),
            subtitle: Text(
              status.usesPartnerCodes
                  ? 'Set. Weakening changes need the code your partner\'s authenticator app '
                        'shows. Tap to move to a new phone or a new partner.'
                  : 'Your partner adds ScrollVow to their own authenticator app once, in person, '
                        'then approves changes by reading you a code, from anywhere.',
            ),
            trailing: const Icon(SvIcons.chevron),
            onTap: () => _setUpPartnerCodes(context, ref, status),
          ),
          if (status.isPinSet) ...[
            const Divider(indent: SvSpacing.md),
            ListTile(
              key: const Key('approvals-link'),
              leading: const Icon(SvIcons.clock),
              title: const Text('Approval history'),
              subtitle: const Text('Every time your partner\'s approval was asked for'),
              trailing: const Icon(SvIcons.chevron),
              onTap: () => context.go(Routes.approvals),
            ),
          ],
          if (status.lockoutSeconds > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(SvSpacing.md, 0, SvSpacing.md, SvSpacing.sm),
              child: SvNotice(
                tone: SvNoticeTone.caution,
                message:
                    'PIN entry is paused for about ${(status.lockoutSeconds / 60).ceil()} min after '
                    'too many incorrect attempts.',
              ),
            ),
          if (status.isPinSet) ...[
            const Divider(indent: SvSpacing.md),
            ListTile(
              leading: const Icon(SvIcons.delete),
              title: Text(status.usesPartnerCodes ? 'Remove partner codes' : 'Remove the PIN'),
              subtitle: Text(
                status.usesPartnerCodes
                    ? 'Needs a code from your partner, then follows the change delay.'
                    : 'Needs the current PIN, then follows the change delay.',
              ),
              onTap: () => runPolicyChange(
                context,
                ref,
                const PolicyChangeRequest.removeAccountabilityPin(),
                description: 'Remove the accountability PIN',
              ),
            ),
            const Divider(indent: SvSpacing.md),
            ListTile(
              leading: const Icon(SvIcons.pin),
              title: Text(
                status.usesPartnerCodes ? 'No way to reach your partner' : 'Forgotten PIN',
              ),
              subtitle: Text(
                status.resetPending && resetAt != null
                    ? 'A reset is under way and completes '
                          '${TimeFormat.moment(resetAt, now, use24Hour: use24HourTime(context))}. '
                          'The PIN stays in force until then.'
                    : status.usesPartnerCodes
                    ? 'Start a reset. It needs no code but always waits at least 72 hours.'
                    : 'Start a reset. It needs no PIN but always waits at least 72 hours.',
              ),
              onTap: status.resetPending
                  ? null
                  : () => runPolicyChange(
                      context,
                      ref,
                      const PolicyChangeRequest.resetAccountabilityPin(),
                      description: 'Reset the forgotten accountability PIN',
                    ),
            ),
          ],
        ],
      ),
    );
  }
}

Future<void> _setUpPartnerCodes(
  BuildContext context,
  WidgetRef ref,
  AccountabilityStatus status,
) async {
  String? current;
  if (status.isPinSet) {
    current = await showPinEntrySheet(
      context,
      reason: 'Your partner enters their current PIN to switch to codes.',
      partnerCodes: status.usesPartnerCodes,
    );
    if (current == null || !context.mounted) return;
  }
  final PinOperationResult result;
  try {
    result = await ref.read(gatewayProvider).setUpPartnerCodes(currentPin: current);
  } on Object catch (error) {
    if (context.mounted) showSvSnack(context, SvFailure.describe(error));
    return;
  }
  ref.invalidate(accountabilityProvider);
  if (!context.mounted) return;
  switch (result.result) {
    case PinResult.success:
      showSvSnack(context, 'Partner codes are set up.');
    case PinResult.cancelled:
      break;
    default:
      showSvSnack(context, result.message ?? 'Nothing was changed.');
  }
}

// ---------------------------------------------------------------------------
// Shield message
// ---------------------------------------------------------------------------
class _ShieldMessagesSection extends ConsumerStatefulWidget {
  const _ShieldMessagesSection();

  @override
  ConsumerState<_ShieldMessagesSection> createState() => _ShieldMessagesSectionState();
}

class _ShieldMessagesSectionState extends ConsumerState<_ShieldMessagesSection> {
  final _goal = TextEditingController();
  final _custom = TextEditingController();
  bool _goalLoaded = false;
  bool _suggesting = false;
  List<String> _suggestions = const [];
  String? _note;

  @override
  void dispose() {
    _goal.dispose();
    _custom.dispose();
    super.dispose();
  }

  Future<void> _suggest() async {
    final goal = _goal.text.trim();
    if (goal.isEmpty) {
      setState(() => _note = 'Write a sentence about what you are protecting time for first.');
      return;
    }
    final gateway = ref.read(gatewayProvider);
    final logger = ref.read(loggerProvider);
    setState(() {
      _suggesting = true;
      _note = null;
    });
    List<String> suggestions;
    try {
      suggestions = await gateway.generateEncouragements(goal);
    } on Object catch (error) {
      logger.failure('ai', 'encouragements', error);
      suggestions = const [];
    }
    if (!mounted) return;
    setState(() {
      _suggesting = false;
      _suggestions = suggestions;
      _note = suggestions.isEmpty
          ? 'No suggestions could be generated. You can write your own.'
          : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Here, the messages for any time. A vow's own are on its page.
    final messages = [
      for (final message in ref.watch(shieldMessagesProvider).value ?? const <ShieldMessage>[])
        if (message.vowId == null) message,
    ];
    final preferences = ref.watch(preferencesProvider).value;
    final aiAvailable = ref.watch(aiAvailabilityProvider).value?.isAvailable ?? false;
    final controller = ref.read(shieldMessagesProvider.notifier);
    if (!_goalLoaded && preferences != null) {
      _goalLoaded = true;
      final stored = preferences.goalText ?? '';
      // Not during build: the field is already listening to the controller.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _goal.text = stored;
      });
    }

    return SvCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'A line of your own on the blocked screen. Only lines you approve here are ever '
            'shown, and nothing is generated when a blocked app is opened.',
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: SvSpacing.md),
          TextField(
            controller: _goal,
            maxLength: 160,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'What are you protecting this time for?',
              counterText: '',
            ),
            onSubmitted: (value) => ref.read(preferencesProvider.notifier).setGoal(value),
            onTapOutside: (_) => ref.read(preferencesProvider.notifier).setGoal(_goal.text),
          ),
          const SizedBox(height: SvSpacing.md),
          for (final message in messages)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(message.text),
              trailing: IconButton(
                onPressed: () => controller.remove(message),
                icon: const Icon(SvIcons.close),
                tooltip: 'Remove this message',
              ),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  controller: _custom,
                  maxLength: ShieldMessagesController.maxLength,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(labelText: 'Add your own', counterText: ''),
                ),
              ),
              const SizedBox(width: SvSpacing.sm),
              IconButton.filledTonal(
                onPressed: () async {
                  final added = await controller.approve(_custom.text, fromModel: false);
                  if (added) _custom.clear();
                },
                icon: const Icon(SvIcons.add),
                tooltip: 'Add message',
              ),
            ],
          ),
          if (aiAvailable) ...[
            const SizedBox(height: SvSpacing.sm),
            TextButton.icon(
              onPressed: _suggesting ? null : _suggest,
              icon: const Icon(SvIcons.sparkle, size: 18),
              label: Text(_suggesting ? 'Thinking…' : 'Suggest messages on device'),
            ),
          ],
          for (final suggestion in _suggestions)
            if (!messages.any((message) => message.text == suggestion))
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(suggestion),
                subtitle: const Text('Suggested on device'),
                trailing: TextButton(
                  onPressed: () => controller.approve(suggestion, fromModel: true),
                  child: const Text('Use'),
                ),
              ),
          if (_note != null) Text(_note!, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// On-device intelligence
// ---------------------------------------------------------------------------
class _IntelligenceSection extends StatelessWidget {
  const _IntelligenceSection();

  @override
  Widget build(BuildContext context) =>
      const SvCard(padding: EdgeInsets.zero, child: IntelligenceSwitch());
}

// ---------------------------------------------------------------------------
// Reminders and appearance
// ---------------------------------------------------------------------------
class _GeneralSection extends ConsumerWidget {
  const _GeneralSection();

  static const List<int> _reminderChoices = [0, 5, 10, 15, 30];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preferences = ref.watch(preferencesProvider).value ?? const Preferences();
    final controller = ref.read(preferencesProvider.notifier);

    return SvCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const ExcludeSemantics(child: Icon(SvIcons.bell)),
              const SizedBox(width: SvSpacing.md),
              Expanded(
                child: Text(
                  'Remind me before protection starts',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: SvSpacing.sm),
          Wrap(
            spacing: SvSpacing.sm,
            runSpacing: SvSpacing.sm,
            children: [
              for (final minutes in _reminderChoices)
                ChoiceChip(
                  label: Text(minutes == 0 ? 'Off' : '$minutes min'),
                  selected: preferences.reminderMinutes == minutes,
                  onSelected: (_) async {
                    final accepted = await controller.setReminderMinutes(minutes);
                    if (!accepted && context.mounted) {
                      showSvSnack(
                        context,
                        'Notifications are turned off for ScrollVow in the Settings app.',
                      );
                    }
                  },
                ),
            ],
          ),
          const Divider(height: SvSpacing.xl),
          Row(
            children: [
              const ExcludeSemantics(child: Icon(SvIcons.theme)),
              const SizedBox(width: SvSpacing.md),
              Expanded(child: Text('Appearance', style: Theme.of(context).textTheme.titleSmall)),
            ],
          ),
          const SizedBox(height: SvSpacing.sm),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<ThemeMode>(
              segments: const [
                ButtonSegment(value: ThemeMode.system, label: Text('System')),
                ButtonSegment(value: ThemeMode.light, label: Text('Light')),
                ButtonSegment(value: ThemeMode.dark, label: Text('Dark')),
              ],
              selected: {preferences.themeMode},
              showSelectedIcon: false,
              onSelectionChanged: (selection) => controller.setThemeMode(selection.first),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Diagnostics
// ---------------------------------------------------------------------------
class _DiagnosticsSection extends ConsumerWidget {
  const _DiagnosticsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preferences = ref.watch(preferencesProvider).value ?? const Preferences();

    return SvCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          SwitchListTile.adaptive(
            secondary: const Icon(SvIcons.bug),
            title: const Text('Developer diagnostics'),
            subtitle: const Text(
              'Off by default. Keeps a small local log of technical events - never PINs, app '
              'choices, schedule details or anything you type.',
            ),
            value: preferences.diagnosticsEnabled,
            onChanged: (value) =>
                ref.read(preferencesProvider.notifier).setDiagnosticsEnabled(enabled: value),
          ),
          const Divider(indent: SvSpacing.md),
          ListTile(
            leading: const Icon(SvIcons.share),
            title: const Text('Share diagnostics'),
            subtitle: const Text('Opens the share sheet. Nothing is sent unless you send it.'),
            onTap: () async {
              try {
                await ref.read(gatewayProvider).exportDiagnostics();
              } on Object catch (error) {
                if (context.mounted) showSvSnack(context, SvFailure.describe(error));
              }
            },
          ),
          const Divider(indent: SvSpacing.md),
          ListTile(
            leading: const Icon(SvIcons.verified),
            title: const Text('Check local database'),
            onTap: () async {
              final problems = await ref.read(databaseProvider).integrityProblems();
              if (!context.mounted) return;
              showSvSnack(
                context,
                problems.isEmpty
                    ? 'The local database is healthy.'
                    : 'Problems found: ${problems.length}. Restart ScrollVow to rebuild it.',
              );
            },
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// About
// ---------------------------------------------------------------------------
class _AboutSection extends ConsumerWidget {
  const _AboutSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final environment = ref.watch(environmentProvider);

    return SvCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          ListTile(
            leading: const Icon(SvIcons.info),
            title: const Text('What ScrollVow cannot do'),
            subtitle: const Text('Honest limits of blocking on iOS'),
            trailing: const Icon(SvIcons.chevron),
            onTap: () => context.go(Routes.limitations),
          ),
          const Divider(indent: SvSpacing.md),
          ListTile(
            key: const Key('backup-link'),
            leading: const Icon(SvIcons.lock),
            title: const Text('Back up'),
            subtitle: const Text('An encrypted file you keep, for a new phone or a reinstall'),
            trailing: const Icon(SvIcons.chevron),
            onTap: () => context.go(Routes.backup),
          ),
          const Divider(indent: SvSpacing.md),
          ListTile(
            key: const Key('shortcuts-link'),
            leading: const Icon(SvIcons.sparkle),
            title: const Text('Shortcuts and Siri'),
            subtitle: const Text('Start protection from an automation, never end it'),
            trailing: const Icon(SvIcons.chevron),
            onTap: () => context.go(Routes.shortcuts),
          ),
          const Divider(indent: SvSpacing.md),
          ListTile(
            leading: const Icon(SvIcons.privacy),
            title: const Text('Privacy'),
            trailing: const Icon(SvIcons.chevron),
            onTap: () => context.go(Routes.privacy),
          ),
          const Divider(indent: SvSpacing.md),
          ListTile(
            leading: const Icon(SvIcons.refresh),
            title: const Text('Recovery and help'),
            trailing: const Icon(SvIcons.chevron),
            onTap: () => context.go(Routes.recovery),
          ),
          const Divider(indent: SvSpacing.md),
          ListTile(
            leading: const Icon(SvIcons.web),
            title: const Text('Open-source licences'),
            trailing: const Icon(SvIcons.chevron),
            onTap: () => showLicensePage(
              context: context,
              applicationName: 'ScrollVow',
              applicationVersion: environment.appVersion,
            ),
          ),
          const Divider(indent: SvSpacing.md),
          ListTile(
            title: const Text('Version'),
            trailing: Text('${environment.appVersion} (${environment.buildNumber})'),
            subtitle: const Text('Free and open source under the MIT licence'),
          ),
        ],
      ),
    );
  }
}
