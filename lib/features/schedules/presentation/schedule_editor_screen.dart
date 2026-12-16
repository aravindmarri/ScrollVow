import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../app/routes.dart';
import '../../../core/platform/protection_models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/schedule_inputs.dart';
import '../../../shared/widgets/sv_widgets.dart';
import '../../protection/presentation/change_flow.dart';
import '../../protection/presentation/protection_controllers.dart';
import '../../vows/domain/vow_presentation.dart';
import '../domain/schedule_models.dart';
import '../domain/schedule_validator.dart';
import 'simulation_screen.dart';

/// Create or edit one schedule.
///
/// Saving never writes anything directly. It asks the native engine to make
/// the change, and the engine decides whether it applies now (it keeps or adds
/// protected time) or has to wait (it removes some).
class ScheduleEditorScreen extends ConsumerStatefulWidget {
  const ScheduleEditorScreen({super.key, this.existing, this.vowId, this.template});

  final FocusSchedule? existing;

  /// Where a new schedule starts from, such as a ready-made routine. It is
  /// saved as a new schedule with its own id.
  final FocusSchedule? template;

  /// The vow a new schedule belongs to. An existing schedule keeps its own.
  final String? vowId;

  @override
  ConsumerState<ScheduleEditorScreen> createState() => _ScheduleEditorScreenState();
}

class _ScheduleEditorScreenState extends ConsumerState<ScheduleEditorScreen> {
  late final TextEditingController _name;
  late ScheduleKind _kind;
  late bool _enabled;
  late List<ScheduleWindow> _windows;

  /// The blocked list the schedule shields. 0 is the main list.
  late int _slot;
  bool _nameEdited = false;
  bool _saving = false;

  bool get _isNew => widget.existing == null;

  /// The vow this schedule belongs to, if any. Editing never moves a
  /// schedule in or out of a vow.
  String? get _vowId => widget.existing?.vowId ?? widget.vowId;

  /// Where the editor came from.
  String get _back {
    final vowId = _vowId;
    return vowId == null ? Routes.schedule : Routes.vow(vowId);
  }

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    final start = existing ?? widget.template;
    _kind = start?.kind ?? ScheduleKind.custom;
    _enabled = start?.isEnabled ?? true;
    _slot = existing?.listSlot ?? SelectionList.mainSlot;
    _windows = [
      ...?start?.windows,
      if (start == null)
        const ScheduleWindow(
          weekdayMask: Weekdays.workdays,
          startMinute: 18 * 60,
          endMinute: 20 * 60,
        ),
    ];
    _name = TextEditingController(text: start?.name ?? _kind.displayName);
    _nameEdited = start != null;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  FocusSchedule get _draft => FocusSchedule(
    id: widget.existing?.id ?? _newIdentifier(),
    name: _name.text.trim(),
    kind: _kind,
    isEnabled: _enabled,
    windows: _windows,
  ).onList(_slot).inVow(_vowId);

  String _newIdentifier() {
    final stamp = ref.read(clockProvider).now().microsecondsSinceEpoch.toRadixString(36);
    return '${_kind.name}-$stamp';
  }

