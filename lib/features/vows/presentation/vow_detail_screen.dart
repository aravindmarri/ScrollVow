import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../../core/platform/protection_models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utilities/time_format.dart';
import '../../../shared/widgets/schedule_inputs.dart';
import '../../../shared/widgets/sv_widgets.dart';
import '../../history/presentation/change_history_screen.dart';
import '../../protection/presentation/protection_controllers.dart';
import '../../schedules/domain/schedule_models.dart';
import '../../schedules/presentation/schedule_screen.dart';
import '../domain/vow_presentation.dart';
import 'vow_actions.dart';
import 'vow_reflection.dart';
import 'vows_screen.dart';

/// One vow: where it stands, its schedules, what is waiting, and what can be
/// done with it in its state.
class VowDetailScreen extends ConsumerWidget {
  const VowDetailScreen({super.key, required this.vowId});

  final String vowId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final policy = ref.watch(policyProvider);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: () => context.go(Routes.vows),
          icon: const Icon(SvIcons.back),
          tooltip: 'Back',
        ),
        title: const Text('Vow'),
      ),
      body: switch (policy) {
        AsyncData(:final value) => switch (value.vowWithId(vowId)) {
          final Vow vow => _VowBody(policy: value, vow: vow),
          null => const Padding(
            padding: EdgeInsets.all(SvSpacing.md),
            child: SvNotice(message: 'This vow no longer exists.'),
          ),
        },
        AsyncError(:final error) => Padding(
          padding: const EdgeInsets.all(SvSpacing.md),
          child: SvFailure(error: error, onRetry: () => ref.invalidate(policyProvider)),
        ),
        _ => const SvLoading(label: 'Loading the vow'),
      },
    );
  }
}

class _VowBody extends ConsumerWidget {
  const _VowBody({required this.policy, required this.vow});

