import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/foundation.dart';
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
import '../../schedules/domain/schedule_models.dart';
import '../domain/deterministic_insights.dart';
import '../domain/insights_data.dart';
import 'insights_controller.dart';
import 'patterns_section.dart';

/// Local statistics. Everything on this screen is either a fact about the
/// configured schedule or something the native engine observed; the two are
/// labelled differently and never blended into a "time saved" figure.
class InsightsScreen extends ConsumerWidget {
  const InsightsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final insights = ref.watch(insightsProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Insights')),
      body: switch (insights) {
        AsyncData(:final value) => _InsightsBody(data: value),
        AsyncError(:final error) => Padding(
          padding: const EdgeInsets.all(SvSpacing.md),
          child: SvFailure(error: error, onRetry: () => ref.invalidate(insightsProvider)),
        ),
        _ => const SvLoading(label: 'Loading insights'),
      },
    );
  }
}

class _InsightsBody extends ConsumerWidget {
  const _InsightsBody({required this.data});

  final InsightsData data;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final enforces = ref.watch(enforcesProtectionProvider);
    final suggestions = DeterministicInsights.suggestions(data);
    final week = data.thisWeek;
    final month = data.thisMonth;
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    return ListView(
      padding: const EdgeInsets.fromLTRB(SvSpacing.md, 0, SvSpacing.md, SvSpacing.xl),
      children: [
        const SvSectionHeader('This week'),
        const _WeeklySummaryCard(),
        const SvSectionHeader('Scheduled protection'),
        SvCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${TimeFormat.hours(data.configuredMinutesPerWeek)} hours per week',
                style: theme.textTheme.titleLarge,
              ),
              Text('What your schedule calls for on each day.', style: muted),
              const SizedBox(height: SvSpacing.md),
              HoursBarChart(
                values: [for (final minutes in data.configuredMinutesPerWeekday) minutes / 60],
                labels: Weekdays.initials,
                spokenLabels: Weekdays.longNames,
                highlightIndex: data.now.weekday - 1,
              ),
            ],
          ),
        ),
        const SvSectionHeader('Observed'),
        if (!data.hasHistory)
          const SvNotice(
            message:
                'History appears after your first protected day. It records when a shield was '
                'actually applied, as reported by iOS.',
          )
        else ...[
          SvCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${TimeFormat.minutes(data.observedMinutesThisWeek)} with a shield applied',
                  style: theme.textTheme.titleLarge,
                ),
                Text(
                  'iOS starts a session when the phone is first used inside a protected window, '
                  'so a night you never picked it up shows no time here.',
                  style: muted,
                ),
                const SizedBox(height: SvSpacing.md),
                HoursBarChart(
                  values: [for (final day in week) day.observedMinutes / 60],
                  labels: [for (final day in week) Weekdays.initials[day.day.weekday - 1]],
                  spokenLabels: [for (final day in week) Weekdays.longNames[day.day.weekday - 1]],
                ),
              ],
            ),
          ),
          const SizedBox(height: SvSpacing.sm),
          SvCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                _FigureRow(
                  icon: SvIcons.streak,
                  label: 'Current streak',
                  value: '${data.streakDays} ${data.streakDays == 1 ? 'day' : 'days'}',
                  note: 'Days in a row protection stayed intact',
                ),
                const Divider(indent: SvSpacing.md),
                _FigureRow(
                  icon: SvIcons.verified,
                  label: 'Intact days this week',
                  value:
                      '${data.intactDaysThisWeek} of ${week.where((day) => day.hadScheduledProtection).length}',
                ),
                const Divider(indent: SvSpacing.md),
                _FigureRow(
                  icon: SvIcons.schedule,
                  label: 'Intact days this month',
                  value:
                      '${data.intactDaysThisMonth} of ${month.where((day) => day.hadScheduledProtection).length}',
                ),
                const Divider(indent: SvSpacing.md),
                _FigureRow(
                  icon: SvIcons.shield,
                  label: 'Protection sessions this week',
                  value: '${data.sessionsThisWeek}',
                ),
                const Divider(indent: SvSpacing.md),
                _FigureRow(
                  icon: SvIcons.back,
                  label: '“Go Back” taps this week',
                  value: '${data.shieldDismissalsThisWeek}',
                  note: 'Taps on the shield button, not attempts to open an app',
                ),
              ],
            ),
          ),
        ],
        const SvSectionHeader('Patterns'),
        const PatternsSection(),
        if (enforces && defaultTargetPlatform == TargetPlatform.iOS) ...[
          const SvSectionHeader('Screen Time'),
          const SvCard(padding: EdgeInsets.zero, child: UsageReportView(days: 7)),
          Padding(
            padding: const EdgeInsets.only(top: SvSpacing.xs, left: SvSpacing.xs),
            child: Text(
              'Drawn by iOS. Apple does not let apps read these figures, so ScrollVow cannot '
              'store, total or export them.',
              style: muted,
            ),
          ),
        ],
        if (suggestions.isNotEmpty) ...[
          const SvSectionHeader('Suggestions'),
          for (final suggestion in suggestions)
            Padding(
              padding: const EdgeInsets.only(bottom: SvSpacing.sm),
              child: SvCard(
                padding: EdgeInsets.zero,
                child: ListTile(
                  title: Text(suggestion.title),
                  subtitle: Text(suggestion.detail),
                  trailing: const Icon(SvIcons.chevron),
                  onTap: () => context.go(Routes.schedule),
                ),
              ),
            ),
          Text('Suggestions never change anything by themselves.', style: muted),
        ],
        const SvSectionHeader('Your week'),
        SvCard(
          padding: EdgeInsets.zero,
          child: ListTile(
            key: const Key('week-review-link'),
            leading: const Icon(SvIcons.insights),
            title: const Text('Week in review'),
            subtitle: const Text('The last seven days beside the seven before, in plain words.'),
            trailing: const Icon(SvIcons.chevron),
            onTap: () => context.go(Routes.weekReview),
          ),
        ),
        const SvSectionHeader('Ask'),
        SvCard(
          padding: EdgeInsets.zero,
          child: ListTile(
            leading: const Icon(SvIcons.chat),
            title: const Text('Ask about your routine'),
            subtitle: const Text('A read-only assistant that answers from the figures above.'),
            trailing: const Icon(SvIcons.chevron),
            onTap: () => context.go(Routes.assistant),
          ),
        ),
      ],
    );
  }
}

