import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../app/routes.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/sv_widgets.dart';
import '../data/reset_store.dart';
import '../domain/vow_reset.dart';

/// VowReset: things to do instead of scrolling, and a record of the times
/// the user says they did one.
///
/// Nothing is recorded unless the user taps "Did it". The record is a count
/// of what the user said, not a measure of anything the phone observed.
class ResetScreen extends ConsumerWidget {
  const ResetScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final alternatives = ref.watch(resetAlternativesProvider);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: () => context.go(Routes.home),
          icon: const Icon(SvIcons.back),
          tooltip: 'Back',
        ),
        title: const Text('Instead of scrolling'),
      ),
      body: switch (alternatives) {
        AsyncData(:final value) => _ResetBody(alternatives: value),
        AsyncError(:final error) => Padding(
          padding: const EdgeInsets.all(SvSpacing.md),
          child: SvFailure(error: error, onRetry: () => ref.invalidate(resetAlternativesProvider)),
        ),
        _ => const SvLoading(label: 'Loading your alternatives'),
      },
    );
  }
}

class _ResetBody extends ConsumerWidget {
  const _ResetBody({required this.alternatives});

  final List<ResetAlternative> alternatives;

  Future<void> _record(BuildContext context, WidgetRef ref, ResetAlternative alternative) async {
    final store = ref.read(resetStoreProvider);
    final id = await store.record(alternative.label, at: ref.read(clockProvider).now());
    ref.invalidate(resetOverviewProvider);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Recorded: ${alternative.label}'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () async {
              await store.deleteEntry(id);
              ref.invalidate(resetOverviewProvider);
            },
          ),
        ),
      );
  }

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final label = await showDialog<String>(
      context: context,
      builder: (dialogContext) => const _AddAlternativeDialog(),
    );
    if (label == null || !context.mounted) return;
    final added = await ref.read(resetStoreProvider).addAlternative(label);
    ref.invalidate(resetAlternativesProvider);
    if (!added && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'That could not be added: it is empty, already on the list, longer than '
            '${VowReset.maxLabelLength} characters, or the list is full.',
          ),
        ),
      );
    }
  }

  Future<void> _remove(WidgetRef ref, ResetAlternative alternative) async {
    await ref.read(resetStoreProvider).removeAlternative(alternative.id);
    ref.invalidate(resetAlternativesProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final overview = ref.watch(resetOverviewProvider).value;
    final full = alternatives.length >= VowReset.maxAlternatives;

    return ListView(
      padding: const EdgeInsets.fromLTRB(SvSpacing.md, SvSpacing.sm, SvSpacing.md, SvSpacing.xl),
      children: [
        const SvNotice(
          message:
              'Pick something to do instead. Tap "Did it" when you have, and only then: '
              'ScrollVow records nothing by itself, and this list stays on this iPhone.',
        ),
        SvSectionHeader(
          'Alternatives',
          trailing: full
              ? null
              : TextButton.icon(
                  key: const Key('reset-add'),
                  onPressed: () => _add(context, ref),
                  icon: const Icon(SvIcons.add),
                  label: const Text('Add'),
                ),
        ),
        if (alternatives.isEmpty)
          SvCard(child: Text('Nothing here yet. Add something you would rather do.', style: muted)),
        for (final alternative in alternatives)
          Padding(
            padding: const EdgeInsets.only(bottom: SvSpacing.sm),
            child: SvCard(
              padding: EdgeInsets.zero,
              child: ListTile(
                key: Key('reset-alternative-${alternative.id}'),
                title: Text(alternative.label),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FilledButton.tonal(
                      key: Key('reset-did-${alternative.id}'),
                      onPressed: () => _record(context, ref, alternative),
                      child: Semantics(
                        label: 'Did it: ${alternative.label}',
                        excludeSemantics: true,
                        child: const Text('Did it'),
                      ),
                    ),
                    IconButton(
                      key: Key('reset-remove-${alternative.id}'),
                      onPressed: () => _remove(ref, alternative),
                      icon: const Icon(SvIcons.delete),
                      tooltip: 'Remove ${alternative.label}',
                    ),
                  ],
                ),
              ),
            ),
          ),
        const SvSectionHeader('What you recorded'),
        _SummaryCard(overview: overview),
      ],
    );
  }
}

class _SummaryCard extends ConsumerWidget {
  const _SummaryCard({required this.overview});

  final ResetOverview? overview;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final current = overview;
    if (current == null) return const SvLoading(label: 'Loading what you recorded');
    final summary = current.summary;
    if (summary.isEmpty) {
      return SvCard(
        key: const Key('reset-summary-empty'),
        child: Text('Nothing recorded in the last four weeks.', style: muted),
      );
    }
    final recent = current.entries.take(5).toList();
    return SvCard(
      key: const Key('reset-summary'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${summary.today} today · ${summary.lastSevenDays} in 7 days · '
            '${summary.lastTwentyEightDays} in 28 days',
            style: theme.textTheme.titleMedium,
          ),
          if (summary.daysInARow > 1)
            Text('${summary.daysInARow} days in a row with at least one.', style: muted),
          if (summary.favourite != null) Text('Most often: ${summary.favourite}.', style: muted),
          const SizedBox(height: SvSpacing.sm),
          for (final entry in recent)
            Row(
              children: [
                Expanded(child: Text(entry.label)),
                Text(MaterialLocalizations.of(context).formatShortDate(entry.doneAt), style: muted),
                IconButton(
                  key: Key('reset-entry-delete-${entry.id}'),
                  onPressed: () async {
                    await ref.read(resetStoreProvider).deleteEntry(entry.id);
                    ref.invalidate(resetOverviewProvider);
                  },
                  icon: const Icon(SvIcons.close),
                  tooltip: 'Take back ${entry.label}',
                ),
              ],
            ),
          Text('These are what you said you did. Nothing here is measured.', style: muted),
        ],
      ),
    );
  }
}

class _AddAlternativeDialog extends StatefulWidget {
  const _AddAlternativeDialog();

  @override
  State<_AddAlternativeDialog> createState() => _AddAlternativeDialogState();
}

class _AddAlternativeDialogState extends State<_AddAlternativeDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Something to do instead'),
    content: TextField(
      key: const Key('reset-add-field'),
      controller: _controller,
      autofocus: true,
      maxLength: VowReset.maxLabelLength,
      textCapitalization: TextCapitalization.sentences,
      decoration: const InputDecoration(hintText: 'For example, water the plants'),
      onSubmitted: (value) => Navigator.of(context).pop(value),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
      FilledButton(
        key: const Key('reset-add-save'),
        onPressed: () => Navigator.of(context).pop(_controller.text),
        child: const Text('Add'),
      ),
    ],
  );
}
