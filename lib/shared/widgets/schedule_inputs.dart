import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoDatePicker, CupertinoDatePickerMode;
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utilities/time_format.dart';
import '../../features/schedules/domain/schedule_models.dart';
import '../../features/schedules/domain/schedule_validator.dart';
import 'sv_widgets.dart';

/// Whether times should be shown on a 24-hour clock, following the device.
bool use24HourTime(BuildContext context) => MediaQuery.alwaysUse24HourFormatOf(context);

/// Shows the native-feeling wheel picker and returns the chosen minute of the
/// day, or `null` when dismissed.
Future<int?> showMinuteOfDayPicker(
  BuildContext context, {
  required int initialMinute,
  required String title,
}) {
  var selected = initialMinute % 1440;
  // The wheel can step in fives only when the starting value is a multiple of
  // five; otherwise it must offer every minute.
  final interval = selected % 5 == 0 ? 5 : 1;

  return showModalBottomSheet<int>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) {
      final theme = Theme.of(sheetContext);
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(SvSpacing.md, 0, SvSpacing.md, SvSpacing.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, style: theme.textTheme.titleMedium),
              SizedBox(
                height: 200,
                child: CupertinoDatePicker(
                  mode: CupertinoDatePickerMode.time,
                  initialDateTime: DateTime(2024, 1, 1, selected ~/ 60, selected % 60),
                  minuteInterval: interval,
                  use24hFormat: use24HourTime(sheetContext),
                  onDateTimeChanged: (value) => selected = value.hour * 60 + value.minute,
                ),
              ),
              const SizedBox(height: SvSpacing.sm),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.of(sheetContext).pop(selected),
                  child: const Text('Done'),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// A tappable field showing a time; opens the wheel picker.
class TimeField extends StatelessWidget {
  const TimeField({super.key, required this.label, required this.minute, required this.onChanged});

  final String label;
  final int minute;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = TimeFormat.minuteOfDay(minute, use24Hour: use24HourTime(context));
    Future<void> pick() async {
      final picked = await showMinuteOfDayPicker(context, initialMinute: minute, title: label);
      if (picked != null) onChanged(picked);
    }

    // The visual content is replaced by one spoken description, so the tap
    // has to be offered on the Semantics node itself.
    return Semantics(
      button: true,
      label: '$label, $text',
      onTap: pick,
      child: ExcludeSemantics(
        child: InkWell(
          borderRadius: BorderRadius.circular(SvSpacing.radiusSmall),
          onTap: pick,
          child: Container(
            constraints: const BoxConstraints(minHeight: 60),
            padding: const EdgeInsets.symmetric(horizontal: SvSpacing.md, vertical: 10),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(SvSpacing.radiusSmall),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                Text(text, style: theme.textTheme.titleLarge),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Seven toggles, Monday to Sunday.
///
/// Every toggle is a full 44pt square, Apple's minimum touch target. On a
/// screen too narrow for seven of them in a row they wrap onto a second line
/// rather than shrink.
class WeekdaySelector extends StatelessWidget {
  const WeekdaySelector({super.key, required this.mask, required this.onChanged});

  final int mask;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        runSpacing: SvSpacing.xs,
        children: [
          for (var index = 0; index < 7; index++)
            Semantics(
              button: true,
              selected: Weekdays.contains(mask, index),
              label: Weekdays.longNames[index],
              onTap: () => onChanged(mask ^ (1 << index)),
              child: ExcludeSemantics(
                child: InkWell(
                  key: Key('weekday-$index'),
                  customBorder: const CircleBorder(),
                  onTap: () => onChanged(mask ^ (1 << index)),
                  child: SizedBox.square(
                    dimension: SvSpacing.minTouchTarget,
                    child: Center(
                      child: Container(
                        width: 36,
                        height: 36,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Weekdays.contains(mask, index)
                              ? theme.colorScheme.primary
                              : theme.colorScheme.surfaceContainerHigh,
                        ),
                        child: Text(
                          Weekdays.initials[index],
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: Weekdays.contains(mask, index)
                                ? theme.colorScheme.onPrimary
                                : theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Editor for one [ScheduleWindow]: days, start and end.
class WindowEditor extends StatelessWidget {
  const WindowEditor({
    super.key,
    required this.window,
    required this.onChanged,
    this.onRemove,
    this.startLabel = 'Starts',
    this.endLabel = 'Ends',
  });

  final ScheduleWindow window;
  final ValueChanged<ScheduleWindow> onChanged;
  final VoidCallback? onRemove;
  final String startLabel;
  final String endLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final problem = _problem;
    return SvCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  window.weekdayMask == 0
                      ? 'No days selected'
                      : Weekdays.describe(window.weekdayMask),
                  style: theme.textTheme.titleSmall,
                ),
              ),
              if (onRemove != null)
                IconButton(
                  onPressed: onRemove,
                  icon: const Icon(SvIcons.delete),
                  tooltip: 'Remove these hours',
                ),
            ],
          ),
          const SizedBox(height: SvSpacing.sm),
          WeekdaySelector(
            mask: window.weekdayMask,
            onChanged: (mask) => onChanged(window.copyWith(weekdayMask: mask)),
          ),
          const SizedBox(height: SvSpacing.md),
          Row(
            children: [
              Expanded(
                child: TimeField(
                  label: startLabel,
                  minute: window.startMinute,
                  onChanged: (minute) => onChanged(window.copyWith(startMinute: minute)),
                ),
              ),
              const SizedBox(width: SvSpacing.sm),
              Expanded(
                child: TimeField(
                  label: endLabel,
                  minute: window.endMinute,
                  onChanged: (minute) => onChanged(window.copyWith(endMinute: minute)),
                ),
              ),
            ],
          ),
          const SizedBox(height: SvSpacing.sm),
          Text(
            problem ?? _summary,
            style: theme.textTheme.bodySmall?.copyWith(
              color: problem == null
                  ? theme.colorScheme.onSurfaceVariant
                  : SvStatusColors.of(context).problem,
            ),
          ),
        ],
      ),
    );
  }

  String? get _problem {
    try {
      ScheduleValidator.validateWindow(window);
      return null;
    } on ScheduleValidationException catch (error) {
      return error.message;
    }
  }

  String get _summary {
    final length = TimeFormat.minutes(window.durationMinutes);
    return window.crossesMidnight
        ? '$length, ending the following day.'
        : '$length on each selected day.';
  }
}
