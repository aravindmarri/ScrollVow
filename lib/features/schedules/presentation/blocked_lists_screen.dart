import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../../core/platform/protection_models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/sv_widgets.dart';
import '../../protection/presentation/change_flow.dart';
import '../../protection/presentation/protection_controllers.dart';
import '../domain/schedule_validator.dart';

/// The blocked lists: the main list every schedule uses by default, and the
/// named lists a schedule can be given instead.
///
/// Only names and counts are shown, because that is all Dart ever has. What is
/// on a list is chosen in Apple's picker and kept in native code. Every change
/// made here is a request to the engine, which applies the strict-mode rules.
class BlockedListsScreen extends ConsumerWidget {
  const BlockedListsScreen({super.key});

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
        title: const Text('Blocked lists'),
      ),
      body: switch (policy) {
        AsyncData(:final value) => _ListsBody(policy: value),
        AsyncError(:final error) => Padding(
          padding: const EdgeInsets.all(SvSpacing.md),
          child: SvFailure(error: error, onRetry: () => ref.invalidate(policyProvider)),
        ),
        _ => const SvLoading(label: 'Loading your blocked lists'),
      },
    );
  }
}

class _ListsBody extends ConsumerWidget {
  const _ListsBody({required this.policy});

  final PolicySnapshot policy;

  /// Names that are taken, compared the way the engine compares them.
  Set<String> _takenNames({int? except}) => {
    SelectionList.mainName.toLowerCase(),
    for (final list in policy.selectionLists)
      if (list.slot != except) list.name.trim().toLowerCase(),
  };

  /// The schedules, switched on or not, that shield the list in [slot].
  List<String> _users(int slot) => [
    for (final schedule in policy.schedules)
      if (schedule.listSlot == slot) schedule.name,
  ];

