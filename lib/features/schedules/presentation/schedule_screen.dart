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
import '../../insights/domain/statistics.dart';
import '../../protection/presentation/change_flow.dart';
import '../../protection/presentation/protection_controllers.dart';
import '../domain/schedule_models.dart';
import '../domain/schedule_validator.dart';
import 'weekly_timeline.dart';

class ScheduleScreen extends ConsumerWidget {
  const ScheduleScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final policy = ref.watch(policyProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Schedule'),
        actions: [
          IconButton(
            onPressed: () => context.go(Routes.scheduleEdit),
            icon: const Icon(SvIcons.add),
            tooltip: 'Add a schedule',
          ),
        ],
      ),
      body: switch (policy) {
        AsyncData(:final value) => _ScheduleBody(policy: value),
        AsyncError(:final error) => Padding(
          padding: const EdgeInsets.all(SvSpacing.md),
          child: SvFailure(error: error, onRetry: () => ref.invalidate(policyProvider)),
        ),
        _ => const SvLoading(label: 'Loading your schedule'),
      },
    );
  }
}

class _ScheduleBody extends ConsumerWidget {
  const _ScheduleBody({required this.policy});

  final PolicySnapshot policy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final now = ref.watch(clockProvider).now();
    final live = policy.rules.liveSchedules;
    final perDay = Statistics.configuredMinutesPerWeekday(live);
    final weekly = perDay.fold(0, (sum, value) => sum + value);
    final activities = ActivityPlanner.activityNames(
      live,
      hasBudgets: policy.budgets.isNotEmpty,
    ).length;

