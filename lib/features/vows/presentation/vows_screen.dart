import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../../core/platform/protection_models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/sv_widgets.dart';
import '../../protection/presentation/protection_controllers.dart';
import '../domain/vow_presentation.dart';

/// Every vow, grouped by where it stands, with a way to make a new one or to
/// start a focus session.
class VowsScreen extends ConsumerWidget {
  const VowsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final policy = ref.watch(policyProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Vows'),
        actions: [
          IconButton(
            key: const Key('new-vow'),
            onPressed: () => context.go(Routes.vowNew),
            icon: const Icon(SvIcons.add),
            tooltip: 'Make a vow',
          ),
        ],
      ),
      body: switch (policy) {
        AsyncData(:final value) => _VowsBody(policy: value),
        AsyncError(:final error) => Padding(
          padding: const EdgeInsets.all(SvSpacing.md),
          child: SvFailure(error: error, onRetry: () => ref.invalidate(policyProvider)),
        ),
        _ => const SvLoading(label: 'Loading your vows'),
      },
    );
  }
}

class _VowsBody extends ConsumerWidget {
  const _VowsBody({required this.policy});

  final PolicySnapshot policy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    List<Vow> inStates(Set<VowState> states) => [
      for (final vow in policy.vows)
        if (states.contains(policy.stateOf(vow))) vow,
    ];
    final current = inStates({VowState.active, VowState.changePending, VowState.recoveryPending});
    final later = inStates({VowState.scheduled});
    final drafts = inStates({VowState.draft});
    final finished = inStates({VowState.completed, VowState.interrupted});

    Widget section(String title, List<Vow> vows) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SvSectionHeader(title),
        for (final vow in vows)
          Padding(
            padding: const EdgeInsets.only(bottom: SvSpacing.sm),
            child: VowTile(vow: vow, state: policy.stateOf(vow), today: policy.today),
          ),
      ],
    );

    return RefreshIndicator.adaptive(
      onRefresh: () => ref.read(policyProvider.notifier).refresh(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(SvSpacing.md, 0, SvSpacing.md, SvSpacing.xl),
        children: [
          const SizedBox(height: SvSpacing.sm),
          if (policy.vows.isEmpty)
            const SvNotice(
              title: 'Commit to a stretch of days',
              message:
                  'A vow holds chosen schedules for a number of days, or until you end it. You '
                  'choose how strict it is: Mindful lets you change it at once, Focus can make '
                  'changes wait, and Vow always makes anything that weakens it wait. Adding '
                  'protection always applies at once.',
            ),
          const SizedBox(height: SvSpacing.sm),
          FilledButton.icon(
            key: const Key('make-vow'),
            onPressed: () => context.go(Routes.vowNew),
            icon: const Icon(SvIcons.vow),
            label: const Text('Make a vow'),
          ),
          const SizedBox(height: SvSpacing.sm),
          OutlinedButton.icon(
            key: const Key('focus-session'),
            onPressed: () => context.go(Routes.focusSession),
            icon: const Icon(SvIcons.focus),
            label: const Text('Focus now'),
          ),
          const SizedBox(height: SvSpacing.sm),
          OutlinedButton.icon(
            key: const Key('plan-tomorrow'),
            onPressed: () => context.go(Routes.planTomorrow),
            icon: const Icon(SvIcons.schedule),
            label: const Text('Plan tomorrow'),
          ),
          if (current.isNotEmpty) section('In force', current),
          if (later.isNotEmpty) section('Starting later', later),
          if (drafts.isNotEmpty) section('Drafts', drafts),
          if (finished.isNotEmpty) section('Finished', finished),
          const SizedBox(height: SvSpacing.lg),
          Text(
            '“In force” means the vow’s rules apply. Whether iOS is blocking something right '
            'now is shown on Home.',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

/// One vow in a list: its name, mode, state and progress.
class VowTile extends StatelessWidget {
  const VowTile({super.key, required this.vow, required this.state, required this.today});

  final Vow vow;
  final VowState state;
  final int today;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fraction = VowPresentation.fraction(vow, today);
    final showProgress = fraction != null && !state.isFinished && state != VowState.scheduled;

    return SvCard(
      padding: EdgeInsets.zero,
      child: InkWell(
        key: Key('vow-${vow.id}'),
        borderRadius: BorderRadius.circular(SvSpacing.radius),
        onTap: () => context.go(Routes.vow(vow.id)),
        child: Padding(
          padding: const EdgeInsets.all(SvSpacing.md),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(
                child: Icon(
                  vowModeIcon(vow.mode),
                  color: state.isFinished
                      ? theme.colorScheme.onSurfaceVariant
                      : theme.colorScheme.primary,
                ),
              ),
              const SizedBox(width: SvSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(vow.name, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 2),
                    Text(
                      '${VowPresentation.progress(vow, state, today)} · '
                      '${VowPresentation.period(vow)}',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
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
                    if (showProgress) ...[
                      const SizedBox(height: SvSpacing.sm),
                      ExcludeSemantics(
                        child: LinearProgressIndicator(
                          value: fraction,
                          minHeight: 4,
                          borderRadius: BorderRadius.circular(2),
                        ),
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

/// The state of a vow as a pill. Never green: a vow in force is a rule, not
/// evidence that anything is blocked.
class VowStatePill extends StatelessWidget {
  const VowStatePill({super.key, required this.state});

  final VowState state;

  @override
  Widget build(BuildContext context) {
    final status = SvStatusColors.of(context);
    final color = switch (state) {
      VowState.changePending || VowState.recoveryPending => status.attention,
      VowState.active => Theme.of(context).colorScheme.primary,
      _ => status.neutral,
    };
    final icon = switch (state) {
      VowState.changePending || VowState.recoveryPending => SvIcons.pending,
      _ => null,
    };
    return SvPill(label: state.label, color: color, icon: icon);
  }
}

IconData vowModeIcon(VowMode mode) => switch (mode) {
  VowMode.mindful => SvIcons.mindful,
  VowMode.focus => SvIcons.focus,
  VowMode.vow => SvIcons.vow,
};
