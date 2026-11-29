import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/platform/protection_models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utilities/time_format.dart';
import '../../../shared/widgets/schedule_inputs.dart';
import '../../../shared/widgets/sv_widgets.dart';
import '../../schedules/domain/schedule_models.dart';

/// "Describe your routine": the on-device model proposes schedules from a
/// sentence or two.
///
/// What comes back is a *proposal*. It has already been validated by
/// deterministic native code, it is shown here in full for the user to read,
/// and accepting it only fills in the onboarding draft - the user still walks
/// through every step and must confirm on the review screen before anything
/// is enforced. Returns the accepted schedules, or `null`.
Future<List<FocusSchedule>?> showRoutineAssistantSheet(BuildContext context) {
  return showModalBottomSheet<List<FocusSchedule>>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => const _RoutineSheet(),
  );
}

class _RoutineSheet extends ConsumerStatefulWidget {
  const _RoutineSheet();

  @override
  ConsumerState<_RoutineSheet> createState() => _RoutineSheetState();
}

class _RoutineSheetState extends ConsumerState<_RoutineSheet> {
  final _controller = TextEditingController();
  bool _working = false;
  RoutineSuggestion? _suggestion;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _generate() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _working) return;
    setState(() {
      _working = true;
      _suggestion = null;
    });
    final gateway = ref.read(gatewayProvider);
    final logger = ref.read(loggerProvider);
    RoutineSuggestion suggestion;
    try {
      suggestion = await gateway.generateRoutineSuggestion(text);
    } on Object catch (error) {
      // Only the failure is recorded - never the text that was typed.
      logger.failure('ai', 'routine suggestion', error);
      suggestion = const RoutineSuggestion(
        success: false,
        message: 'The on-device model could not be reached.',
      );
    }
    if (!mounted) return;
    setState(() {
      _working = false;
      _suggestion = suggestion;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final suggestion = _suggestion;
    final proposals = suggestion?.schedules ?? const <FocusSchedule>[];

    return Padding(
      padding: EdgeInsets.only(
        left: SvSpacing.md,
        right: SvSpacing.md,
        bottom: MediaQuery.viewInsetsOf(context).bottom + SvSpacing.md,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Describe your routine', style: theme.textTheme.titleLarge),
            const SizedBox(height: SvSpacing.xs),
            Text(
              'Apple Intelligence reads this on your iPhone and suggests schedules. Nothing you '
              'type leaves the device, and nothing is turned on until you review and confirm it.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: SvSpacing.md),
            TextField(
              controller: _controller,
              minLines: 3,
              maxLines: 6,
              maxLength: 600,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                hintText:
                    'I work Monday to Friday from 9 to 5 and sleep from 11 PM to 7 AM. '
                    'Block social media during those hours.',
              ),
            ),
            const SizedBox(height: SvSpacing.sm),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _working ? null : _generate,
                icon: const Icon(SvIcons.sparkle),
                label: Text(_working ? 'Thinking…' : 'Suggest schedules'),
              ),
            ),
            if (suggestion != null) ...[
              const SizedBox(height: SvSpacing.md),
              if (!suggestion.success)
                SvNotice(
                  tone: SvNoticeTone.caution,
                  message:
                      suggestion.message ??
                      'No suggestion could be made. Enter your hours by hand.',
                )
              else if (proposals.isEmpty)
                const SvNotice(
                  tone: SvNoticeTone.caution,
                  message: 'No protected hours could be recognised. Try naming days and times.',
                )
              else ...[
                Text('Suggested', style: theme.textTheme.titleSmall),
                const SizedBox(height: SvSpacing.sm),
                for (final schedule in proposals) _ProposalTile(schedule: schedule),
              ],
              for (final note in suggestion.notes)
                Padding(
                  padding: const EdgeInsets.only(top: SvSpacing.sm),
                  child: SvNotice(message: note),
                ),
              if (suggestion.success && proposals.isNotEmpty) ...[
                const SizedBox(height: SvSpacing.md),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(proposals),
                    child: const Text('Use these as a starting point'),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _ProposalTile extends StatelessWidget {
  const _ProposalTile({required this.schedule});

  final FocusSchedule schedule;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final use24Hour = use24HourTime(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: SvSpacing.sm),
      child: SvCard(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(
              child: Icon(SvIcons.forKind(schedule.kind), color: theme.colorScheme.primary),
            ),
            const SizedBox(width: SvSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(schedule.name, style: theme.textTheme.titleSmall),
                  for (final window in schedule.windows)
                    Text(
                      '${Weekdays.describe(window.weekdayMask)} · '
                      '${TimeFormat.range(window.startMinute, window.endMinute, use24Hour: use24Hour)}',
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
    );
  }
}
