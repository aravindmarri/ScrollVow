import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../app/routes.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utilities/time_format.dart';
import '../../../shared/widgets/sv_widgets.dart';
import '../../protection/presentation/protection_controllers.dart';
import '../../reset/data/reset_store.dart';
import '../../settings/presentation/shield_messages_controller.dart';
import '../domain/week_review.dart';

/// The last seven days beside the seven before, from what this phone
/// recorded. Counting only; nothing leaves the device.
final weekReviewProvider = FutureProvider.autoDispose<WeekReview>((ref) async {
  final policy = await ref.watch(policyProvider.future);
  ref.watch(protectionStatusProvider);
  final now = ref.watch(clockProvider).now();
  final repository = ref.watch(repositoryProvider);
  final gateway = ref.watch(gatewayProvider);
  final resets = ref.watch(resetStoreProvider);

  final since = DateTime(now.year, now.month, now.day - 13);
  return WeekReview.build(
    now: now,
    days: await repository.recentSummaries(days: 14),
    changes: await gateway.getChangeHistory(),
    resets: await resets.entriesSince(since),
    vows: policy.vows,
  );
});

/// Insights → Your week: a few sentences, the numbers behind them, and one
/// line to carry into next week on the blocked-app screen.
class WeekReviewScreen extends ConsumerStatefulWidget {
  const WeekReviewScreen({super.key});

  @override
  ConsumerState<WeekReviewScreen> createState() => _WeekReviewScreenState();
}

class _WeekReviewScreenState extends ConsumerState<WeekReviewScreen> {
  final _intention = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _intention.dispose();
    super.dispose();
  }

  Future<void> _carry() async {
    final text = _intention.text.trim();
    if (text.isEmpty) return;
    setState(() => _saving = true);
    var saved = false;
    try {
      saved = await ref.read(shieldMessagesProvider.notifier).approve(text, fromModel: false);
    } on Object catch (error) {
      ref.read(loggerProvider).failure('week', 'intention on the shield', error);
    }
    if (!mounted) return;
    setState(() => _saving = false);
    if (saved) _intention.clear();
    showSvSnack(
      context,
      saved
          ? 'It will be shown on the blocked-app screen.'
          : 'It was not added: it is already there, or the list of messages is full.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final review = ref.watch(weekReviewProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Your week')),
      body: switch (review) {
        AsyncData(:final value) => _body(context, value),
        AsyncError(:final error) => Padding(
          padding: const EdgeInsets.all(SvSpacing.md),
          child: SvNotice(
            tone: SvNoticeTone.caution,
            message: 'The week could not be read. ${SvFailure.describe(error)}',
          ),
        ),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }

  Widget _body(BuildContext context, WeekReview review) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final to = DateTime(review.from.year, review.from.month, review.from.day + 6);
    final period = '${TimeFormat.dayAndMonth(review.from)} to ${TimeFormat.dayAndMonth(to)}';
    return ListView(
      padding: const EdgeInsets.all(SvSpacing.md),
      children: [
        Text(period, style: theme.textTheme.titleMedium),
        const SizedBox(height: SvSpacing.sm),
        SvCard(
          key: const Key('week-sentences'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final line in review.sentences())
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: SvSpacing.xs),
                  child: Text(line, style: theme.textTheme.bodyLarge),
                ),
            ],
          ),
        ),
        if (!review.isEmpty) ...[
          const SvSectionHeader('The numbers'),
          SvCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                _row('Protected', TimeFormat.minutes(review.protectedMinutes.thisWeek)),
                _row('Days held', '${review.intactDays} of ${review.recordedDays}'),
                _row('Turned back from a blocked app', '${review.goBackTaps.thisWeek}'),
                _row('Did something else instead', '${review.resets.thisWeek}'),
                _row(
                  'Weakening changes cancelled while waiting',
                  '${review.weakeningCancelled} of ${review.weakeningRequested}',
                ),
                _row('Planned days kept', '${review.plansKept} of ${review.plansMade}'),
              ],
            ),
          ),
          const SizedBox(height: SvSpacing.xs),
          Text(
            'Counted from what this phone recorded. Nothing is estimated or sent.',
            style: muted,
          ),
          const SizedBox(height: SvSpacing.sm),
          OutlinedButton.icon(
            key: const Key('week-copy'),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: review.shareText(period: period)));
              if (context.mounted) {
                showSvSnack(context, 'Copied. Paste it to whoever helps you keep to your plan.');
              }
            },
            icon: const Icon(Icons.copy_rounded),
            label: const Text('Copy to send to someone'),
          ),
        ],
        const SvSectionHeader('Next week'),
        SvCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const Key('week-intention'),
                controller: _intention,
                maxLength: ShieldMessagesController.maxLength,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Next week I want to',
                  hintText: 'Read before bed instead of scrolling',
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: SvSpacing.sm),
              FilledButton(
                key: const Key('week-carry'),
                onPressed: _intention.text.trim().isEmpty || _saving ? null : _carry,
                child: const Text('Show it on the blocked-app screen'),
              ),
            ],
          ),
        ),
        const SizedBox(height: SvSpacing.sm),
        OutlinedButton(
          key: const Key('week-plan-tomorrow'),
          onPressed: () => context.go(Routes.planTomorrow),
          child: const Text('Plan tomorrow'),
        ),
      ],
    );
  }

  Widget _row(String label, String value) => MergeSemantics(
    child: ListTile(
      dense: true,
      title: Text(label),
      trailing: Text(value, style: Theme.of(context).textTheme.titleMedium),
    ),
  );
}
