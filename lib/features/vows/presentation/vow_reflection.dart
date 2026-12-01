import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/platform/protection_models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utilities/time_format.dart';
import '../../../shared/widgets/schedule_inputs.dart';
import '../../../shared/widgets/sv_widgets.dart';
import '../../protection/presentation/protection_controllers.dart';
import '../../settings/presentation/shield_messages_controller.dart';
import '../data/vow_journal.dart';
import '../domain/vow_presentation.dart';

/// The days of a vow worth marking, and which have been reached.
class VowMilestones extends StatelessWidget {
  const VowMilestones({super.key, required this.vow, required this.state, required this.today});

  final Vow vow;
  final VowState state;
  final int today;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reached = VowPresentation.reached(vow, today).toSet();
    final all = VowPresentation.milestones(vow);
    return Wrap(
      spacing: SvSpacing.sm,
      runSpacing: SvSpacing.sm,
      children: [
        for (final day in all)
          Semantics(
            // Each milestone is read out on its own.
            container: true,
            label: reached.contains(day) ? 'Day $day, reached' : 'Day $day, not yet',
            excludeSemantics: true,
            child: Chip(
              avatar: reached.contains(day)
                  ? Icon(SvIcons.check, size: 18, color: theme.colorScheme.primary)
                  : null,
              label: Text('Day $day'),
            ),
          ),
        if (state == VowState.completed)
          Chip(
            avatar: Icon(SvIcons.streak, size: 18, color: theme.colorScheme.primary),
            label: const Text('Completed'),
          ),
      ],
    );
  }
}

/// FutureMe: lines the user writes to their future self, shown on the
/// blocked screen while this vow's schedules are shielding.
class FutureMeSection extends ConsumerStatefulWidget {
  const FutureMeSection({super.key, required this.vow});

  final Vow vow;

  @override
  ConsumerState<FutureMeSection> createState() => _FutureMeSectionState();
}

class _FutureMeSectionState extends ConsumerState<FutureMeSection> {
  final TextEditingController _line = TextEditingController();
  List<String> _suggestions = const [];
  bool _suggesting = false;
  String? _note;

  @override
  void dispose() {
    _line.dispose();
    super.dispose();
  }

  Future<void> _add(String text, {required bool fromModel}) async {
    final added = await ref
        .read(shieldMessagesProvider.notifier)
        .approve(text, fromModel: fromModel, vowId: widget.vow.id);
    if (!mounted) return;
    if (added) {
      if (!fromModel) _line.clear();
      setState(() => _note = null);
    } else {
      setState(
        () => _note =
            'That line was not added. Lines are up to ${ShieldMessagesController.maxLength} '
            'characters, each vow can have ${ShieldMessagesController.maxPerVow}, and the same '
            'line is not added twice.',
      );
    }
  }

