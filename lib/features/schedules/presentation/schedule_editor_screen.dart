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
import '../domain/schedule_models.dart';
import '../domain/schedule_validator.dart';

/// Create or edit one schedule.
///
/// Saving never writes anything directly. It asks the native engine to make
/// the change, and the engine decides whether it applies now (it keeps or adds
/// protected time) or has to wait (it removes some).
class ScheduleEditorScreen extends ConsumerStatefulWidget {
  const ScheduleEditorScreen({super.key, this.existing});

  final FocusSchedule? existing;

  @override
  ConsumerState<ScheduleEditorScreen> createState() => _ScheduleEditorScreenState();
}

class _ScheduleEditorScreenState extends ConsumerState<ScheduleEditorScreen> {
  late final TextEditingController _name;
  late ScheduleKind _kind;
  late bool _enabled;
  late List<ScheduleWindow> _windows;
  bool _nameEdited = false;
  bool _saving = false;

  bool get _isNew => widget.existing == null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _kind = existing?.kind ?? ScheduleKind.custom;
    _enabled = existing?.isEnabled ?? true;
    _windows = [
      ...?existing?.windows,
      if (existing == null)
        const ScheduleWindow(
          weekdayMask: Weekdays.workdays,
          startMinute: 18 * 60,
          endMinute: 20 * 60,
        ),
    ];
    _name = TextEditingController(text: existing?.name ?? _kind.displayName);
    _nameEdited = existing != null;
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
  );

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
    if (result?.succeeded ?? false) context.go(Routes.schedule);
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
    if (result?.succeeded ?? false) context.go(Routes.schedule);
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

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: () => context.go(Routes.schedule),
          icon: const Icon(SvIcons.back),
          tooltip: 'Back',
        ),
        title: Text(_isNew ? 'New schedule' : 'Edit schedule'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(SvSpacing.md, SvSpacing.sm, SvSpacing.md, SvSpacing.xl),
        children: [
          if (pending != null)
            Padding(
              padding: const EdgeInsets.only(bottom: SvSpacing.md),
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
            message: strict
                ? 'Adding protected time takes effect at once. Anything that removes protected '
                      'time waits for the change delay first.'
                : 'Strict mode is off, so changes take effect at once.',
          ),
          const SizedBox(height: SvSpacing.lg),
          FilledButton(
            onPressed: problem != null || _saving ? null : _save,
            child: Text(_saving ? 'Working…' : 'Save'),
          ),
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
