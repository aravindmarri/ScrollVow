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

/// The native engine's change history, newest first. Read again whenever the
/// policy changes, since every change adds to it.
final changeHistoryProvider = FutureProvider.autoDispose<List<ChangeRecord>>((ref) async {
  ref.watch(policyProvider);
  return ref.watch(gatewayProvider).getChangeHistory();
});

/// Every change requested, waited for, cancelled and applied, as the engine
/// recorded it on this iPhone.
class ChangeHistoryScreen extends ConsumerWidget {
  const ChangeHistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(changeHistoryProvider);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: () => context.go(Routes.settings),
          icon: const Icon(SvIcons.back),
          tooltip: 'Back',
        ),
        title: const Text('Change history'),
      ),
      body: switch (history) {
        AsyncData(:final value) => ListView(
          padding: const EdgeInsets.fromLTRB(
            SvSpacing.md,
            SvSpacing.sm,
            SvSpacing.md,
            SvSpacing.xl,
          ),
          children: [
            const SvNotice(
              message:
                  'Kept on this iPhone only, and never in the diagnostics file. It records what '
                  'was asked of ScrollVow. It cannot record Screen Time access being turned off '
                  'in Settings or the app being deleted, and deleting the app deletes it.',
            ),
            const SizedBox(height: SvSpacing.md),
            if (value.isEmpty)
              const SvNotice(message: 'No changes yet.')
            else
              ...ChangeHistoryList.entries(context, ref, value),
          ],
        ),
        AsyncError(:final error) => Padding(
          padding: const EdgeInsets.all(SvSpacing.md),
          child: SvFailure(error: error, onRetry: () => ref.invalidate(changeHistoryProvider)),
        ),
        _ => const SvLoading(label: 'Loading the history'),
      },
    );
  }
}

/// The rows of a change history, grouped by day. Shared by the full history
/// and a vow's own.
abstract final class ChangeHistoryList {
  static List<Widget> entries(BuildContext context, WidgetRef ref, List<ChangeRecord> records) {
    final now = ref.watch(clockProvider).now();
    final rows = <Widget>[];
    String? day;
    for (final record in records) {
      final label = _dayLabel(record.at, now);
      if (label != day) {
        day = label;
        rows.add(SvSectionHeader(label));
      }
      rows.add(
        Padding(
          padding: const EdgeInsets.only(bottom: SvSpacing.sm),
          child: ChangeRecordTile(record: record),
        ),
      );
    }
    return rows;
  }

  static String _dayLabel(DateTime at, DateTime now) {
    final days =
        DateTime(
          now.year,
          now.month,
          now.day,
        ).difference(DateTime(at.year, at.month, at.day)).inHours ~/
        24;
    if (days == 0) return 'Today';
    if (days == 1) return 'Yesterday';
    return TimeFormat.shortDate(at);
  }
}

class ChangeRecordTile extends StatelessWidget {
  const ChangeRecordTile({super.key, required this.record});

  final ChangeRecord record;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = SvStatusColors.of(context);
    final time = TimeFormat.minuteOfDay(
      record.at.hour * 60 + record.at.minute,
      use24Hour: use24HourTime(context),
    );
    final (icon, color) = switch (record.event) {
      ChangeEvent.scheduled => (SvIcons.pending, status.attention),
      ChangeEvent.cancelled || ChangeEvent.dropped => (SvIcons.close, status.neutral),
      ChangeEvent.activated => (SvIcons.shield, theme.colorScheme.primary),
      ChangeEvent.applied ||
      ChangeEvent.appliedAfterWait => (SvIcons.check, theme.colorScheme.primary),
    };
    final details = [
      '${record.event.label} · $time',
      if (record.event == ChangeEvent.scheduled && record.delaySeconds > 0)
        record.reasons.isEmpty
            ? 'Waits ${TimeFormat.delay((record.delaySeconds / 60).round())}'
            : 'Waits ${TimeFormat.delay((record.delaySeconds / 60).round())} because it '
                  '${record.reasons.map((reason) => reason.explanation).join(', and ')}',
      if (record.event == ChangeEvent.appliedAfterWait && record.delaySeconds > 0)
        'After waiting ${TimeFormat.delay((record.delaySeconds / 60).round())}',
    ];
    return SvCard(
      padding: const EdgeInsets.all(SvSpacing.md),
      child: MergeSemantics(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(child: Icon(icon, color: color, size: 20)),
            const SizedBox(width: SvSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(record.summary, style: theme.textTheme.titleSmall),
                  const SizedBox(height: 2),
                  for (final line in details)
                    Text(
                      line,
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