  final PolicySnapshot policy;
  final Vow vow;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final state = policy.stateOf(vow);
    final today = policy.today;
    final schedules = policy.schedulesOf(vow.id);
    final fraction = VowPresentation.fraction(vow, today);
    final scheduleKeys = {for (final schedule in schedules) 'schedule:${schedule.id}'};
    final waiting = [
      for (final change in policy.pendingChanges)
        if (change.targetKey == 'vow:${vow.id}' || scheduleKeys.contains(change.targetKey)) change,
    ];
    final canAddSchedules = !state.isFinished;
    final muted = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    return RefreshIndicator.adaptive(
      onRefresh: () => ref.read(policyProvider.notifier).refresh(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(SvSpacing.md, SvSpacing.sm, SvSpacing.md, SvSpacing.xl),
        children: [
          SvCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    ExcludeSemantics(
                      child: Icon(vowModeIcon(vow.mode), color: theme.colorScheme.primary),
                    ),
                    const SizedBox(width: SvSpacing.sm),
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(vow.name, style: theme.textTheme.titleLarge),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: SvSpacing.sm),
                Wrap(
                  spacing: SvSpacing.sm,
                  runSpacing: SvSpacing.xs,
                  children: [
                    VowStatePill(state: state),
                    SvPill(label: vow.mode.displayName, color: theme.colorScheme.primary),
                  ],
                ),
                const SizedBox(height: SvSpacing.md),
                Text(
                  VowPresentation.progress(vow, state, today),
                  key: const Key('vow-progress'),
                  style: theme.textTheme.titleMedium,
                ),
                Text(VowPresentation.period(vow), style: muted),
                if (fraction != null && !state.isFinished) ...[
                  const SizedBox(height: SvSpacing.sm),
                  Semantics(
                    label: '${(fraction * 100).round()} percent of the vow has passed',
                    child: LinearProgressIndicator(
                      value: fraction,
                      minHeight: 6,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ],
                const SizedBox(height: SvSpacing.md),
                Text(VowPresentation.rule(vow), style: theme.textTheme.bodyMedium),
                if (vow.motivation.isNotEmpty) ...[
                  const SizedBox(height: SvSpacing.md),
                  Text('Why it matters', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 2),
                  Text(vow.motivation, key: const Key('vow-motivation'), style: muted),
                ],
              ],
            ),
          ),
          if (waiting.isNotEmpty) ...[
            const SvSectionHeader('Waiting to take effect'),
            for (final change in waiting)
              Padding(
                padding: const EdgeInsets.only(bottom: SvSpacing.sm),
                child: PendingChangeCard(change: change),
              ),
          ],
          SvSectionHeader(
            'Schedules',
            trailing: canAddSchedules
                ? TextButton.icon(
                    key: const Key('add-vow-schedule'),
                    onPressed: () => context.go(Routes.vowSchedule(vow.id)),
                    icon: const Icon(SvIcons.add, size: 18),
                    label: const Text('Add'),
                  )
                : null,
          ),
          if (schedules.isEmpty && vow.archivedSchedules.isEmpty)
            SvNotice(
              tone: vow.isDraft ? SvNoticeTone.caution : SvNoticeTone.info,
              message: vow.isDraft
                  ? 'Add at least one schedule. A vow holds the hours its schedules name.'
                  : 'This vow has no schedules.',
            ),
          for (final schedule in schedules)
            Padding(
              padding: const EdgeInsets.only(bottom: SvSpacing.sm),
              child: _VowScheduleTile(
                schedule: schedule,
                editable: canAddSchedules,
                onTap: () => context.go(Routes.vowSchedule(vow.id), extra: schedule),
              ),
            ),
          for (final schedule in vow.archivedSchedules)
            Padding(
              padding: const EdgeInsets.only(bottom: SvSpacing.sm),
              child: _VowScheduleTile(schedule: schedule, editable: false),
            ),
          const SizedBox(height: SvSpacing.lg),
          ..._actions(context, ref, state),
          if (!vow.isDraft) ...[
            const SvSectionHeader('Milestones'),
            VowMilestones(vow: vow, state: state, today: today),
          ],
          if (!state.isFinished) ...[
            const SvSectionHeader('Messages from you'),
            FutureMeSection(vow: vow),
          ],
          const SvSectionHeader('Journal'),
          VowJournalSection(vow: vow),
          ..._history(context, ref),
        ],
      ),
    );
  }

  /// What has been asked of this vow and its schedules, newest first.
  List<Widget> _history(BuildContext context, WidgetRef ref) {
    final records = ref.watch(changeHistoryProvider).value ?? const <ChangeRecord>[];
    final keys = {
      'vow:${vow.id}',
      for (final schedule in [...policy.schedulesOf(vow.id), ...vow.archivedSchedules])
        'schedule:${schedule.id}',
    };
    final mine = [
      for (final record in records)
        if (keys.contains(record.targetKey)) record,
    ];
    if (mine.isEmpty) return const [];
    return [
      const SizedBox(height: SvSpacing.md),
      ...ChangeHistoryList.entries(context, ref, mine.take(20).toList()),
    ];
  }

  List<Widget> _actions(BuildContext context, WidgetRef ref, VowState state) {
    final problem = SvStatusColors.of(context).problem;
    final edit = OutlinedButton.icon(
      key: const Key('edit-vow'),
      onPressed: () => context.go(Routes.vowEdit(vow.id)),
      icon: const Icon(SvIcons.edit),
      label: const Text('Edit'),
    );
    final delete = TextButton(
      key: const Key('delete-vow'),
      onPressed: () async {
        if (await VowActions.delete(context, ref, vow) && context.mounted) {
          context.go(Routes.vows);
        }
      },
      style: TextButton.styleFrom(foregroundColor: problem),
      child: Text(vow.isDraft ? 'Delete draft' : 'Delete'),
    );
    switch (state) {
      case VowState.draft:
        final enabled = policy.schedulesOf(vow.id).any((schedule) => schedule.isEnabled);
        return [
          FilledButton.icon(
            key: const Key('make-this-vow'),
            onPressed: enabled ? () => VowActions.make(context, ref, vow) : null,
            icon: const Icon(SvIcons.vow),
            label: const Text('Make this vow'),
          ),
          const SizedBox(height: SvSpacing.sm),
          edit,
          const SizedBox(height: SvSpacing.sm),
          delete,
        ];
      case VowState.scheduled:
      case VowState.active:
      case VowState.changePending:
        return [
          edit,
          const SizedBox(height: SvSpacing.sm),
          TextButton(
            key: const Key('end-vow'),
            onPressed: () => VowActions.endEarly(context, ref, vow),
            style: TextButton.styleFrom(foregroundColor: problem),
            child: const Text('End early'),
          ),
        ];
      case VowState.recoveryPending:
        return [
          const SvNotice(
            message:
                'Ending this vow early is waiting. Cancel the request above to keep the vow as '
                'it is.',
          ),
        ];
      case VowState.completed:
      case VowState.interrupted:
        return [delete];
    }
  }
}

class _VowScheduleTile extends StatelessWidget {
  const _VowScheduleTile({required this.schedule, required this.editable, this.onTap});

  final FocusSchedule schedule;
  final bool editable;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final use24Hour = use24HourTime(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return SvCard(
      padding: EdgeInsets.zero,
      child: ListTile(
        key: Key('vow-schedule-${schedule.id}'),
        leading: ExcludeSemantics(child: Icon(SvIcons.forKind(schedule.kind))),
        title: Text(schedule.name),
        subtitle: Text(
          [
            for (final window in schedule.windows)
              '${Weekdays.describe(window.weekdayMask)} · '
                  '${TimeFormat.range(window.startMinute, window.endMinute, use24Hour: use24Hour)}',
            if (!schedule.isEnabled) 'Paused',
          ].join('\n'),
          style: muted,
        ),
        trailing: editable ? const ExcludeSemantics(child: Icon(SvIcons.chevron)) : null,
        onTap: editable ? onTap : null,
      ),
    );
  }
}
