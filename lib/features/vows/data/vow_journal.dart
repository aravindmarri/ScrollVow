import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart';

import '../../../app/providers.dart';
import '../../../core/database/app_database.dart';

/// A private note about a vow.
@immutable
class JournalEntry {
  const JournalEntry({
    required this.id,
    required this.vowId,
    required this.writtenAt,
    required this.body,
  });

  final int id;
  final String vowId;
  final DateTime writtenAt;

  /// The user's own words. Never logged, never in diagnostics, never sent
  /// anywhere: the journal exists only in the local database.
  final String body;
}

/// The reflection journal: notes kept on this iPhone, one list per vow.
///
/// It has nothing to do with enforcement. It lives in the Flutter database,
/// not with the native engine, and nothing in it is ever shown on a shield.
class VowJournal {
  VowJournal(this.database);

  final AppDatabase database;

  /// The longest a single note can be.
  static const int maxLength = 2000;

  /// Newest first.
  Future<List<JournalEntry>> entries(String vowId) async {
    final rows =
        await (database.select(database.journalEntries)
              ..where((table) => table.vowId.equals(vowId))
              ..orderBy([
                (table) => OrderingTerm.desc(table.writtenAt),
                (table) => OrderingTerm.desc(table.id),
              ]))
            .get();
    return [
      for (final row in rows)
        JournalEntry(id: row.id, vowId: row.vowId, writtenAt: row.writtenAt, body: row.body),
    ];
  }

  /// Adds a note. Returns false when there is nothing to keep or it is too
  /// long.
  Future<bool> add(String vowId, String body, {required DateTime at}) async {
    final text = body.trim();
    if (text.isEmpty || text.length > maxLength) return false;
    await database
        .into(database.journalEntries)
        .insert(JournalEntriesCompanion.insert(vowId: vowId, writtenAt: at, body: text));
    return true;
  }

  Future<void> delete(int id) =>
      (database.delete(database.journalEntries)..where((table) => table.id.equals(id))).go();

  /// Removes every note about a vow, when the vow itself is deleted.
  Future<void> deleteFor(String vowId) =>
      (database.delete(database.journalEntries)..where((table) => table.vowId.equals(vowId))).go();
}

final vowJournalProvider = Provider<VowJournal>((ref) => VowJournal(ref.watch(databaseProvider)));

/// A vow's notes, newest first.
final journalEntriesProvider = FutureProvider.autoDispose.family<List<JournalEntry>, String>(
  (ref, vowId) => ref.watch(vowJournalProvider).entries(vowId),
);
