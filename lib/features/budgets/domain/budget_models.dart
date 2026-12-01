import 'package:meta/meta.dart';

/// A daily usage budget for one blocked list. Mirrors the native
/// `UsageBudget`.
///
/// iOS counts the combined time spent in everything on the list and tells
/// ScrollVow when the day's total reaches the budget; from then until the end
/// of that day the list is shielded. ScrollVow never learns how long anything
/// was used, only that the limit was reached. A budget only ever adds
/// shielding: it never lifts a shield a schedule calls for.
@immutable
class UsageBudget {
  const UsageBudget({required this.slot, required this.minutesPerDay});

  factory UsageBudget.fromJson(Map<String, Object?> json) => UsageBudget(
    slot: json['slot']! as int,
    minutesPerDay: json['minutesPerDay']! as int,
  );

  /// The blocked list. 0 is the main list.
  final int slot;
  final int minutesPerDay;

  Map<String, Object?> toJson() => {'slot': slot, 'minutesPerDay': minutesPerDay};

  @override
  bool operator ==(Object other) =>
      other is UsageBudget && other.slot == slot && other.minutesPerDay == minutesPerDay;

  @override
  int get hashCode => Object.hash(slot, minutesPerDay);

  @override
  String toString() => 'UsageBudget($slot, $minutesPerDay min)';
}
