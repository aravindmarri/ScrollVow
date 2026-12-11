import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../../core/platform/protection_models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/sv_widgets.dart';
import '../../protection/presentation/change_flow.dart';
import '../../protection/presentation/protection_controllers.dart';

/// Daily limits: a budget of minutes for each blocked list.
///
/// iOS counts the combined time spent in everything on a list and tells
/// ScrollVow when the day's total reaches the limit. From then until midnight
/// the list is blocked. ScrollVow never sees how long anything was used.
class BudgetsScreen extends ConsumerWidget {
  const BudgetsScreen({super.key});

  /// The limits offered, in minutes.
  static const List<int> choices = [5, 10, 15, 20, 30, 45, 60, 90, 120, 180];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final policy = ref.watch(policyProvider);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: () => context.go(Routes.schedule),
          icon: const Icon(SvIcons.back),
          tooltip: 'Back',
        ),
        title: const Text('Daily limits'),
      ),
      body: switch (policy) {
        AsyncData(:final value) => _BudgetsBody(policy: value),
        AsyncError(:final error) => Padding(
          padding: const EdgeInsets.all(SvSpacing.md),
          child: SvFailure(error: error, onRetry: () => ref.invalidate(policyProvider)),
        ),
        _ => const SvLoading(label: 'Loading your limits'),
      },
    );
  }
}

class _BudgetsBody extends ConsumerWidget {
  const _BudgetsBody({required this.policy});

  final PolicySnapshot policy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reached = ref.watch(protectionStatusProvider).value?.budgetSlots ?? const <int>[];
    final rules = policy.rules;
    final slots = [SelectionList.mainSlot, for (final list in policy.selectionLists) list.slot];

    return ListView(
      padding: const EdgeInsets.fromLTRB(SvSpacing.md, SvSpacing.sm, SvSpacing.md, SvSpacing.xl),
      children: [
        const SvNotice(
          message:
              'iOS tells ScrollVow when the time spent in everything on a list reaches its daily '
              'limit. From then until midnight the list is blocked. ScrollVow never sees how long '
              'you used anything. A new or lower limit applies at once; raising or removing one '
              'waits like any change that weakens protection.',
        ),
        const SizedBox(height: SvSpacing.md),
        for (final slot in slots)
          Padding(
            padding: const EdgeInsets.only(bottom: SvSpacing.sm),
            child: _BudgetTile(
              slot: slot,
              name: rules.listName(slot),
              items: rules.itemCount(slot),
              budget: rules.budgetFor(slot),
              reached: reached.contains(slot),
            ),
          ),
      ],
    );
  }
}

class _BudgetTile extends ConsumerWidget {
  const _BudgetTile({
    required this.slot,
    required this.name,
    required this.items,
    required this.budget,
    required this.reached,
  });

  final int slot;
  final String name;
  final int items;
  final UsageBudget? budget;
  final bool reached;

  Future<void> _choose(BuildContext context, WidgetRef ref) async {
    final current = budget;
    final chosen = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(SvSpacing.md, 0, SvSpacing.md, SvSpacing.sm),
              child: Text(
                'Daily limit for “$name”',
                style: Theme.of(sheetContext).textTheme.titleMedium,
              ),
            ),
            for (final minutes in BudgetsScreen.choices)
              ListTile(
                key: Key('budget-choice-$minutes'),
                title: Text('$minutes minutes'),
                trailing: current?.minutesPerDay == minutes ? const Icon(SvIcons.check) : null,
                onTap: () => Navigator.of(sheetContext).pop(minutes),
              ),
            if (current != null)
              ListTile(
                key: const Key('budget-remove'),
                title: const Text('No daily limit'),
                onTap: () => Navigator.of(sheetContext).pop(0),
              ),
          ],
        ),
      ),
    );
    if (chosen == null || !context.mounted || chosen == current?.minutesPerDay) return;
    if (chosen == 0) {
      await runPolicyChange(
        context,
        ref,
        PolicyChangeRequest.deleteBudget(slot),
        description: 'Remove the daily limit of “$name”',
      );
    } else {
      await runPolicyChange(
        context,
        ref,
        PolicyChangeRequest.upsertBudget(UsageBudget(slot: slot, minutesPerDay: chosen)),
        description: current == null
            ? 'Limit “$name” to $chosen minutes a day'
            : 'Change the daily limit of “$name” to $chosen minutes',
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final status = SvStatusColors.of(context);
    final pending = ref.watch(policyProvider).value?.pendingFor('budget:$slot');
    final limit = budget;

    return SvCard(
      padding: EdgeInsets.zero,
      child: ListTile(
        key: Key('budget-$slot'),
        leading: const ExcludeSemantics(child: Icon(SvIcons.clock)),
        title: Text(name),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              limit == null ? 'No daily limit' : '${limit.minutesPerDay} minutes a day',
              style: theme.textTheme.bodyMedium,
            ),
            if (items == 0 && limit != null)
              Text(
                'Nothing is chosen for this list, so iOS has nothing to count.',
                style: theme.textTheme.bodySmall?.copyWith(color: status.attention),
              ),
            if (reached || pending != null) ...[
              const SizedBox(height: SvSpacing.xs),
              Wrap(
                spacing: SvSpacing.sm,
                runSpacing: SvSpacing.xs,
                children: [
                  // Reported by iOS today; not green, since it is not proof of a shield.
                  if (reached) SvPill(label: 'Reached today', color: status.attention),
                  if (pending != null)
                    SvPill(label: 'Change waiting', color: status.attention, icon: SvIcons.pending),
                ],
              ),
            ],
          ],
        ),
        trailing: const ExcludeSemantics(child: Icon(SvIcons.chevron)),
        onTap: () => _choose(context, ref),
      ),
    );
  }
}
