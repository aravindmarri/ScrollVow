import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;

import 'app_database.dart';

/// How the database came to be open.
class OpenedDatabase {
  const OpenedDatabase(
    this.database, {
    this.recoveredFromCorruption = false,
    this.inMemory = false,
  });

  final AppDatabase database;

  /// The previous file failed its integrity check and was set aside.
  final bool recoveredFromCorruption;

  /// No directory was available, so nothing is persisted (tests, debug bridge).
  final bool inMemory;
}

/// Opens the app database, verifies it and recovers if it is damaged.
///
/// Recovery is safe by construction: this database is a mirror plus history.
/// When the file fails SQLite's integrity check it is renamed (not deleted, so
/// it can be inspected) and a fresh database is created. The policy mirror is
/// then rebuilt from the native engine on the next sync. The only thing lost
/// is locally recorded history, and nothing about enforcement changes.
abstract final class AppDatabaseOpener {
  static const String fileName = 'scrollvow.sqlite';

  /// [directory] is the backup-excluded folder supplied by the native side.
  /// An empty or null directory opens an in-memory database.
  static Future<OpenedDatabase> open(String? directory) async {
    if (directory == null || directory.isEmpty) {
      return OpenedDatabase(AppDatabase(NativeDatabase.memory()), inMemory: true);
    }

    final file = File(p.join(directory, fileName));
    final existed = file.existsSync();
    var database = AppDatabase(_executor(file));

    if (existed && !await _isHealthy(database)) {
      try {
        await database.close();
      } on Object {
        // The connection never opened properly; there is nothing to close.
      }
      _setAside(file);
      database = AppDatabase(_executor(file));
      // Force creation now so a second failure surfaces here, not later.
      await database.customSelect('SELECT 1').get();
      return OpenedDatabase(database, recoveredFromCorruption: true);
    }
    return OpenedDatabase(database);
  }

  static QueryExecutor _executor(File file) => NativeDatabase.createInBackground(
    file,
    setup: (rawDatabase) {
      rawDatabase.execute('PRAGMA journal_mode = WAL');
    },
  );

  static Future<bool> _isHealthy(AppDatabase database) async {
    try {
      return (await database.integrityProblems()).isEmpty;
    } on Object {
      // A file SQLite cannot even open as a database lands here.
      return false;
    }
  }

  static void _setAside(File file) {
    final stamp = DateTime.now().millisecondsSinceEpoch;
    for (final suffix in ['', '-wal', '-shm']) {
      final part = File('${file.path}$suffix');
      if (part.existsSync()) {
        part.renameSync('${file.path}.corrupt-$stamp$suffix');
      }
    }
  }
}
