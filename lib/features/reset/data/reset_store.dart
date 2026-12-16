import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/database/app_database.dart';
import '../domain/vow_reset.dart';

/// VowReset's storage: the user's alternatives to scrolling and the times
/// they said they did one.
///
/// Nothing here touches enforcement. It lives only in the Flutter database,
/// never in the diagnostics file and never on a shield.
class ResetStore {
  ResetStore(this.database);

  final AppDatabase database;

  /// Set once the starter alternatives have been offered, so that removing
  /// all of them does not bring them back.
  static const String seededKey = 'reset.seeded';

  /// How long recorded resets are kept.
  static const Duration keptFor = Duration(days: 90);

  /// The alternatives in the user's order. The first call puts the starter
  /// list in place.
  Future<List<ResetAlternative>> alternatives() async {
    if (await database.readConfiguration(seededKey) == null) {
      await database.transaction(() async {
        for (final (index, label) in VowReset.starterAlternatives.indexed) {
          await database
              .into(database.resetAlternatives)
              .insert(ResetAlternativesCompanion.insert(label: label, sortOrder: index));
        }
        await database.writeConfiguration(seededKey, '1');
      });
    }
    final rows =
        await (database.select(database.resetAlternatives)..orderBy([
              (table) => OrderingTerm.asc(table.sortOrder),
              (table) => OrderingTerm.asc(table.id),
            ]))
            .get();
    return [for (final row in rows) ResetAlternative(id: row.id, label: row.label)];
  }

  /// Replaces the list with [labels], in order, as a restore does. Labels
  /// the rules would not accept are skipped.
  Future<void> replaceAlternatives(List<String> labels) async {
    await database.transaction(() async {
      await database.delete(database.resetAlternatives).go();
      final kept = <String>[];
      for (final raw in labels) {
        if (kept.length >= VowReset.maxAlternatives) break;
        final label = VowReset.acceptLabel(raw, kept);
        if (label == null) continue;
        await database
            .into(database.resetAlternatives)
            .insert(ResetAlternativesCompanion.insert(label: label, sortOrder: kept.length));
        kept.add(label);
      }
      await database.writeConfiguration(seededKey, '1');
    });
  }

  /// Adds an alternative at the end. Returns false when the label is not
  /// accepted or the list is full.
  Future<bool> addAlternative(String raw) async {
    final current = await alternatives();
    if (current.length >= VowReset.maxAlternatives) return false;
    final label = VowReset.acceptLabel(raw, current.map((alternative) => alternative.label));
    if (label == null) return false;
    final last = current.isEmpty ? -1 : await _lastSortOrder();
    await database
        .into(database.resetAlternatives)
        .insert(ResetAlternativesCompanion.insert(label: label, sortOrder: last + 1));
    return true;
  }

  Future<int> _lastSortOrder() async {
    final max = database.resetAlternatives.sortOrder.max();
    final query = database.selectOnly(database.resetAlternatives)..addColumns([max]);
    return (await query.getSingle()).read(max) ?? -1;
  }

  /// Removes an alternative. What was recorded for it stays.
  Future<void> removeAlternative(int id) =>
      (database.delete(database.resetAlternatives)..where((table) => table.id.equals(id))).go();

  /// Records that the user did [label] at [at]. Returns the entry's id.
  Future<int> record(String label, {required DateTime at}) async {
    await (database.delete(
      database.resetEntries,
    )..where((table) => table.doneAt.isSmallerThanValue(at.subtract(keptFor)))).go();
    return database
        .into(database.resetEntries)
        .insert(ResetEntriesCompanion.insert(label: label, doneAt: at));
  }

  /// Takes back one recorded entry.
  Future<void> deleteEntry(int id) =>
      (database.delete(database.resetEntries)..where((table) => table.id.equals(id))).go();

  /// Entries from [since] on, newest first.
  Future<List<ResetEntry>> entriesSince(DateTime since) async {
    final rows =
        await (database.select(database.resetEntries)
              ..where((table) => table.doneAt.isBiggerOrEqualValue(since))
              ..orderBy([
                (table) => OrderingTerm.desc(table.doneAt),
                (table) => OrderingTerm.desc(table.id),
              ]))
            .get();
    return [for (final row in rows) ResetEntry(id: row.id, label: row.label, doneAt: row.doneAt)];
  }

  /// Forgets every recorded entry. The alternatives stay.
  Future<void> clearEntries() => database.delete(database.resetEntries).go();
}

final resetStoreProvider = Provider<ResetStore>((ref) => ResetStore(ref.watch(databaseProvider)));

final resetAlternativesProvider = FutureProvider.autoDispose<List<ResetAlternative>>(
  (ref) => ref.watch(resetStoreProvider).alternatives(),
);

/// The last 28 days of entries and what they add up to.
class ResetOverview {
  const ResetOverview({required this.entries, required this.summary});

  final List<ResetEntry> entries;
  final ResetSummary summary;
}

final resetOverviewProvider = FutureProvider.autoDispose<ResetOverview>((ref) async {
  final now = ref.watch(clockProvider).now();
  final since = DateTime(now.year, now.month, now.day - 90);
  final entries = await ref.watch(resetStoreProvider).entriesSince(since);
  return ResetOverview(entries: entries, summary: VowReset.summarise(entries, now));
});
