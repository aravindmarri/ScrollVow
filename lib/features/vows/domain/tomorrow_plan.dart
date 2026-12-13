import 'package:meta/meta.dart';

import '../../../core/utilities/time_format.dart';
import '../../schedules/domain/schedule_models.dart';
import 'vow_models.dart';

/// One focus block planned for tomorrow, within the day.
@immutable
class PlannedBlock {
  const PlannedBlock(this.startMinute, this.endMinute);

  final int startMinute;
  final int endMinute;

  int get minutes => endMinute - startMinute;

  @override
  bool operator ==(Object other) =>
      other is PlannedBlock && other.startMinute == startMinute && other.endMinute == endMinute;

  @override
  int get hashCode => Object.hash(startMinute, endMinute);
}

/// Planning tomorrow the evening before: a few focus blocks and a line about
/// what they are for.
///
/// Deciding in advance, when and where, is one of the best-supported ways of
/// doing what one meant to do. The plan becomes a one-day Focus vow for
/// tomorrow: made tonight, so it is already a commitment when the morning
/// comes, and its intention is shown on the shield during the blocks.
abstract final class TomorrowPlanner {
  static const String prefix = 'plan-';
  static const int maxBlocks = 4;
  static const int minBlockMinutes = 15;
  static const int maxIntentionLength = 120;

  /// A locked plan makes taking time away wait an hour, like a locked
  /// focus session.
  static const int lockMinutes = 60;

  static const List<PlannedBlock> suggested = [PlannedBlock(9 * 60, 12 * 60)];

  static String vowId(int day) => '$prefix$day';
  static String scheduleId(int day) => '${vowId(day)}-time';
  static bool isPlan(Vow vow) => vow.id.startsWith(prefix);

  /// Why [blocks] cannot be planned, or `null` when they can.
  static String? problem(List<PlannedBlock> blocks) {
    if (blocks.isEmpty) return 'Add at least one block.';
    if (blocks.length > maxBlocks) return 'Plan at most $maxBlocks blocks.';
    final sorted = [...blocks]..sort((a, b) => a.startMinute.compareTo(b.startMinute));
    for (final (index, block) in sorted.indexed) {
      if (block.startMinute < 0 || block.endMinute > ScheduleWindow.minutesPerDay) {
        return 'Keep each block within the day.';
      }
      if (block.minutes < minBlockMinutes) {
        return 'Make each block at least $minBlockMinutes minutes.';
      }
      if (index > 0 && sorted[index - 1].endMinute > block.startMinute) {
        return 'Two blocks overlap.';
      }
    }
    return null;
  }

  static Vow vowFor(int day, {required String intention, required bool locked}) {
    final date = LocalDay.start(day);
    return Vow(
      id: vowId(day),
      name: 'Plan for ${Weekdays.shortNames[date.weekday - 1]} ${TimeFormat.dayAndMonth(date)}',
      motivation: intention.trim(),
      mode: VowMode.focus,
      startDay: day,
      lastDay: day,
      cooldownMinutes: locked ? lockMinutes : 0,
    );
  }

  /// One schedule with a window per block, on [day]'s weekday only. The vow
  /// keeps it to that one date.
  static FocusSchedule scheduleFor(int day, List<PlannedBlock> blocks, {int slot = 0}) {
    final sorted = [...blocks]..sort((a, b) => a.startMinute.compareTo(b.startMinute));
    final mask = 1 << LocalDay.weekday(day);
    return FocusSchedule(
      id: scheduleId(day),
      name: 'Planned focus',
      kind: ScheduleKind.custom,
      isEnabled: true,
      windows: [
        for (final block in sorted)
          ScheduleWindow(
            weekdayMask: mask,
            startMinute: block.startMinute,
            // A block that ends at midnight is written as 0, the way windows
            // that reach the end of the day are.
            endMinute: block.endMinute % ScheduleWindow.minutesPerDay,
          ),
      ],
      vowId: vowId(day),
    ).onList(slot);
  }

  /// The blocks an existing plan's schedule holds.
  static List<PlannedBlock> blocksOf(FocusSchedule schedule) => [
    for (final window in schedule.windows)
      PlannedBlock(window.startMinute, window.startMinute + window.durationMinutes),
  ];

  static int totalMinutes(List<PlannedBlock> blocks) =>
      blocks.fold(0, (sum, block) => sum + block.minutes);
}
