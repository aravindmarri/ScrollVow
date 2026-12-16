import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../app/routes.dart';
import '../../../core/platform/protection_models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utilities/time_format.dart';
import '../../../shared/widgets/schedule_inputs.dart';
import '../../../shared/widgets/sv_logo.dart';
import '../../../shared/widgets/sv_widgets.dart';
import '../../insights/presentation/insights_controller.dart';
import '../../protection/presentation/change_flow.dart';
import '../../protection/presentation/protection_controllers.dart';
import '../../protection/presentation/recovery.dart';
import '../domain/status_presentation.dart';
import 'today_card.dart';

/// Home: what is true right now, according to the native engine.
class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(protectionStatusProvider);

    return Scaffold(
      appBar: AppBar(
        title: const SvWordmark(fontSize: 26),
        actions: [
          IconButton(
            onPressed: () => ref.read(protectionStatusProvider.notifier).refresh(),
            icon: const Icon(SvIcons.refresh),
            tooltip: 'Check protection now',
          ),
        ],
      ),
      body: RefreshIndicator.adaptive(
        onRefresh: () => ref.read(protectionStatusProvider.notifier).refresh(),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            SvSpacing.md,
            SvSpacing.sm,
            SvSpacing.md,
            SvSpacing.xl,
          ),
          children: switch (status) {
            AsyncData(:final value) => _content(context, ref, value),
            AsyncError(:final error) => [
              // The engine could not be asked, so nothing is claimed.
              const StatusHero(
                presentation: StatusPresentation(
                  tone: StatusTone.problem,
                  title: 'Status unknown',
                  detail: 'ScrollVow could not check its protection engine.',
                ),
              ),
              const SizedBox(height: SvSpacing.md),
              SvFailure(
                error: error,
                onRetry: () => ref.read(protectionStatusProvider.notifier).refresh(),
              ),
            ],
            _ => const [SvLoading(label: 'Checking protection')],
          },
        ),
      ),
    );
  }

  List<Widget> _content(BuildContext context, WidgetRef ref, ProtectionStatus status) {
    final theme = Theme.of(context);
    final now = ref.watch(clockProvider).now();
    final use24Hour = use24HourTime(context);
    final presentation = StatusPresentation.of(status, now: now, use24Hour: use24Hour);
    final insights = ref.watch(insightsProvider).value;
    final authorization = ref.watch(authorizationProvider).value;
    final ai = ref.watch(aiAvailabilityProvider).value;
    final databaseRecovered = ref.watch(databaseRecoveredProvider);
    final statusColors = SvStatusColors.of(context);
    final policy = ref.watch(policyProvider).value;
    final report = status.integrity;

    return [
      StatusHero(key: const Key('status-hero'), presentation: presentation),
      // The way in to protection health: what the status above rests on.
      Padding(
        padding: const EdgeInsets.only(top: SvSpacing.sm),
        child: SvCard(
          padding: EdgeInsets.zero,
          child: ListTile(
            key: const Key('health-link'),
            leading: Icon(
              report.hasCritical ? SvIcons.warning : SvIcons.verified,
              color: report.hasCritical ? statusColors.attention : theme.colorScheme.primary,
            ),
            title: const Text('Protection health'),
            subtitle: Text(switch (report.findings.length) {
              0 => 'Nothing needs attention',
              1 => '1 thing to look at',
              final count => '$count things to look at',
            }),
            trailing: const Icon(SvIcons.chevron),
            onTap: () => context.go(Routes.health),
          ),
        ),
      ),
      for (final issue in StatusPresentation.issues(status, listName: policy?.listName))
        Padding(
          padding: const EdgeInsets.only(top: SvSpacing.sm),
          child: SvNotice(
            tone: issue.blocking ? SvNoticeTone.caution : SvNoticeTone.info,
            message: issue.message,
            action: switch (issue.action) {
              IssueAction.authorize => TextButton(
                onPressed: () => ref.read(authorizationProvider.notifier).request(),
                child: const Text('Allow Screen Time access'),
              ),
              IssueAction.chooseApps => TextButton(
                onPressed: () =>
                    runSelectionChange(context, ref, slot: issue.slot ?? SelectionList.mainSlot),
                child: const Text('Choose what to block'),
              ),
              IssueAction.recheck => TextButton(
                onPressed: () => ref.read(protectionStatusProvider.notifier).refresh(),
                child: const Text('Apply protection again'),
              ),
              IssueAction.reregister => TextButton(
                onPressed: () async {
                  await ref.read(gatewayProvider).registerSchedules();
                  await ref.read(protectionStatusProvider.notifier).refresh();
                },
                child: const Text('Register schedules again'),
              ),
              IssueAction.recover => TextButton(
                onPressed: () => runConfigurationRecovery(context, ref),
                child: const Text('Restore configuration'),
              ),
              IssueAction.none => null,
            },
          ),
        ),
      if (status.budgetSlots.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: SvSpacing.sm),
          child: SvNotice(
            key: const Key('budget-notice'),
            message: _budgetNotice(status.budgetSlots, policy),
          ),
        ),
      if (databaseRecovered)
        const Padding(
          padding: EdgeInsets.only(top: SvSpacing.sm),
          child: SvNotice(
            message:
                'The local history file was damaged and has been rebuilt. Your protection was '
                'not affected; earlier statistics are no longer available.',
          ),
        ),
      if (status.pendingChangeCount > 0)
        Padding(
          padding: const EdgeInsets.only(top: SvSpacing.sm),
          child: SvCard(
            padding: EdgeInsets.zero,
            child: ListTile(
              leading: Icon(SvIcons.pending, color: statusColors.attention),
              title: Text(
                status.pendingChangeCount == 1
                    ? '1 change is waiting to take effect'
                    : '${status.pendingChangeCount} changes are waiting to take effect',
              ),
              trailing: const Icon(SvIcons.chevron),
              onTap: () => context.go(Routes.schedule),
            ),
          ),
        ),
      const SvSectionHeader('Today'),
      const TodayCard(),
      const SizedBox(height: SvSpacing.sm),
      Row(
        children: [
          Expanded(
            child: _StatTile(
              icon: SvIcons.clock,
              label: 'Protected today',
              value: insights == null ? '–' : TimeFormat.minutes(insights.configuredMinutesToday),
              caption: 'scheduled',
            ),
          ),
          const SizedBox(width: SvSpacing.sm),
          Expanded(
            child: _StatTile(
              icon: SvIcons.apps,
              label: 'Blocked items',
              value: '${status.blockedItemCount}',
              caption: 'selected to block',
            ),
          ),
        ],
      ),
      const SizedBox(height: SvSpacing.sm),
      Row(
        children: [
          Expanded(
            child: _StatTile(
              icon: SvIcons.schedule,
              label: 'This week',
              value: insights == null
                  ? '–'
                  : '${TimeFormat.hours(insights.configuredMinutesPerWeek)} h',
              caption: 'scheduled',
            ),
          ),
          const SizedBox(width: SvSpacing.sm),
          Expanded(
            child: _StatTile(
              icon: SvIcons.streak,
              label: 'Streak',
              value: insights == null || !insights.hasHistory ? '–' : '${insights.streakDays}',
              caption: insights?.streakDays == 1 ? 'day intact' : 'days intact',
            ),
          ),
        ],
      ),
      const SizedBox(height: SvSpacing.sm),
      // Sunday evening and Monday, the week just ended in plain words.
      if ((now.weekday == DateTime.sunday && now.hour >= 17) || now.weekday == DateTime.monday) ...[
        SvCard(
          padding: EdgeInsets.zero,
          child: ListTile(
            key: const Key('week-review-home'),
            leading: const ExcludeSemantics(child: Icon(SvIcons.insights)),
            title: const Text('Your week in review'),
            subtitle: const Text('The last seven days beside the seven before'),
            trailing: const Icon(SvIcons.chevron),
            onTap: () => context.go(Routes.weekReview),
          ),
        ),
        const SizedBox(height: SvSpacing.sm),
      ],
      // In the evening, an invitation to decide tomorrow before it starts.
      if (now.hour >= 18) ...[
        SvCard(
          padding: EdgeInsets.zero,
          child: ListTile(
            key: const Key('plan-tomorrow-link'),
            leading: const ExcludeSemantics(child: Icon(SvIcons.schedule)),
            title: const Text('Plan tomorrow'),
            subtitle: const Text('Choose tomorrow\'s focus blocks tonight'),
            trailing: const Icon(SvIcons.chevron),
            onTap: () => context.go(Routes.planTomorrow),
          ),
        ),
        const SizedBox(height: SvSpacing.sm),
      ],
      SvCard(
        padding: EdgeInsets.zero,
        child: ListTile(
          key: const Key('reset-link'),
          leading: const ExcludeSemantics(child: Icon(SvIcons.mindful)),
          title: const Text('Instead of scrolling'),
          subtitle: const Text('Pick something else to do, and note it when you have'),
          trailing: const Icon(SvIcons.chevron),
          onTap: () => context.go(Routes.reset),
        ),
      ),
      const SvSectionHeader('Setup'),
      SvCard(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            _SetupRow(
              icon: SvIcons.shield,
              label: 'Screen Time access',
              value: authorization == null
                  ? 'Checking…'
                  : (authorization.isApproved ? 'Granted' : 'Not granted'),
              good: authorization?.isApproved,
            ),
            const Divider(indent: SvSpacing.md),
            _SetupRow(
              icon: SvIcons.lock,
              label: 'Strict mode',
              value: status.strictMode ? 'On' : 'Off',
              good: status.strictMode,
            ),
            const Divider(indent: SvSpacing.md),
            _SetupRow(
              icon: SvIcons.sparkle,
              label: 'Apple Intelligence',
              value: ai == null
                  ? 'Checking…'
                  : switch (ai.state) {
                      AIAvailabilityState.available => 'Available',
                      AIAvailabilityState.disabledByUser => 'Turned off',
                      AIAvailabilityState.modelNotReady => 'Preparing',
                      _ => 'Not available',
                    },
            ),
          ],
        ),
      ),
      const SizedBox(height: SvSpacing.md),
      Text(
        'Checked ${TimeFormat.moment(status.evaluatedAt, now, use24Hour: use24Hour)}. '
        'Blocking is carried out by iOS and continues when ScrollVow is closed.',
        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        textAlign: TextAlign.center,
      ),
    ];
  }
}

