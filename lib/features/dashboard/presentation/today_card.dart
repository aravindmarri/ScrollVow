import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utilities/time_format.dart';
import '../../../shared/widgets/schedule_inputs.dart';
import '../../../shared/widgets/sv_widgets.dart';
import '../../protection/presentation/protection_controllers.dart';
import '../domain/today_plan.dart';

/// Today and tomorrow from the simulator, rebuilt when the policy changes.
final todayPlanProvider = FutureProvider.autoDispose<TodayPlan>((ref) async {
  ref.watch(policyProvider);
  final simulation = await ref.read(gatewayProvider).simulatePolicy(dayCount: 2);
  return TodayPlan.from(simulation, ref.read(clockProvider).now());
});

/// Home's picture of the day: a 24-hour strip with protected stretches and
/// a marker for now, and what is left of the day in words.
class TodayCard extends ConsumerWidget {
  const TodayCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plan = ref.watch(todayPlanProvider).value;
    if (plan == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final use24Hour = use24HourTime(context);
    final summary = todaySummary(plan, use24Hour: use24Hour);

    return SvCard(
      key: const Key('today-card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            container: true,
            label: summary,
            child: ExcludeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _DayStrip(plan: plan),
                  const SizedBox(height: SvSpacing.xs),
                  Row(
                    children: [
                      for (final label in ['00', '06', '12', '18', '24'])
                        Expanded(
                          child: Text(
                            label,
                            textAlign: switch (label) {
                              '00' => TextAlign.start,
                              '24' => TextAlign.end,
                              _ => TextAlign.center,
                            },
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: SvSpacing.sm),
                  Text(summary, style: theme.textTheme.bodyMedium),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The plan in one or two sentences, for the card and for VoiceOver.
String todaySummary(TodayPlan plan, {required bool use24Hour}) {
  String at(int minute) => TimeFormat.minuteOfDay(minute % 1440, use24Hour: use24Hour);
  if (plan.isEmpty) return 'Nothing is scheduled to be protected today.';
  final current = plan.current;
  final next = plan.next;
  final parts = <String>[];
  if (current != null) {
    parts.add(
      current.runsPastMidnight
          ? 'Protected now, past midnight.'
          : 'Protected now, until ${at(current.endMinute)}.',
    );
  } else if (next != null) {
    parts.add('Free until ${at(next.startMinute)}.');
  } else {
    parts.add('Nothing more is protected today.');
  }
  final left = plan.protectedMinutesLeft;
  if (left > 0) {
    parts.add('${TimeFormat.minutes(left)} of protection left today.');
  }
  return parts.join(' ');
}

class _DayStrip extends StatelessWidget {
  const _DayStrip({required this.plan});

  final TodayPlan plan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: 20,
      width: double.infinity,
      child: CustomPaint(
        painter: _DayStripPainter(
          plan: plan,
          track: theme.colorScheme.surfaceContainerHighest,
          fill: SvStatusColors.of(context).protected,
          past: theme.colorScheme.onSurface.withValues(alpha: 0.35),
          marker: theme.colorScheme.onSurface,
        ),
      ),
    );
  }
}

class _DayStripPainter extends CustomPainter {
  _DayStripPainter({
    required this.plan,
    required this.track,
    required this.fill,
    required this.past,
    required this.marker,
  });

  final TodayPlan plan;
  final Color track;
  final Color fill;
  final Color past;
  final Color marker;

  @override
  void paint(Canvas canvas, Size size) {
    final length = plan.dayLength <= 0 ? 1440 : plan.dayLength;
    double x(int minute) => size.width * (minute.clamp(0, length) / length);
    const barHeight = 12.0;
    final top = (size.height - barHeight) / 2;
    final radius = const Radius.circular(6);
    canvas.drawRRect(
      RRect.fromLTRBR(0, top, size.width, top + barHeight, radius),
      Paint()..color = track,
    );
    final fillPaint = Paint()..color = fill;
    for (final window in plan.windows) {
      canvas.drawRRect(
        RRect.fromLTRBR(x(window.startMinute), top, x(window.endMinute), top + barHeight, radius),
        fillPaint,
      );
    }
    // The part of the day already gone is dimmed.
    canvas.drawRRect(
      RRect.fromLTRBR(0, top, x(plan.nowMinute), top + barHeight, radius),
      Paint()..color = past.withValues(alpha: 0.25),
    );
    final nowX = x(plan.nowMinute);
    canvas.drawRRect(
      RRect.fromLTRBR(nowX - 1.5, 0, nowX + 1.5, size.height, const Radius.circular(1.5)),
      Paint()..color = marker,
    );
  }

  @override
  bool shouldRepaint(_DayStripPainter old) =>
      old.plan != plan || old.fill != fill || old.track != track || old.marker != marker;
}
