import 'dart:convert';

import 'package:meta/meta.dart';

import '../../../core/platform/protection_models.dart';
import '../../schedules/domain/schedule_models.dart';

/// What a backup holds, before it is sealed natively.
///
/// Kept: schedules, strict mode and its delay, the app-removal setting, the
/// names of blocked lists, vows as they are (a restore never loosens a
/// commitment), daily limits, approved shield messages and the alternatives
/// to scrolling.
///
/// Never kept: which apps are blocked (iOS gives opaque tokens that belong to
/// this install), the partner PIN or codes, VowKeys, history and the journal.
/// A restore on a new phone therefore asks again what to block, and the
/// partner and keys are set up again in person.
@immutable
class BackupDocument {
  const BackupDocument({
    required this.createdAt,
    required this.activation,
    this.shieldMessages = const [],
    this.resetAlternatives = const [],
  });

  static const String format = 'scrollvow-backup-contents';
  static const int version = 1;

  final DateTime createdAt;
  final ActivationRequest activation;
  final List<ShieldMessage> shieldMessages;
  final List<String> resetAlternatives;

  String encode() => jsonEncode({
    'format': format,
    'version': version,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'schedules': [for (final schedule in activation.schedules) schedule.toJson()],
    'strictMode': activation.strictMode,
    'cooldownMinutes': activation.cooldownMinutes,
    'denyAppRemoval': activation.denyAppRemoval,
    'lists': [
      for (final list in activation.selectionLists ?? const <SelectionList>[])
        {'slot': list.slot, 'name': list.name},
    ],
    'vows': [for (final vow in activation.vows ?? const <Vow>[]) vow.toJson()],
    'budgets': [
      for (final budget in activation.budgets ?? const <UsageBudget>[])
        {'slot': budget.slot, 'minutesPerDay': budget.minutesPerDay},
    ],
    'shieldMessages': [
      for (final message in shieldMessages) {'text': message.text, 'vowId': ?message.vowId},
    ],
    'resetAlternatives': resetAlternatives,
  });

  /// Reads [text], or returns `null` when it is not a backup this version
  /// understands. Nothing is guessed: one unreadable part refuses the whole.
  static BackupDocument? decode(String text) {
    try {
      final json = (jsonDecode(text) as Map<Object?, Object?>).cast<String, Object?>();
      if (json['format'] != format || json['version'] != version) return null;
      List<Map<String, Object?>> maps(String key) => [
        for (final item in (json[key] as List<Object?>? ?? const []))
          (item! as Map<Object?, Object?>).cast<String, Object?>(),
      ];
      final schedules = [for (final item in maps('schedules')) FocusSchedule.fromJson(item)];
      if (schedules.isEmpty) return null;
      return BackupDocument(
        createdAt: DateTime.parse(json['createdAt']! as String).toLocal(),
        activation: ActivationRequest(
          schedules: schedules,
          strictMode: json['strictMode']! as bool,
          cooldownMinutes: json['cooldownMinutes']! as int,
          denyAppRemoval: json['denyAppRemoval']! as bool,
          selectionLists: [
            for (final item in maps('lists'))
              SelectionList(slot: item['slot']! as int, name: item['name']! as String),
          ],
          vows: [for (final item in maps('vows')) Vow.fromJson(item)],
          budgets: [
            for (final item in maps('budgets'))
              UsageBudget(slot: item['slot']! as int, minutesPerDay: item['minutesPerDay']! as int),
          ],
        ),
        shieldMessages: [
          for (final item in maps('shieldMessages'))
            ShieldMessage(item['text']! as String, vowId: item['vowId'] as String?),
        ],
        resetAlternatives: [
          for (final label in (json['resetAlternatives'] as List<Object?>? ?? const []))
            label! as String,
        ],
      );
    } on Object {
      return null;
    }
  }

  /// One line per part, for the confirmation before a restore.
  List<String> describe() {
    final vows = activation.vows ?? const <Vow>[];
    final lists = activation.selectionLists ?? const <SelectionList>[];
    final budgets = activation.budgets ?? const <UsageBudget>[];
    String count(int n, String one, String many) => '$n ${n == 1 ? one : many}';
    return [
      count(activation.schedules.length, 'schedule', 'schedules'),
      if (vows.isNotEmpty) count(vows.length, 'vow', 'vows'),
      if (lists.isNotEmpty) count(lists.length, 'named blocked list', 'named blocked lists'),
      if (budgets.isNotEmpty) count(budgets.length, 'daily limit', 'daily limits'),
      activation.strictMode ? 'Strict mode on' : 'Strict mode off',
      if (shieldMessages.isNotEmpty)
        count(shieldMessages.length, 'shield message', 'shield messages'),
      if (resetAlternatives.isNotEmpty)
        count(resetAlternatives.length, 'alternative to scrolling', 'alternatives to scrolling'),
    ];
  }
}