  Future<void> _save() async {
    final draft = _draft;
    final problem = ScheduleValidator.problemWith(draft);
    if (problem != null) {
      showSvSnack(context, problem.message);
      return;
    }
    setState(() => _saving = true);
    final result = await runPolicyChange(
      context,
      ref,
      PolicyChangeRequest.upsertSchedule(draft),
      description: _isNew ? 'Add “${draft.name}”' : 'Change “${draft.name}”',
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (result?.succeeded ?? false) context.go(_back);
  }

  Future<void> _delete() async {
    final existing = widget.existing;
    if (existing == null) return;
    setState(() => _saving = true);
    final result = await runPolicyChange(
      context,
      ref,
      PolicyChangeRequest.deleteSchedule(existing.id),
      description: 'Delete “${existing.name}”',
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (result?.succeeded ?? false) context.go(_back);
  }

  /// Shows the coming week as it would be with this schedule saved. Nothing is
  /// submitted: the engine is only asked to work the days out.
  void _preview() {
    final draft = _draft;
    final current = ref.read(policyProvider).value?.schedules ?? const <FocusSchedule>[];
    final replaces = current.any((schedule) => schedule.id == draft.id);
    final schedules = [
      for (final schedule in current) schedule.id == draft.id ? draft : schedule,
      if (!replaces) draft,
    ];
    // Pushed on top of this screen, so the edits are still here on the way
    // back.
    Navigator.of(context)
        .push<void>(MaterialPageRoute<void>(builder: (_) => SimulationScreen(draft: schedules)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final policy = ref.watch(policyProvider).value;
    final pending = widget.existing == null
        ? null
        : policy?.pendingFor('schedule:${widget.existing!.id}');
    final problem = ScheduleValidator.problemWith(_draft);
    final strict = policy?.strictMode ?? true;
    final lists = policy?.selectionLists ?? const <SelectionList>[];
    final onCustomList = _slot != SelectionList.mainSlot;
    // The list this schedule was on has since been deleted.
    final listMissing = policy != null && onCustomList && !lists.any((list) => list.slot == _slot);
    final listIsEmpty = policy != null && !listMissing && policy.rules.itemCount(_slot) == 0;
    final vowId = _vowId;
    final vow = vowId == null ? null : policy?.vowWithId(vowId);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: () => context.go(_back),
          icon: const Icon(SvIcons.back),
          tooltip: 'Back',
        ),
        title: Text(_isNew ? 'New schedule' : 'Edit schedule'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(SvSpacing.md, SvSpacing.sm, SvSpacing.md, SvSpacing.xl),
        children: [
          if (pending != null)
            const Padding(
              padding: EdgeInsets.only(bottom: SvSpacing.md),
              child: SvNotice(
                tone: SvNoticeTone.caution,
                title: 'A change to this schedule is already waiting',
                message: 'Saving a new change replaces the one that is waiting.',
              ),
            ),
          TextField(
            controller: _name,
            maxLength: PolicyLimits.maxNameLength,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Name'),
            onChanged: (_) => setState(() => _nameEdited = true),
          ),
          const SizedBox(height: SvSpacing.sm),
          Text('Type', style: theme.textTheme.titleSmall),
          const SizedBox(height: SvSpacing.sm),
          Wrap(
            spacing: SvSpacing.sm,
            runSpacing: SvSpacing.sm,
            children: [
              for (final kind in ScheduleKind.values)
                ChoiceChip(
                  avatar: Icon(SvIcons.forKind(kind), size: 18),
                  label: Text(kind.displayName),
                  selected: _kind == kind,
                  onSelected: (_) => setState(() {
                    _kind = kind;
                    if (!_nameEdited) _name.text = kind.displayName;
                  }),
                ),
            ],
          ),
          const SvSectionHeader('Hours'),
          for (final (index, window) in _windows.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: SvSpacing.sm),
              child: WindowEditor(
                window: window,
                onChanged: (changed) => setState(() => _windows = [..._windows]..[index] = changed),
                onRemove: _windows.length > 1
                    ? () => setState(() => _windows = [..._windows]..removeAt(index))
                    : null,
              ),
            ),
          if (_windows.length < PolicyLimits.maxWindowsPerSchedule)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => setState(
                  () => _windows = [
                    ..._windows,
                    const ScheduleWindow(
                      weekdayMask: Weekdays.weekend,
                      startMinute: 10 * 60,
                      endMinute: 12 * 60,
                    ),
                  ],
                ),
                icon: const Icon(SvIcons.add),
                label: const Text('Add another time window'),
              ),
            ),
          // The choice of list only appears once there is more than one.
          if (lists.isNotEmpty || onCustomList) ...[
            const SvSectionHeader('Blocks'),
            Wrap(
              spacing: SvSpacing.sm,
              runSpacing: SvSpacing.sm,
              children: [
                ChoiceChip(
                  key: const Key('list-choice-0'),
                  label: const Text(SelectionList.mainName),
                  selected: !onCustomList,
                  onSelected: (_) => setState(() => _slot = SelectionList.mainSlot),
                ),
                for (final list in lists)
                  ChoiceChip(
                    key: Key('list-choice-${list.slot}'),
                    label: Text(list.name),
                    selected: _slot == list.slot,
                    onSelected: (_) => setState(() => _slot = list.slot),
                  ),
              ],
            ),
            const SizedBox(height: SvSpacing.sm),
            if (listMissing)
              const SvNotice(
                tone: SvNoticeTone.problem,
                message: 'The list this schedule used has been deleted. Choose another.',
              )
            else if (listIsEmpty)
              const SvNotice(
                key: Key('list-empty-notice'),
                tone: SvNoticeTone.caution,
                message:
                    'Nothing is chosen for this list yet, so this schedule would block nothing. '
                    'Choose what the list blocks under Schedule, Blocked lists.',
              )
            else
              Text(
                'Moving a schedule to another list counts as removing protection, unless the new '
                'list contains everything the old one does.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
          ],
          const SizedBox(height: SvSpacing.sm),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('Enabled'),
            subtitle: const Text('A paused schedule protects nothing.'),
            value: _enabled,
            onChanged: (value) => setState(() => _enabled = value),
          ),
          if (problem != null)
            Padding(
              padding: const EdgeInsets.only(top: SvSpacing.sm),
              child: SvNotice(tone: SvNoticeTone.problem, message: problem.message),
            ),
          const SizedBox(height: SvSpacing.md),
          SvNotice(
            key: const Key('schedule-rule'),
            message: switch (vow) {
              null when strict =>
                'Adding protected time takes effect at once. Anything that removes protected '
                    'time waits for the change delay first.',
              null => 'Strict mode is off, so changes take effect at once.',
              final Vow draft when draft.isDraft =>
                'Part of the draft “${draft.name}”. It protects nothing until the vow is made.',
              final Vow made =>
                'Part of the vow “${made.name}”, on its days only. Adding protected time takes '
                    'effect at once. ${VowPresentation.rule(made)}',
            },
          ),
          const SizedBox(height: SvSpacing.lg),
          OutlinedButton.icon(
            key: const Key('preview-draft'),
            onPressed: problem != null || listMissing ? null : _preview,
            icon: const Icon(SvIcons.preview),
            label: const Text('Preview the next 7 days'),
          ),
          const SizedBox(height: SvSpacing.sm),
          FilledButton(
            onPressed: problem != null || listMissing || _saving ? null : _save,
            child: Text(_saving ? 'Working…' : 'Save'),
          ),
          if (!_isNew && _vowId == null) ...[
            const SizedBox(height: SvSpacing.sm),
            OutlinedButton.icon(
              key: const Key('step-up-link'),
              onPressed: () => context.go(Routes.stepUp(widget.existing!.id)),
              icon: const Icon(SvIcons.add),
              label: const Text('Step up gradually'),
            ),
          ],
          if (!_isNew) ...[
            const SizedBox(height: SvSpacing.sm),
            TextButton(
              onPressed: _saving ? null : _delete,
              style: TextButton.styleFrom(foregroundColor: SvStatusColors.of(context).problem),
              child: const Text('Delete schedule'),
            ),
          ],
        ],
      ),
    );
  }
}