    return RefreshIndicator.adaptive(
      onRefresh: () => ref.read(policyProvider.notifier).refresh(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(SvSpacing.md, 0, SvSpacing.md, SvSpacing.xl),
        children: [
          if (policy.pendingChanges.isNotEmpty) ...[
            const SvSectionHeader('Waiting to take effect'),
            for (final change in policy.pendingChanges)
              Padding(
                padding: const EdgeInsets.only(bottom: SvSpacing.sm),
                child: PendingChangeCard(change: change),
              ),
          ],
          const SvSectionHeader('Your week'),
          SvCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                WeeklyTimeline(schedules: live, highlightDay: now.weekday - 1),
                const SizedBox(height: SvSpacing.md),
                Text(
                  '${TimeFormat.hours(weekly)} protected hours per week · '
                  '${TimeFormat.minutes(perDay[now.weekday - 1])} today',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                if (policy.vows.any((vow) => !vow.isDraft))
                  Padding(
                    padding: const EdgeInsets.only(top: SvSpacing.xs),
                    child: Text(
                      'A vow’s schedules count only on the vow’s days. The preview shows the '
                      'real dates.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                const SizedBox(height: SvSpacing.xs),
                // The week above repeats. The preview is the coming days as
                // they will actually fall, pending changes included.
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const Key('preview-link'),
                    onPressed: () => context.go(Routes.schedulePreview),
                    icon: const Icon(SvIcons.preview, size: 18),
                    label: const Text('Preview the next 7 days'),
                  ),
                ),
              ],
            ),
          ),
          SvSectionHeader(
            'Schedules',
            trailing: TextButton.icon(
              onPressed: () => context.go(Routes.scheduleEdit),
              icon: const Icon(SvIcons.add, size: 18),
              label: const Text('Add'),
            ),
          ),
          if (policy.schedules.isEmpty)
            const SvNotice(
              message: 'No schedules yet. Add one, or start from a ready-made routine below.',
            )
          else
            for (final schedule in policy.schedules)
              Padding(
                padding: const EdgeInsets.only(bottom: SvSpacing.sm),
                child: _ScheduleTile(
                  schedule: schedule,
                  pending: policy.pendingFor('schedule:${schedule.id}'),
                  // Only worth saying when it is not the main list.
                  listName: schedule.listSlot == SelectionList.mainSlot
                      ? null
                      : policy.listName(schedule.listSlot),
                  vowName: schedule.vowId == null ? null : policy.vowWithId(schedule.vowId!)?.name,
                ),
              ),
          if (activities > PolicyLimits.maxMonitoredActivities - 4)
            Padding(
              padding: const EdgeInsets.only(top: SvSpacing.sm),
              child: SvNotice(
                tone: SvNoticeTone.caution,
                message:
                    'These schedules use $activities of the '
                    '${PolicyLimits.maxMonitoredActivities} distinct time windows iOS can monitor. '
                    'Reusing the same start and end times on more days keeps the count down.',
              ),
            ),
          const SvSectionHeader('Blocked during these hours'),
          SvCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(SvIcons.apps),
                  title: Text(policy.selection.description),
                  subtitle: Text(
                    policy.selectionLists.isEmpty
                        ? 'Adding applies at once. Removing follows the change delay.'
                        : 'The main list. Adding applies at once. Removing follows the change '
                              'delay.',
                  ),
                  trailing: const Icon(SvIcons.chevron),
                  onTap: () => runSelectionChange(context, ref),
                ),
                const Divider(indent: SvSpacing.md),
                ListTile(
                  key: const Key('ideas-link'),
                  leading: const Icon(SvIcons.add),
                  title: const Text('Ready-made routines'),
                  subtitle: const Text('Phone-free mornings, dinner, wind-down and more'),
                  trailing: const Icon(SvIcons.chevron),
                  onTap: () => context.go(Routes.routineIdeas),
                ),
                const Divider(indent: SvSpacing.md),
                ListTile(
                  key: const Key('lists-link'),
                  leading: const Icon(SvIcons.lists),
                  title: const Text('Blocked lists'),
                  subtitle: Text(switch (policy.selectionLists.length) {
                    0 => 'Block different things at different times',
                    1 => '1 list besides the main one',
                    final count => '$count lists besides the main one',
                  }),
                  trailing: const Icon(SvIcons.chevron),
                  onTap: () => context.go(Routes.blockedLists),
                ),
                const Divider(indent: SvSpacing.md),
                ListTile(
                  key: const Key('limits-link'),
                  leading: const Icon(SvIcons.clock),
                  title: const Text('Daily limits'),
                  subtitle: Text(switch (policy.budgets.length) {
                    0 => 'Block a list once its daily time is used',
                    1 => '1 list has a daily limit',
                    final count => '$count lists have a daily limit',
                  }),
                  trailing: const Icon(SvIcons.chevron),
                  onTap: () => context.go(Routes.dailyLimits),
                ),
                const Divider(indent: SvSpacing.md),
                ListTile(
                  key: const Key('lifesync-link'),
                  leading: const Icon(SvIcons.schedule),
                  title: const Text('Calendar'),
                  subtitle: const Text('Protect time around events in your calendars'),
                  trailing: const Icon(SvIcons.chevron),
                  onTap: () => context.go(Routes.calendar),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ScheduleTile extends StatelessWidget {
  const _ScheduleTile({required this.schedule, this.pending, this.listName, this.vowName});

  final FocusSchedule schedule;
  final PendingChange? pending;

  /// The name of the blocked list the schedule shields, when it is not the
  /// main one.
  final String? listName;

  /// The name of the vow the schedule belongs to, if any.
  final String? vowName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = SvStatusColors.of(context);
    final use24Hour = use24HourTime(context);

    return SvCard(
      padding: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(SvSpacing.radius),
        // A vow's schedule is edited from the vow, which is where its rules
        // are explained.
        onTap: () => schedule.vowId == null
            ? context.go(Routes.scheduleEdit, extra: schedule)
            : context.go(Routes.vowSchedule(schedule.vowId!), extra: schedule),
        child: Padding(
          padding: const EdgeInsets.all(SvSpacing.md),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(
                child: Icon(
                  SvIcons.forKind(schedule.kind),
                  color: schedule.isEnabled
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: SvSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(schedule.name, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 2),
                    for (final window in schedule.windows)
                      Text(
                        '${Weekdays.describe(window.weekdayMask)} · '
                        '${TimeFormat.range(window.startMinute, window.endMinute, use24Hour: use24Hour)}',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    if (listName != null)
                      Text(
                        'Blocks “$listName”',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    if (vowName != null)
                      Text(
                        'Part of the vow “$vowName”',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    if (!schedule.isEnabled || pending != null) ...[
                      const SizedBox(height: SvSpacing.sm),
                      Wrap(
                        spacing: SvSpacing.sm,
                        runSpacing: SvSpacing.xs,
                        children: [
                          if (!schedule.isEnabled) SvPill(label: 'Paused', color: status.neutral),
                          if (pending != null)
                            SvPill(
                              label: 'Change pending',
                              color: status.attention,
                              icon: SvIcons.pending,
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const ExcludeSemantics(child: Icon(SvIcons.chevron)),
            ],
          ),
        ),
      ),
    );
  }
}

/// A change that is waiting out the strict-mode delay.
class PendingChangeCard extends ConsumerWidget {
  const PendingChangeCard({super.key, required this.change});

  final PendingChange change;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final status = SvStatusColors.of(context);
    final now = ref.watch(clockProvider).now();
    final when = TimeFormat.moment(change.effectiveAt, now, use24Hour: use24HourTime(context));

    return SvCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ExcludeSemantics(child: Icon(SvIcons.pending, color: status.attention, size: 20)),
              const SizedBox(width: SvSpacing.sm),
              Expanded(child: Text(change.summary, style: theme.textTheme.titleSmall)),
            ],
          ),
          const SizedBox(height: SvSpacing.sm),
          Text(
            change.isReady
                ? 'The wait is over. It is applied the next time ScrollVow checks protection.'
                : 'Takes effect $when (${TimeFormat.until(change.effectiveAt, now)}). Until then '
                      'nothing changes.',
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: SvSpacing.sm),
          Semantics(
            label: '${(change.progress * 100).round()} percent of the wait has passed',
            child: LinearProgressIndicator(
              value: change.progress,
              minHeight: 4,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: SvSpacing.xs),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (change.isReady)
                TextButton(
                  onPressed: () => ref.read(protectionStatusProvider.notifier).refresh(),
                  child: const Text('Apply now'),
                ),
              TextButton(
                onPressed: () async {
                  await ref.read(policyProvider.notifier).cancelPending(change.id);
                  if (context.mounted) {
                    showSvSnack(context, 'Request cancelled. Nothing was changed.');
                  }
                },
                child: const Text('Cancel request'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
