import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utilities/time_format.dart';
import '../../../shared/widgets/schedule_inputs.dart';
import '../../../shared/widgets/sv_widgets.dart';
import '../../protection/presentation/protection_controllers.dart';
import '../domain/routine_ideas.dart';
import '../domain/schedule_models.dart';

/// Schedule → Ready-made routines: common ways people protect their time,
/// each opened in the editor to adjust before anything is saved.
class RoutineIdeasScreen extends ConsumerWidget {
  const RoutineIdeasScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final schedules = ref.watch(policyProvider).value?.schedules ?? const <FocusSchedule>[];
    final use24Hour = use24HourTime(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Ready-made routines')),
      body: ListView(
        padding: const EdgeInsets.all(SvSpacing.md),
        children: [
          Text(
            'Pick one to open it in the editor. Change the hours to fit your day; nothing is '
            'protected until you save it.',
            style: theme.textTheme.bodyLarge,
          ),
          const SizedBox(height: SvSpacing.md),
          for (final idea in RoutineIdeas.all)
            Padding(
              padding: const EdgeInsets.only(bottom: SvSpacing.sm),
              child: SvCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(idea.title, style: theme.textTheme.titleMedium),
                    const SizedBox(height: SvSpacing.xs),
                    Text(
                      [
                        for (final window in idea.windows)
                          '${Weekdays.describe(window.weekdayMask)}, '
                              '${TimeFormat.range(window.startMinute, window.endMinute, use24Hour: use24Hour)}',
                      ].join('; '),
                      style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.primary),
                    ),
                    const SizedBox(height: SvSpacing.xs),
                    Text(idea.why),
                    const SizedBox(height: SvSpacing.sm),
                    if (idea.isCoveredBy(schedules))
                      Text(
                        'You already protect these hours.',
                        key: Key('idea-covered-${idea.key}'),
                        style: theme.textTheme.bodySmall,
                      )
                    else
                      Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton(
                          key: Key('idea-${idea.key}'),
                          onPressed: () => context.go(Routes.scheduleEdit, extra: idea),
                          child: Text('Use “${idea.title}”'),
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
