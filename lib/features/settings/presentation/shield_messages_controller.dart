import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/database/app_database.dart';
import '../../../core/platform/protection_models.dart';

/// The lines shown on the blocked-app screen: some for any time, and some for
/// one vow (FutureMe), shown while that vow's schedules are shielding.
///
/// Only messages the user has approved are stored, and only stored messages
/// are sent to the native side for the shield to pick from. Opening a blocked
/// app therefore never runs a language model: the shield reads a cached line.
class ShieldMessagesController extends AsyncNotifier<List<ShieldMessage>> {
  /// Messages for any time.
  static const int maxMessages = 8;

  /// Messages for one vow.
  static const int maxPerVow = 3;
  static const int maxLength = 120;

  /// A message for any time is stored under this kind; a vow's under this
  /// kind, a colon and the vow's identifier.
  static const String _kind = 'encouragement';

  static String _kindFor(String? vowId) => vowId == null ? _kind : '$_kind:$vowId';

  @override
  Future<List<ShieldMessage>> build() async {
    final database = ref.watch(databaseProvider);
    final rows =
        await (database.select(database.aiInsights)
              ..where(
                (table) =>
                    (table.kind.equals(_kind) | table.kind.like('$_kind:%')) &
                    table.approved.equals(true),
              )
              ..orderBy([(table) => OrderingTerm.asc(table.id)]))
            .get();
    return [
      for (final row in rows)
        ShieldMessage(
          row.content,
          vowId: row.kind == _kind ? null : row.kind.substring(_kind.length + 1),
        ),
    ];
  }

  /// Approves [message], for any time or for the vow [vowId]. [fromModel]
  /// records whether it was suggested by the on-device model or written by
  /// the user.
  Future<bool> approve(String message, {required bool fromModel, String? vowId}) async {
    final text = message.trim();
    final current = await future;
    final sameScope = [
      for (final existing in current)
        if (existing.vowId == vowId) existing,
    ];
    if (text.isEmpty || text.length > maxLength) return false;
    if (sameScope.any((existing) => existing.text == text)) return false;
    if (sameScope.length >= (vowId == null ? maxMessages : maxPerVow)) return false;

    final database = ref.read(databaseProvider);
    final clock = ref.read(clockProvider);
    await database
        .into(database.aiInsights)
        .insert(
          AiInsightsCompanion.insert(
            kind: _kindFor(vowId),
            content: text,
            approved: const Value(true),
            source: fromModel ? 'model' : 'user',
            createdAt: clock.now(),
          ),
        );
    await _publish([...current, ShieldMessage(text, vowId: vowId)]);
    return true;
  }

  Future<void> remove(ShieldMessage message) async {
    final current = await future;
    final database = ref.read(databaseProvider);
    await (database.delete(database.aiInsights)..where(
          (table) =>
              table.kind.equals(_kindFor(message.vowId)) & table.content.equals(message.text),
        ))
        .go();
    await _publish([
      for (final existing in current)
        if (existing != message) existing,
    ]);
  }

  /// Removes every message for the vow [vowId], once the vow is gone.
  Future<void> removeForVow(String vowId) async {
    final current = await future;
    if (!current.any((message) => message.vowId == vowId)) return;
    final database = ref.read(databaseProvider);
    await (database.delete(
      database.aiInsights,
    )..where((table) => table.kind.equals(_kindFor(vowId)))).go();
    await _publish([
      for (final existing in current)
        if (existing.vowId != vowId) existing,
    ]);
  }

  Future<void> _publish(List<ShieldMessage> next) async {
    await ref.read(gatewayProvider).setApprovedShieldMessages(next);
    if (ref.mounted) state = AsyncData(next);
  }
}

final shieldMessagesProvider = AsyncNotifierProvider<ShieldMessagesController, List<ShieldMessage>>(
  ShieldMessagesController.new,
);