/// The large status block at the top of Home.
class StatusHero extends StatelessWidget {
  const StatusHero({super.key, required this.presentation});

  final StatusPresentation presentation;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = SvStatusColors.of(context);
    final color = switch (presentation.tone) {
      StatusTone.protected => colors.protected,
      StatusTone.active => theme.colorScheme.primary,
      StatusTone.attention => colors.attention,
      StatusTone.problem => colors.problem,
      StatusTone.neutral => colors.neutral,
    };
    final icon = switch (presentation.tone) {
      StatusTone.protected || StatusTone.active => SvIcons.lock,
      StatusTone.attention => SvIcons.warning,
      StatusTone.problem => SvIcons.error,
      StatusTone.neutral => SvIcons.clock,
    };

    return Semantics(
      container: true,
      liveRegion: true,
      label: '${presentation.title}. ${presentation.detail}',
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.all(SvSpacing.lg),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainer,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: color.withValues(alpha: 0.45)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.16),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: color, size: 26),
              ),
              const SizedBox(height: SvSpacing.md),
              Text(
                presentation.title,
                style: theme.textTheme.headlineMedium?.copyWith(color: color),
              ),
              const SizedBox(height: SvSpacing.xs),
              Text(presentation.detail, style: theme.textTheme.bodyLarge),
              if (presentation.footnote != null) ...[
                const SizedBox(height: SvSpacing.sm),
                Text(
                  presentation.footnote!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.icon,
    required this.label,
    required this.value,
    required this.caption,
  });

  final IconData icon;
  final String label;
  final String value;
  final String caption;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return MergeSemantics(
      child: SvCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ExcludeSemantics(
                  child: Icon(icon, size: 18, color: theme.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    label,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: SvSpacing.sm),
            Text(value, style: theme.textTheme.headlineSmall),
            Text(
              caption,
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

class _SetupRow extends StatelessWidget {
  const _SetupRow({required this.icon, required this.label, required this.value, this.good});

  final IconData icon;
  final String label;
  final String value;

  /// `true` shows the value as verified, `false` as needing attention.
  final bool? good;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = SvStatusColors.of(context);
    final color = switch (good) {
      true => colors.protected,
      false => colors.attention,
      null => theme.colorScheme.onSurfaceVariant,
    };
    return ListTile(
      leading: Icon(icon),
      title: Text(label),
      trailing: Text(value, style: theme.textTheme.bodyMedium?.copyWith(color: color)),
    );
  }
}

/// Names the lists whose daily limit iOS reported as reached today. It says
/// what ScrollVow did with the report, not that anything is proven blocked.
String _budgetNotice(List<int> slots, PolicySnapshot? policy) {
  final names = [for (final slot in slots) '“${policy?.listName(slot) ?? 'List $slot'}”'];
  final listed = names.length == 1
      ? names.single
      : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
  return 'Daily limit reached: iOS reported that the time on $listed was used, so ScrollVow '
      'is shielding ${names.length == 1 ? 'it' : 'them'} until midnight.';
}