  /// Asks the on-device model for suggestions. They are only proposals: none
  /// is shown on a shield until the user adds it.
  Future<void> _suggest() async {
    setState(() {
      _suggesting = true;
      _note = null;
    });
    final vow = widget.vow;
    final goal = vow.motivation.isNotEmpty ? vow.motivation : vow.name;
    List<String> suggestions;
    try {
      suggestions = await ref.read(gatewayProvider).generateEncouragements(goal);
    } on Object catch (error) {
      ref.read(loggerProvider).failure('vows', 'suggest shield lines', error);
      suggestions = const [];
    }
    if (!mounted) return;
    setState(() {
      _suggesting = false;
      _suggestions = suggestions;
      _note = suggestions.isEmpty ? 'No suggestions could be made. You can write your own.' : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final vow = widget.vow;
    final lines = [
      for (final message in ref.watch(shieldMessagesProvider).value ?? const <ShieldMessage>[])
        if (message.vowId == vow.id) message,
    ];
    final aiAvailable = ref.watch(aiAvailabilityProvider).value?.isAvailable ?? false;
    final full = lines.length >= ShieldMessagesController.maxPerVow;
    final reason = vow.motivation.trim();
    final canUseReason =
        !full &&
        reason.isNotEmpty &&
        reason.length <= ShieldMessagesController.maxLength &&
        !lines.any((line) => line.text == reason);
    final muted = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    return SvCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Lines from you to your future self, shown on the blocked screen while this vow is '
            'blocking. Only lines you add here are shown. The vow’s name and your reason stay off '
            'the screen unless you add them as a line.',
            style: muted,
          ),
          const SizedBox(height: SvSpacing.sm),
          for (final line in lines)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(line.text),
              trailing: IconButton(
                onPressed: () => ref.read(shieldMessagesProvider.notifier).remove(line),
                icon: const Icon(SvIcons.close),
                tooltip: 'Remove this line',
              ),
            ),
          if (!full)
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('futureme-field'),
                    controller: _line,
                    maxLength: ShieldMessagesController.maxLength,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      labelText: 'Write to your future self',
                      counterText: '',
                    ),
                  ),
                ),
                const SizedBox(width: SvSpacing.sm),
                IconButton.filledTonal(
                  key: const Key('futureme-add'),
                  onPressed: () => _add(_line.text, fromModel: false),
                  icon: const Icon(SvIcons.add),
                  tooltip: 'Add this line',
                ),
              ],
            ),
          if (canUseReason)
            TextButton(
              key: const Key('futureme-reason'),
              onPressed: () => _add(reason, fromModel: false),
              child: const Text('Use my reason as a line'),
            ),
          if (aiAvailable && !full)
            TextButton.icon(
              onPressed: _suggesting ? null : _suggest,
              icon: const Icon(SvIcons.sparkle, size: 18),
              label: Text(_suggesting ? 'Thinking…' : 'Suggest lines on device'),
            ),
          for (final suggestion in _suggestions)
            if (!lines.any((line) => line.text == suggestion) && !full)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(suggestion),
                subtitle: const Text('Suggested on device'),
                trailing: TextButton(
                  onPressed: () => _add(suggestion, fromModel: true),
                  child: const Text('Use'),
                ),
              ),
          if (_note != null) Text(_note!, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }
}

/// The private journal for a vow.
class VowJournalSection extends ConsumerStatefulWidget {
  const VowJournalSection({super.key, required this.vow});

  final Vow vow;

  @override
  ConsumerState<VowJournalSection> createState() => _VowJournalSectionState();
}

class _VowJournalSectionState extends ConsumerState<VowJournalSection> {
  final TextEditingController _entry = TextEditingController();

  @override
  void dispose() {
    _entry.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final journal = ref.read(vowJournalProvider);
    final saved = await journal.add(widget.vow.id, _entry.text, at: ref.read(clockProvider).now());
    if (!mounted) return;
    if (saved) {
      _entry.clear();
      ref.invalidate(journalEntriesProvider(widget.vow.id));
      showSvSnack(context, 'Saved to your journal.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entries =
        ref.watch(journalEntriesProvider(widget.vow.id)).value ?? const <JournalEntry>[];
    final now = ref.watch(clockProvider).now();
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    return SvCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const Key('journal-field'),
            controller: _entry,
            minLines: 2,
            maxLines: 6,
            maxLength: VowJournal.maxLength,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'How is it going?',
              helperText: 'Private. Kept on this iPhone only, never shown on a shield.',
              helperMaxLines: 2,
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              key: const Key('journal-save'),
              onPressed: _save,
              child: const Text('Save to journal'),
            ),
          ),
          for (final entry in entries) ...[
            const Divider(),
            Text(
              TimeFormat.moment(entry.writtenAt, now, use24Hour: use24HourTime(context)),
              style: muted,
            ),
            const SizedBox(height: 2),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: Text(entry.body, style: theme.textTheme.bodyMedium)),
                IconButton(
                  onPressed: () async {
                    await ref.read(vowJournalProvider).delete(entry.id);
                    ref.invalidate(journalEntriesProvider(widget.vow.id));
                  },
                  icon: const Icon(SvIcons.delete),
                  tooltip: 'Delete this note',
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
