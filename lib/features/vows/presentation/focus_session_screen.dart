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
import '../../protection/presentation/protection_controllers.dart';
import 'vow_actions.dart';

/// Blocks a list from now for a chosen length of time.
///
/// A session is a Focus vow for today with one schedule, so it is enforced,
/// previewed and recorded exactly like any other vow. iOS can only start a
/// shield from the app or at a scheduled boundary, so the session starts
/// when ScrollVow applies it and ends at its scheduled time.
class FocusSessionScreen extends ConsumerStatefulWidget {
  const FocusSessionScreen({super.key});

  @override
  ConsumerState<FocusSessionScreen> createState() => _FocusSessionScreenState();
}

class _FocusSessionScreenState extends ConsumerState<FocusSessionScreen> {
  int _minutes = 45;
  int _slot = SelectionList.mainSlot;
  bool _locked = true;
  bool _starting = false;

  Future<void> _start() async {
    setState(() => _starting = true);
    final id = await VowActions.startFocusSession(
      context,
      ref,
      minutes: _minutes,
      slot: _slot,
      locked: _locked,
    );
    if (!mounted) return;
    setState(() => _starting = false);
    if (id != null) {
      showSvSnack(context, 'Focus session started.');
      context.go(Routes.vow(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final policy = ref.watch(policyProvider).value;
    final lists = policy?.selectionLists ?? const <SelectionList>[];
    final now = ref.watch(clockProvider).now();
    final ends = now.add(Duration(minutes: _minutes));
    final items = policy?.rules.itemCount(_slot) ?? 0;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: () => context.go(Routes.vows),
          icon: const Icon(SvIcons.back),
          tooltip: 'Back',
        ),
        title: const Text('Focus now'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(SvSpacing.md, SvSpacing.sm, SvSpacing.md, SvSpacing.xl),
        children: [
          const SvSectionHeader('For how long'),
          Wrap(
            spacing: SvSpacing.sm,
            runSpacing: SvSpacing.sm,
            children: [
              for (final minutes in VowActions.focusLengths)
                ChoiceChip(
                  key: Key('focus-$minutes'),
                  label: Text(TimeFormat.delay(minutes)),
                  selected: _minutes == minutes,
                  onSelected: (_) => setState(() => _minutes = minutes),
                ),
            ],
          ),
          const SizedBox(height: SvSpacing.sm),
          Text(
            'Until ${TimeFormat.moment(ends, now, use24Hour: use24HourTime(context))}',
            key: const Key('focus-until'),
            style: theme.textTheme.titleSmall,
          ),
          if (lists.isNotEmpty) ...[
            const SvSectionHeader('Blocks'),
            Wrap(
              spacing: SvSpacing.sm,
              runSpacing: SvSpacing.sm,
              children: [
                ChoiceChip(
                  label: const Text(SelectionList.mainName),
                  selected: _slot == SelectionList.mainSlot,
                  onSelected: (_) => setState(() => _slot = SelectionList.mainSlot),
                ),
                for (final list in lists)
                  ChoiceChip(
                    label: Text(list.name),
                    selected: _slot == list.slot,
                    onSelected: (_) => setState(() => _slot = list.slot),
                  ),
              ],
            ),
          ],
          if (policy != null && items == 0)
            const Padding(
              padding: EdgeInsets.only(top: SvSpacing.sm),
              child: SvNotice(
                tone: SvNoticeTone.caution,
                message: 'Nothing is chosen for this list, so the session would block nothing.',
              ),
            ),
          const SizedBox(height: SvSpacing.md),
          SwitchListTile.adaptive(
            key: const Key('focus-locked'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Hold me to it'),
            subtitle: Text(
              _locked
                  ? 'Ending the session early waits an hour, which for most sessions means it '
                        'runs to the end.'
                  : 'You can end the session at any time.',
            ),
            value: _locked,
            onChanged: (value) => setState(() => _locked = value),
          ),
          const SizedBox(height: SvSpacing.lg),
          FilledButton.icon(
            key: const Key('start-focus'),
            onPressed: _starting || policy == null ? null : _start,
            icon: const Icon(SvIcons.focus),
            label: Text(_starting ? 'Starting…' : 'Start'),
          ),
          const SizedBox(height: SvSpacing.sm),
          Text(
            'Uses one of the time windows iOS can watch until two days after the session. '
            'Finished sessions are cleared when you start a new one.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
