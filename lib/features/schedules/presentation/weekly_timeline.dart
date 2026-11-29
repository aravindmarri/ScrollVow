import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utilities/time_format.dart';
import '../domain/schedule_models.dart';
import '../domain/week_coverage.dart';

/// A week at a glance: one row per day, protected stretches filled in.
///
/// The picture is decorative for assistive technology; each row carries a
/// spoken description of the same information ("Monday, 16 hours protected:
/// midnight to 7, 9 to 17, 23 to midnight").
class WeeklyTimeline extends StatelessWidget {
  const WeeklyTimeline({super.key, required this.schedules, this.highlightDay});

  final List<FocusSchedule> schedules;

  /// Monday-based weekday index to emphasise, usually today.
  final int? highlightDay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final coverage = WeekCoverage.ofSchedules(schedules);
    final use24Hour = MediaQuery.alwaysUse24HourFormatOf(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var day = 0; day < 7; day++)
          _DayRow(
            day: day,
            segments: coverage.segmentsOnWeekday(day),
            protectedMinutes: coverage.minutesOnWeekday(day),
            highlighted: day == highlightDay,
            use24Hour: use24Hour,
          ),
        const SizedBox(height: SvSpacing.xs),
        // Hour scale.
        ExcludeSemantics(
          child: Padding(
            padding: const EdgeInsets.only(left: _DayRow.labelWidth),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (final hour in const [0, 6, 12, 18, 24])
                  Text(
                    use24Hour
                        ? hour.toString().padLeft(2, '0')
                        : (hour % 12 == 0 ? '12' : '${hour % 12}'),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _DayRow extends StatelessWidget {
  const _DayRow({
    required this.day,
    required this.segments,
    required this.protectedMinutes,
    required this.highlighted,
    required this.use24Hour,
  });

  static const double labelWidth = 44;

  final int day;
  final List<(int, int)> segments;
  final int protectedMinutes;
  final bool highlighted;
  final bool use24Hour;

  String get _spoken {
    if (segments.isEmpty) return '${Weekdays.longNames[day]}, no protected time';
    final ranges = segments
        .map(
          (segment) =>
              '${TimeFormat.minuteOfDay(segment.$1, use24Hour: use24Hour)} to '
              '${TimeFormat.minuteOfDay(segment.$2 % 1440, use24Hour: use24Hour)}',
        )
        .join(', ');
    return '${Weekdays.longNames[day]}, ${TimeFormat.minutes(protectedMinutes)} protected: $ranges';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      label: _spoken,
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            children: [
              SizedBox(
                width: labelWidth,
                child: Text(
                  Weekdays.shortNames[day],
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: highlighted
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurfaceVariant,
                    fontWeight: highlighted ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
              Expanded(
                child: SizedBox(
                  height: 14,
                  child: CustomPaint(
                    painter: _TimelinePainter(
                      segments: segments,
                      track: theme.colorScheme.surfaceContainerHighest,
                      fill: theme.colorScheme.primary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TimelinePainter extends CustomPainter {
  const _TimelinePainter({required this.segments, required this.track, required this.fill});

  final List<(int, int)> segments;
  final Color track;
  final Color fill;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = Radius.circular(size.height / 2);
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, radius), Paint()..color = track);
    final paint = Paint()..color = fill;
    for (final (start, end) in segments) {
      final left = size.width * start / 1440;
      final right = size.width * end / 1440;
      // Keep very short windows visible.
      final width = (right - left) < 2 ? 2.0 : right - left;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(left, 0, width, size.height), radius),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_TimelinePainter oldDelegate) =>
      oldDelegate.track != track ||
      oldDelegate.fill != fill ||
      oldDelegate.segments.length != segments.length ||
      !_sameSegments(oldDelegate.segments, segments);

  static bool _sameSegments(List<(int, int)> a, List<(int, int)> b) {
    for (var index = 0; index < a.length; index++) {
      if (a[index] != b[index]) return false;
    }
    return true;
  }
}