class _WeeklySummaryCard extends ConsumerStatefulWidget {
  const _WeeklySummaryCard();

  @override
  ConsumerState<_WeeklySummaryCard> createState() => _WeeklySummaryCardState();
}

class _WeeklySummaryCardState extends ConsumerState<_WeeklySummaryCard> {
  bool _generating = false;

  Future<void> _generate() async {
    setState(() => _generating = true);
    await ref.read(weeklySummaryProvider.notifier).generate();
    if (mounted) setState(() => _generating = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final summary = ref.watch(weeklySummaryProvider).value;
    final aiAvailable = ref.watch(aiAvailabilityProvider).value?.isAvailable ?? false;
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    return SvCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(summary?.deterministic ?? 'Loading…', style: theme.textTheme.bodyLarge),
          if (summary?.generated != null) ...[
            const Divider(height: SvSpacing.lg),
            Text(summary!.generated!, style: theme.textTheme.bodyLarge),
            const SizedBox(height: SvSpacing.xs),
            Text(
              'Written on this iPhone by Apple Intelligence, using only the figures on this page.',
              style: muted,
            ),
          ],
          if (summary?.generationNote != null) ...[
            const SizedBox(height: SvSpacing.sm),
            Text(summary!.generationNote!, style: muted),
          ],
          if (aiAvailable) ...[
            const SizedBox(height: SvSpacing.sm),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _generating ? null : _generate,
                icon: const Icon(SvIcons.sparkle, size: 18),
                label: Text(_generating ? 'Writing…' : 'Write a summary on device'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _FigureRow extends StatelessWidget {
  const _FigureRow({required this.icon, required this.label, required this.value, this.note});

  final IconData icon;
  final String label;
  final String value;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      leading: Icon(icon),
      title: Text(label),
      subtitle: note == null ? null : Text(note!),
      trailing: Text(value, style: theme.textTheme.titleMedium),
    );
  }
}

/// A small bar chart of hours. The drawing is hidden from assistive
/// technology and replaced by a sentence listing the same values.
class HoursBarChart extends StatelessWidget {
  const HoursBarChart({
    super.key,
    required this.values,
    required this.labels,
    required this.spokenLabels,
    this.highlightIndex,
  });

  final List<double> values;
  final List<String> labels;
  final List<String> spokenLabels;
  final int? highlightIndex;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (values.isEmpty) return const SizedBox.shrink();

    final peak = values.reduce((a, b) => a > b ? a : b);
    final maxY = peak <= 0 ? 1.0 : (peak * 1.15);
    final spoken = [
      for (var index = 0; index < values.length; index++)
        '${spokenLabels[index]} ${TimeFormat.minutes((values[index] * 60).round())}',
    ].join(', ');

    return Semantics(
      label: spoken,
      child: ExcludeSemantics(
        child: SizedBox(
          height: 140,
          child: BarChart(
            BarChartData(
              alignment: BarChartAlignment.spaceAround,
              minY: 0,
              maxY: maxY,
              barTouchData: const BarTouchData(enabled: false),
              gridData: const FlGridData(show: false),
              borderData: FlBorderData(show: false),
              titlesData: FlTitlesData(
                leftTitles: const AxisTitles(),
                rightTitles: const AxisTitles(),
                topTitles: const AxisTitles(),
                bottomTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 26,
                    interval: 1,
                    getTitlesWidget: (value, meta) {
                      final index = value.round();
                      if (index < 0 || index >= labels.length || value != index.toDouble()) {
                        return const SizedBox.shrink();
                      }
                      return Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          labels[index],
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: index == highlightIndex
                                ? theme.colorScheme.primary
                                : theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              barGroups: [
                for (var index = 0; index < values.length; index++)
                  BarChartGroupData(
                    x: index,
                    barRods: [
                      BarChartRodData(
                        toY: values[index],
                        width: 18,
                        borderRadius: BorderRadius.circular(6),
                        color: highlightIndex == null || index == highlightIndex
                            ? theme.colorScheme.primary
                            : theme.colorScheme.primary.withValues(alpha: 0.45),
                      ),
                    ],
                  ),
              ],
            ),
            duration: svMotion(context, const Duration(milliseconds: 150)),
          ),
        ),
      ),
    );
  }
}

/// Apple's Screen Time report, embedded as a native view. The report
/// extension renders it in its own sandbox; the Flutter side sees no data.
class UsageReportView extends StatelessWidget {
  const UsageReportView({super.key, required this.days});

  final int days;

  static const String viewType = 'scrollvow/usage_report';

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 150,
      child: UiKitView(
        viewType: viewType,
        creationParams: <String, Object>{'days': days},
        creationParamsCodec: const StandardMessageCodec(),
      ),
    );
  }
}
