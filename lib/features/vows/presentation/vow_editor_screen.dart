import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../../core/platform/protection_models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utilities/time_format.dart';
import '../../../shared/widgets/sv_widgets.dart';
import '../../protection/presentation/change_flow.dart';
import '../../protection/presentation/protection_controllers.dart';
import '../../schedules/domain/schedule_validator.dart';
import '../domain/vow_presentation.dart';
import 'vow_actions.dart';
import 'vows_screen.dart';

/// Writes a new vow as a draft, or changes one.
///
/// A draft can be changed freely. Once a vow is made, saving asks the native
/// engine, which applies a strengthening change at once and makes anything
/// that weakens the vow wait for its delay.
class VowEditorScreen extends ConsumerStatefulWidget {
  const VowEditorScreen({super.key, this.vowId});

  /// The vow to change. `null` writes a new draft.
  final String? vowId;

  @override
  ConsumerState<VowEditorScreen> createState() => _VowEditorScreenState();
}

/// How long the vow lasts, as chosen on screen.
sealed class _Length {
  const _Length();
}

class _Days extends _Length {
  const _Days(this.count);

  final int count;
}

class _OpenEnded extends _Length {
  const _OpenEnded();
}

class _VowEditorScreenState extends ConsumerState<VowEditorScreen> {
  late final TextEditingController _name;
  late final TextEditingController _motivation;
  late final TextEditingController _customDays;
  VowMode _mode = VowMode.vow;
  _Length _length = const _Days(30);
  bool _custom = false;
  int? _startDay;
  int _cooldown = 1440;
  bool _saving = false;
  bool _loaded = false;
  Vow? _existing;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController();
    _motivation = TextEditingController();
    _customDays = TextEditingController(text: '21');
  }

  @override
  void dispose() {
    _name.dispose();
    _motivation.dispose();
    _customDays.dispose();
    super.dispose();
  }

  /// Fills the form from the vow being changed, once the policy is known.
  void _load(PolicySnapshot policy) {
    if (_loaded) return;
    _loaded = true;
    final id = widget.vowId;
    final existing = id == null ? null : policy.vowWithId(id);
    _existing = existing;
    if (existing == null) {
      _name.text = '';
      _startDay = policy.today;
      return;
    }
    _name.text = existing.name;
    _motivation.text = existing.motivation;
    _mode = existing.mode;
    _cooldown = existing.cooldownMinutes == 0 ? 1440 : existing.cooldownMinutes;
    _startDay = existing.startDay;
    final length = existing.lengthInDays;
    if (length == null) {
      _length = const _OpenEnded();
    } else {
      _length = _Days(length);
      _custom = !VowPresentation.durations.contains(length);
      _customDays.text = '$length';
    }
    if (existing.mode == VowMode.focus && existing.cooldownMinutes == 0) _cooldown = 0;
  }

  int? get _dayCount {
    if (_length case _Days(:final count)) {
      if (!_custom) return count;
      final typed = int.tryParse(_customDays.text.trim());
      return typed;
    }
    return null;
  }

  int get _effectiveCooldown => switch (_mode) {
    VowMode.mindful => 0,
    VowMode.focus => _cooldown,
    VowMode.vow => _cooldown == 0 ? 1440 : _cooldown,
  };

  /// What is wrong with the form, or `null`.
  String? get _problem {
    if (_name.text.trim().isEmpty) return 'Give the vow a name.';
    if (_length is _Days) {
      final count = _dayCount;
      if (count == null || count < 1 || count > PolicyLimits.maxVowDays) {
        return 'Choose between 1 and ${PolicyLimits.maxVowDays} days, or make it open-ended.';
      }
    }
    return null;
  }

  Vow _draft(PolicySnapshot policy) {
    final start = _startDay ?? policy.today;
    final count = _dayCount;
    final base =
        _existing ??
        Vow(
          id: VowActions.newIdentifier(ref, 'vow-'),
          name: '',
          mode: _mode,
          startDay: start,
          cooldownMinutes: _effectiveCooldown,
        );
    return base.copyWith(
      name: _name.text.trim(),
      motivation: _motivation.text.trim(),
      mode: _mode,
      startDay: start,
      lastDay: _length is _OpenEnded || count == null ? null : start + count - 1,
      cooldownMinutes: _effectiveCooldown,
    );
  }

  Future<void> _save(PolicySnapshot policy) async {
    final draft = _draft(policy);
    setState(() => _saving = true);
    final existing = _existing;
    final result = await runPolicyChange(
      context,
      ref,
      PolicyChangeRequest.upsertVow(draft),
      description: existing == null
          ? 'Write the vow “${draft.name}”'
          : 'Change the vow “${draft.name}”',
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (result?.succeeded ?? false) context.go(Routes.vow(draft.id));
  }

  Future<void> _pickStart(PolicySnapshot policy) async {
    final today = LocalDay.start(policy.today);
    final picked = await showDatePicker(
      context: context,
      firstDate: today,
      lastDate: LocalDay.start(policy.today + PolicyLimits.maxVowLeadDays),
      initialDate: LocalDay.start(_startDay ?? policy.today),
      helpText: 'First day of the vow',
    );
    if (picked != null) setState(() => _startDay = LocalDay.of(picked));
  }

  @override
  Widget build(BuildContext context) {
    final policy = ref.watch(policyProvider).value;
    if (policy == null) {
      return const Scaffold(body: SvLoading(label: 'Loading'));
    }
    _load(policy);
    final theme = Theme.of(context);
    final existing = _existing;
    // A vow that has started keeps its first day.
    final startEditable = existing == null || existing.isDraft || existing.startDay > policy.today;
    final start = _startDay ?? policy.today;
    final problem = _problem;
    final back = existing == null ? Routes.vows : Routes.vow(existing.id);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: () => context.go(back),
          icon: const Icon(SvIcons.back),
          tooltip: 'Back',
        ),
        title: Text(existing == null ? 'New vow' : 'Edit vow'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(SvSpacing.md, SvSpacing.sm, SvSpacing.md, SvSpacing.xl),
        children: [
          if (existing != null && !existing.isDraft)
            Padding(
              padding: const EdgeInsets.only(bottom: SvSpacing.md),
              child: SvNotice(
                tone: SvNoticeTone.caution,
                title: 'This vow is made',
                message:
                    'Extending it, a stricter mode or a longer delay applies at once. '
                    '${VowPresentation.rule(existing)}',
              ),
            ),
          TextField(
            key: const Key('vow-name'),
            controller: _name,
            maxLength: PolicyLimits.maxNameLength,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Name',
              hintText: 'Reclaim my evenings',
            ),
            onChanged: (_) => setState(() {}),
          ),
          TextField(
            key: const Key('vow-motivation'),
            controller: _motivation,
            maxLength: PolicyLimits.maxMotivationLength,
            minLines: 2,
            maxLines: 4,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Why it matters to you (optional)',
              helperText: 'Stays on this iPhone. It is never shown on a shield.',
              helperMaxLines: 2,
            ),
          ),
          const SvSectionHeader('How strict'),
          for (final mode in VowMode.values)
            Padding(
              padding: const EdgeInsets.only(bottom: SvSpacing.sm),
              child: _ModeOption(
                mode: mode,
                selected: _mode == mode,
                onSelected: () => setState(() => _mode = mode),
              ),
            ),
          if (_mode.allowsCooldown) ...[
            const SvSectionHeader('Change delay'),
            Wrap(
              spacing: SvSpacing.sm,
              runSpacing: SvSpacing.sm,
              children: [
                if (_mode == VowMode.focus)
                  ChoiceChip(
                    key: const Key('cooldown-0'),
                    label: const Text('None'),
                    selected: _effectiveCooldown == 0,
                    onSelected: (_) => setState(() => _cooldown = 0),
                  ),
                for (final minutes in VowPresentation.cooldownChoices)
                  ChoiceChip(
                    key: Key('cooldown-$minutes'),
                    label: Text(TimeFormat.delay(minutes)),
                    selected: _effectiveCooldown == minutes,
                    onSelected: (_) => setState(() => _cooldown = minutes),
                  ),
              ],
            ),
          ],
          const SvSectionHeader('How long'),
          Wrap(
            spacing: SvSpacing.sm,
            runSpacing: SvSpacing.sm,
            children: [
              for (final days in VowPresentation.durations)
                ChoiceChip(
                  key: Key('length-$days'),
                  label: Text(VowPresentation.days(days)),
                  selected: !_custom && _length is _Days && (_length as _Days).count == days,
                  onSelected: (_) => setState(() {
                    _custom = false;
                    _length = _Days(days);
                  }),
                ),
              ChoiceChip(
                key: const Key('length-custom'),
                label: const Text('Other'),
                selected: _custom && _length is _Days,
                onSelected: (_) => setState(() {
                  _custom = true;
                  _length = const _Days(0);
                }),
              ),
              ChoiceChip(
                key: const Key('length-open'),
                label: const Text('Until I end it'),
                selected: _length is _OpenEnded,
                onSelected: (_) => setState(() {
                  _custom = false;
                  _length = const _OpenEnded();
                }),
              ),
            ],
          ),
          if (_custom && _length is _Days)
            Padding(
              padding: const EdgeInsets.only(top: SvSpacing.sm),
              child: TextField(
                key: const Key('length-days'),
                controller: _customDays,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Days',
                  helperText: 'Between 1 and ${PolicyLimits.maxVowDays}',
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
          const SvSectionHeader('Starts'),
          if (startEditable)
            Wrap(
              spacing: SvSpacing.sm,
              runSpacing: SvSpacing.sm,
              children: [
                ChoiceChip(
                  key: const Key('start-today'),
                  label: const Text('Today'),
                  selected: start == policy.today,
                  onSelected: (_) => setState(() => _startDay = policy.today),
                ),
                ChoiceChip(
                  key: const Key('start-tomorrow'),
                  label: const Text('Tomorrow'),
                  selected: start == policy.today + 1,
                  onSelected: (_) => setState(() => _startDay = policy.today + 1),
                ),
                ActionChip(
                  key: const Key('start-pick'),
                  label: Text(
                    start > policy.today + 1
                        ? TimeFormat.shortDate(LocalDay.start(start))
                        : 'Pick a day',
                  ),
                  onPressed: () => _pickStart(policy),
                ),
              ],
            )
          else
            Text(
              'Started ${TimeFormat.shortDate(LocalDay.start(start))}. A vow that has started '
              'keeps its first day.',
              style: theme.textTheme.bodyMedium,
            ),
          if (problem == null) ...[
            const SizedBox(height: SvSpacing.md),
            Text(
              VowPresentation.period(_draft(policy)),
              key: const Key('vow-period'),
              style: theme.textTheme.titleSmall,
            ),
          ],
          const SizedBox(height: SvSpacing.lg),
          if (problem != null)
            Padding(
              padding: const EdgeInsets.only(bottom: SvSpacing.sm),
              child: SvNotice(message: problem),
            ),
          FilledButton(
            key: const Key('save-vow'),
            onPressed: problem != null || _saving ? null : () => _save(policy),
            child: Text(
              _saving
                  ? 'Working…'
                  : existing == null
                  ? 'Save as a draft'
                  : 'Save',
            ),
          ),
          if (existing == null) ...[
            const SizedBox(height: SvSpacing.sm),
            Text(
              'A draft protects nothing yet. Add its schedules, then make the vow.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ModeOption extends StatelessWidget {
  const _ModeOption({required this.mode, required this.selected, required this.onSelected});

  final VowMode mode;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      selected: selected,
      button: true,
      child: SvCard(
        padding: EdgeInsets.zero,
        child: InkWell(
          key: Key('mode-${mode.name}'),
          borderRadius: BorderRadius.circular(SvSpacing.radius),
          onTap: onSelected,
          child: Padding(
            padding: const EdgeInsets.all(SvSpacing.md),
            child: Row(
              children: [
                ExcludeSemantics(
                  child: Icon(
                    selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                    color: selected ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: SvSpacing.md),
                ExcludeSemantics(child: Icon(vowModeIcon(mode))),
                const SizedBox(width: SvSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(mode.displayName, style: theme.textTheme.titleSmall),
                      Text(
                        mode.explanation,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