  static String _contents(SelectionList list) => SelectionSummary(
    applicationCount: list.applicationCount,
    categoryCount: list.categoryCount,
    webDomainCount: list.webDomainCount,
  ).description;

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) =>
          _ListNameDialog(title: 'New blocked list', action: 'Create', taken: _takenNames()),
    );
    if (name == null || !context.mounted) return;
    await runPolicyChange(
      context,
      ref,
      PolicyChangeRequest.createSelectionList(name),
      description: 'Create “$name”',
    );
  }

  Future<void> _rename(BuildContext context, WidgetRef ref, SelectionList list) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _ListNameDialog(
        title: 'Rename list',
        action: 'Rename',
        initial: list.name,
        taken: _takenNames(except: list.slot),
      ),
    );
    if (name == null || name == list.name || !context.mounted) return;
    await runPolicyChange(
      context,
      ref,
      PolicyChangeRequest.renameSelectionList(list.slot, name),
      description: 'Rename “${list.name}” to “$name”',
    );
  }

  Future<void> _delete(BuildContext context, WidgetRef ref, SelectionList list) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Delete “${list.name}”?'),
        content: const Text(
          'The list and what was chosen for it are removed from this iPhone. No schedule uses '
          'it, so nothing that is blocked changes.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Keep it'),
          ),
          FilledButton(
            key: const Key('confirm-delete-list'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    await runPolicyChange(
      context,
      ref,
      PolicyChangeRequest.deleteSelectionList(list.slot),
      description: 'Delete “${list.name}”',
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final canAdd = policy.selectionLists.length < PolicyLimits.maxCustomLists;

    return RefreshIndicator.adaptive(
      onRefresh: () => ref.read(policyProvider.notifier).refresh(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(SvSpacing.md, SvSpacing.sm, SvSpacing.md, SvSpacing.xl),
        children: [
          const SvNotice(
            message:
                'A schedule blocks one list. Every schedule uses the main list unless you give it '
                'another, so different hours can block different things.',
          ),
          const SvSectionHeader('Main list'),
          _ListCard(
            key: const Key('list-0'),
            slot: SelectionList.mainSlot,
            name: SelectionList.mainName,
            contents: policy.selection.description,
            isEmpty: policy.selection.isEmpty,
            users: _users(SelectionList.mainSlot),
            pending: policy.pendingFor('selection') != null,
            onChoose: () => runSelectionChange(context, ref),
          ),
          SvSectionHeader(
            'Your lists',
            trailing: canAdd
                ? TextButton.icon(
                    key: const Key('add-list'),
                    onPressed: () => _create(context, ref),
                    icon: const Icon(SvIcons.add, size: 18),
                    label: const Text('Add'),
                  )
                : null,
          ),
          if (policy.selectionLists.isEmpty)
            const SvNotice(
              message:
                  'No other lists yet. Add one to block different things at different times: '
                  'social apps in the evening, for example, and more during work.',
            )
          else
            for (final list in policy.selectionLists)
              Padding(
                padding: const EdgeInsets.only(bottom: SvSpacing.sm),
                child: _ListCard(
                  key: Key('list-${list.slot}'),
                  slot: list.slot,
                  name: list.name,
                  contents: _contents(list),
                  isEmpty: list.itemCount == 0,
                  users: _users(list.slot),
                  pending: policy.pendingFor('selection:${list.slot}') != null,
                  onChoose: () => runSelectionChange(context, ref, slot: list.slot),
                  onRename: () => _rename(context, ref, list),
                  onDelete: () => _delete(context, ref, list),
                ),
              ),
          if (!canAdd)
            const Padding(
              padding: EdgeInsets.only(top: SvSpacing.sm),
              child: SvNotice(
                message:
                    'That is as many lists as ScrollVow keeps: ${PolicyLimits.maxCustomLists} '
                    'besides the main one.',
              ),
            ),
          const SizedBox(height: SvSpacing.md),
          Text(
            policy.strictMode
                ? 'Adding to a list applies at once. Taking something off a list that a schedule '
                      'uses waits for the change delay first.'
                : 'Strict mode is off, so changes to a list take effect at once.',
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

class _ListCard extends StatelessWidget {
  const _ListCard({
    super.key,
    required this.slot,
    required this.name,
    required this.contents,
    required this.isEmpty,
    required this.users,
    required this.pending,
    required this.onChoose,
    this.onRename,
    this.onDelete,
  });

  final int slot;
  final String name;

  /// "3 apps, 1 category", or "Nothing selected".
  final String contents;
  final bool isEmpty;

  /// Names of the schedules that shield this list.
  final List<String> users;

  /// A removal from this list is waiting out the change delay.
  final bool pending;
  final VoidCallback onChoose;
  final VoidCallback? onRename;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = SvStatusColors.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final inUse = users.isNotEmpty;
    final isCustom = slot != SelectionList.mainSlot;
    final usage = switch (users.length) {
      0 => 'No schedule uses this list.',
      1 => 'Used by ${users.single}.',
      2 => 'Used by ${users[0]} and ${users[1]}.',
      _ => 'Used by ${users.length} schedules.',
    };

    return SvCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(name, style: theme.textTheme.titleMedium)),
              if (pending)
                SvPill(label: 'Change pending', color: status.attention, icon: SvIcons.pending),
            ],
          ),
          const SizedBox(height: 2),
          Text(contents, style: theme.textTheme.bodyMedium),
          Text(usage, style: muted),
          if (isEmpty && inUse)
            const Padding(
              padding: EdgeInsets.only(top: SvSpacing.sm),
              child: SvNotice(
                tone: SvNoticeTone.caution,
                message: 'Nothing is chosen, so the schedules that use this list block nothing.',
              ),
            ),
          const SizedBox(height: SvSpacing.xs),
          Wrap(
            spacing: SvSpacing.sm,
            children: [
              TextButton(
                key: Key('choose-list-$slot'),
                onPressed: onChoose,
                child: Text(isEmpty ? 'Choose what it blocks' : 'Change what it blocks'),
              ),
              if (isCustom)
                TextButton(
                  key: Key('rename-list-$slot'),
                  onPressed: onRename,
                  child: const Text('Rename'),
                ),
              if (isCustom)
                TextButton(
                  key: Key('delete-list-$slot'),
                  // The engine refuses to delete a list a schedule still uses.
                  onPressed: inUse ? null : onDelete,
                  style: TextButton.styleFrom(foregroundColor: status.problem),
                  child: const Text('Delete'),
                ),
            ],
          ),
          if (isCustom && inUse)
            Text(
              'To delete this list, move its schedules to another list first.',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
        ],
      ),
    );
  }
}

/// Asks for the name of a list. Pops with the trimmed name, or with nothing.
class _ListNameDialog extends StatefulWidget {
  const _ListNameDialog({
    required this.title,
    required this.action,
    required this.taken,
    this.initial = '',
  });

  final String title;
  final String action;
  final String initial;

  /// Names already in use, lower-cased, without this list's own.
  final Set<String> taken;

  @override
  State<_ListNameDialog> createState() => _ListNameDialogState();
}

class _ListNameDialogState extends State<_ListNameDialog> {
  late final TextEditingController _controller = TextEditingController(text: widget.initial);
  bool _edited = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String get _name => _controller.text.trim();

  /// The rule the name breaks, or `null`. The engine checks the same rules
  /// again; these are here so the answer comes while typing.
  String? get _problem {
    try {
      ScheduleValidator.validateListName(_name);
    } on ScheduleValidationException catch (error) {
      return error.message;
    }
    if (widget.taken.contains(_name.toLowerCase())) return 'Another list already has that name.';
    return null;
  }

  void _submit() {
    if (_problem == null) Navigator.of(context).pop(_name);
  }

  @override
  Widget build(BuildContext context) {
    final problem = _problem;
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        key: const Key('list-name-field'),
        controller: _controller,
        autofocus: true,
        maxLength: PolicyLimits.maxListNameLength,
        textCapitalization: TextCapitalization.sentences,
        textInputAction: TextInputAction.done,
        decoration: InputDecoration(labelText: 'Name', errorText: _edited ? problem : null),
        onChanged: (_) => setState(() => _edited = true),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(
          key: const Key('list-name-submit'),
          onPressed: problem == null ? _submit : null,
          child: Text(widget.action),
        ),
      ],
    );
  }
}
