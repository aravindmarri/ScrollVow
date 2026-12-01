import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../../core/platform/protection_models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/schedule_inputs.dart';
import '../../../shared/widgets/sv_widgets.dart';
import '../../protection/presentation/change_flow.dart';
import '../domain/vow_sense.dart';
import 'insights_controller.dart';

/// VowSense on the Insights tab: what stands out in the last four weeks, and
/// what the user might do about it. Nothing here changes anything until the
/// user chooses it, and then it goes through the usual change flow.
class PatternsSection extends ConsumerWidget {
  const PatternsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final report = ref.watch(vowSenseProvider);
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final use24Hour = use24HourTime(context);

    return switch (report) {
      AsyncData(:final value) when value.isEmpty => const SvNotice(
        key: Key('patterns-none'),
        message:
            'Nothing stands out yet. Patterns appear once enough shield taps, changes or '
            'protected days have been recorded on this phone.',
      ),
      AsyncData(:final value) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final pattern in value.patterns)
            Padding(
              padding: const EdgeInsets.only(bottom: SvSpacing.sm),
              child: SvCard(
                key: Key('pattern-${pattern.kind.name}'),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ExcludeSemantics(
                      child: Icon(_iconFor(pattern.kind), color: theme.colorScheme.primary),
                    ),
                    const SizedBox(width: SvSpacing.md),
                    Expanded(
                      child: Text(VowSenseWording.pattern(pattern, use24Hour: use24Hour)),
                    ),
                  ],
                ),
              ),
            ),
          for (final suggestion in value.suggestions)
            Padding(
              padding: const EdgeInsets.only(bottom: SvSpacing.sm),
              child: SvCard(
                padding: EdgeInsets.zero,
                child: ListTile(
                  key: Key('suggestion-${suggestion.kind.name}'),
                  leading: const ExcludeSemantics(child: Icon(SvIcons.sparkle)),
                  title: Text(VowSenseWording.suggestionTitle(suggestion)),
                  subtitle: Text(VowSenseWording.suggestionDetail(suggestion)),
                  trailing: const ExcludeSemantics(child: Icon(SvIcons.chevron)),
                  onTap: () => _act(context, ref, suggestion),
                ),
              ),
            ),
          Text(
            'Found by counting what this phone recorded in the last four weeks. Nothing is '
            'estimated and nothing leaves the device.',
            style: muted,
          ),
        ],
      ),
      AsyncError(:final error) => SvFailure(
        error: error,
        onRetry: () => ref.invalidate(vowSenseProvider),
      ),
      _ => const SvLoading(label: 'Looking for patterns'),
    };
  }

  static IconData _iconFor(PatternKind kind) => switch (kind) {
    PatternKind.tapsByTime => SvIcons.clock,
    PatternKind.tapsByWeekday => SvIcons.schedule,
    PatternKind.lateRequests => SvIcons.theme,
    PatternKind.withdrawnRequests => SvIcons.pending,
    PatternKind.steadyDays => SvIcons.streak,
  };

  static Future<void> _act(
    BuildContext context,
    WidgetRef ref,
    VowSenseSuggestion suggestion,
  ) async {
    switch (suggestion.kind) {
      case SuggestionKind.makeVow:
        context.go(Routes.vowNew);
      case SuggestionKind.longerWait:
        final minutes = suggestion.cooldownMinutes;
        if (minutes == null) return;
        final title = VowSenseWording.suggestionTitle(suggestion);
        // Lengthening the wait applies at once, so the user says yes first.
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text('$title?'),
            content: const Text(
              'Every change that weakens protection would wait this long before it applies. '
              'Shortening the wait again later would itself have to wait.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Not now'),
              ),
              FilledButton(
                key: const Key('suggestion-confirm'),
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('Make it wait'),
              ),
            ],
          ),
        );
        if (confirmed != true || !context.mounted) return;
        await runPolicyChange(
          context,
          ref,
          PolicyChangeRequest.setCooldownMinutes(minutes),
          description: title,
        );
    }
  }
}
