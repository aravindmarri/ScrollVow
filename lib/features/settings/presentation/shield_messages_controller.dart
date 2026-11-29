import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/database/app_database.dart';

/// The encouraging lines shown on the blocked-app screen.
///
/// Only messages the user has approved are stored, and only stored messages
/// are sent to the native side for the shield to pick from. Opening a blocked
/// app therefore never runs a language model: the shield reads a cached line.
class ShieldMessagesController extends AsyncNotifier<List<String>> {
  static const int maxMessages = 8;
  static const int maxLength = 120;
  static const String _kind = 'encouragement';

  @override
  Future<List<String>> build() async {
    final database = ref.watch(databaseProvider);
    final rows =
        await (database.select(database.aiInsights)
              ..where((table) => table.kind.equals(_kind) & table.approved.equals(true))
              ..orderBy([(table) => OrderingTerm.asc(table.id)]))
            .get();
    return [for (final row in rows) row.content];
  }

  /// Approves [message]. [fromModel] records whether it was suggested by the
  /// on-device model or typed by the user.
  Future<bool> approve(String message, {required bool fromModel}) async {
    final text = message.trim();
    final current = await future;
    if (text.isEmpty || text.length > maxLength) return false;
    if (current.contains(text) || current.length >= maxMessages) return false;

    final database = ref.read(databaseProvider);
    final gateway = ref.read(gatewayProvider);
    final clock = ref.read(clockProvider);
    await database
        .into(database.aiInsights)
        .insert(
          AiInsightsCompanion.insert(
            kind: _kind,
            content: text,
            approved: const Value(true),
            source: fromModel ? 'model' : 'user',
            createdAt: clock.now(),
          ),
        );
    final next = [...current, text];
    await gateway.setApprovedShieldMessages(next);
    if (ref.mounted) state = AsyncData(next);
    return true;
  }

  Future<void> remove(String message) async {
    final current = await future;
    final database = ref.read(databaseProvider);
    final gateway = ref.read(gatewayProvider);
    await (database.delete(
      database.aiInsights,
    )..where((table) => table.kind.equals(_kind) & table.content.equals(message))).go();
    final next = [
      for (final existing in current)
        if (existing != message) existing,
    ];
    await gateway.setApprovedShieldMessages(next);
    if (ref.mounted) state = AsyncData(next);
  }
}

final shieldMessagesProvider = AsyncNotifierProvider<ShieldMessagesController, List<String>>(
  ShieldMessagesController.new,
);
