import 'dart:io';

// drift has query helpers named isNull and isNotNull; the matchers are meant here.
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:scrollvow/core/database/app_database.dart';
import 'package:scrollvow/core/database/database_opener.dart';

void main() {
  group('schema', () {
    late AppDatabase database;

    setUp(() => database = AppDatabase(NativeDatabase.memory()));
    tearDown(() => database.close());

    test('creation records the schema version it produced', () async {
      final steps = await database.select(database.schemaMigrations).get();
      expect(steps, hasLength(1));
      expect(steps.single.version, database.schemaVersion);
      expect(steps.single.note, AppDatabase.schemaSteps.last.note);
    });

    test('a version 1 database is upgraded in place', () async {
      // The two tables the upgrade touches, as version 1 created them.
      final upgraded = AppDatabase(
        NativeDatabase.memory(
          setup: (raw) {
            raw.execute(
              'CREATE TABLE focus_schedules (id TEXT NOT NULL, name TEXT NOT NULL, '
              'kind TEXT NOT NULL, is_enabled INTEGER NOT NULL, sort_order INTEGER NOT NULL, '
              'PRIMARY KEY (id))',
            );
            raw.execute(
              'CREATE TABLE schema_migrations (version INTEGER NOT NULL, '
              'applied_at INTEGER NOT NULL, note TEXT NOT NULL, PRIMARY KEY (version))',
            );
            raw.execute(
              "INSERT INTO focus_schedules VALUES ('office', 'Office hours', 'office', 1, 0)",
            );
            raw.execute('PRAGMA user_version = 1');
          },
        ),
      );
      addTearDown(upgraded.close);

      // The schedule that was there is kept and shields the main list.
      final schedule = await upgraded.select(upgraded.focusSchedules).getSingle();
      expect(schedule.id, 'office');
      expect(schedule.selectionSlot, isNull);
      // The new tables exist and every step is on record.
      expect(await upgraded.select(upgraded.selectionLists).get(), isEmpty);
      expect(await upgraded.select(upgraded.vows).get(), isEmpty);
      final steps = await upgraded.select(upgraded.schemaMigrations).get();
      expect(steps.map((step) => step.version), [2, 3, 4, 5]);
      expect(steps.map((step) => step.note), ['Blocked lists', 'Vows', 'Daily budgets', 'Resets']);
    });

    test('a version 2 database is upgraded in place', () async {
      // The table the upgrade touches, as version 2 left it.
      final upgraded = AppDatabase(
        NativeDatabase.memory(
          setup: (raw) {
            raw.execute(
              'CREATE TABLE focus_schedules (id TEXT NOT NULL, name TEXT NOT NULL, '
              'kind TEXT NOT NULL, is_enabled INTEGER NOT NULL, sort_order INTEGER NOT NULL, '
              'selection_slot INTEGER NULL, PRIMARY KEY (id))',
            );
            raw.execute(
              'CREATE TABLE schema_migrations (version INTEGER NOT NULL, '
              'applied_at INTEGER NOT NULL, note TEXT NOT NULL, PRIMARY KEY (version))',
            );
            raw.execute(
              "INSERT INTO focus_schedules VALUES ('office', 'Office hours', 'office', 1, 0, 2)",
            );
            raw.execute('PRAGMA user_version = 2');
          },
        ),
      );
      addTearDown(upgraded.close);

      // The schedule keeps its list and follows the policy's own rules.
      final schedule = await upgraded.select(upgraded.focusSchedules).getSingle();
      expect(schedule.selectionSlot, 2);
      expect(schedule.vowId, isNull);
      expect(await upgraded.select(upgraded.vows).get(), isEmpty);
      expect(await upgraded.select(upgraded.journalEntries).get(), isEmpty);
      expect(await upgraded.select(upgraded.budgets).get(), isEmpty);
      final steps = await upgraded.select(upgraded.schemaMigrations).get();
      expect(steps.map((step) => step.version), [3, 4, 5]);
      expect(steps.map((step) => step.note), ['Vows', 'Daily budgets', 'Resets']);
    });

    test('a version 4 database is upgraded in place', () async {
      final upgraded = AppDatabase(
        NativeDatabase.memory(
          setup: (raw) {
            raw.execute(
              'CREATE TABLE schema_migrations (version INTEGER NOT NULL, '
              'applied_at INTEGER NOT NULL, note TEXT NOT NULL, PRIMARY KEY (version))',
            );
            raw.execute(
              'CREATE TABLE app_configurations (key TEXT NOT NULL, value TEXT NOT NULL, PRIMARY KEY (key))',
            );
            raw.execute("INSERT INTO app_configurations VALUES ('kept', 'yes')");
            raw.execute('PRAGMA user_version = 4');
          },
        ),
      );
      addTearDown(upgraded.close);

      expect(await upgraded.readConfiguration('kept'), 'yes');
      expect(await upgraded.select(upgraded.resetAlternatives).get(), isEmpty);
      expect(await upgraded.select(upgraded.resetEntries).get(), isEmpty);
      final steps = await upgraded.select(upgraded.schemaMigrations).get();
      expect(steps.map((step) => step.version), [5]);
      expect(steps.single.note, 'Resets');
    });

    test('the migration ledger is contiguous and ends at the current version', () {
      final versions = AppDatabase.schemaSteps.map((step) => step.version).toList();
      expect(versions, List.generate(versions.length, (index) => index + 1));
      expect(versions.last, database.schemaVersion);
      // Every step after the first must know how to upgrade.
      for (final step in AppDatabase.schemaSteps.skip(1)) {
        expect(step.migrate, isNotNull, reason: 'schema step ${step.version}');
      }
    });

    test('a fresh database passes its integrity check', () async {
      expect(await database.integrityProblems(), isEmpty);
    });

    test('foreign keys are enforced', () async {
      await expectLater(
        database
            .into(database.scheduleWindows)
            .insert(
              ScheduleWindowsCompanion.insert(
                scheduleId: 'does-not-exist',
                weekdayMask: 1,
                startMinute: 0,
                endMinute: 60,
              ),
            ),
        throwsA(anything),
      );
    });

    test('deleting a schedule removes its windows', () async {
      await database
          .into(database.focusSchedules)
          .insert(
            FocusSchedulesCompanion.insert(
              id: 'office',
              name: 'Office hours',
              kind: 'office',
              isEnabled: true,
              sortOrder: 0,
            ),
          );
      await database
          .into(database.scheduleWindows)
          .insert(
            ScheduleWindowsCompanion.insert(
              scheduleId: 'office',
              weekdayMask: 31,
              startMinute: 540,
              endMinute: 1020,
            ),
          );

      await database.delete(database.focusSchedules).go();

      expect(await database.select(database.scheduleWindows).get(), isEmpty);
    });

    test('preferences default to the private, quiet options', () async {
      await database.into(database.userPreferences).insert(UserPreferencesCompanion.insert());
      final row = await database.select(database.userPreferences).getSingle();
      expect(row.aiEnabled, isFalse);
      expect(row.diagnosticsEnabled, isFalse);
      expect(row.reminderMinutes, 0);
      expect(row.themeMode, 'system');
    });

    test('configuration values can be written and overwritten', () async {
      expect(await database.readConfiguration('key'), isNull);
      await database.writeConfiguration('key', 'one');
      await database.writeConfiguration('key', 'two');
      expect(await database.readConfiguration('key'), 'two');
    });

    test('the same event is stored only once', () async {
      Future<void> insert() => database
          .into(database.protectionEvents)
          .insert(
            ProtectionEventsCompanion.insert(
              id: 'event-1',
              eventType: 'sessionStarted',
              kind: const Value('office'),
              occurredAt: DateTime(2026, 3, 2, 9),
            ),
            mode: InsertMode.insertOrIgnore,
          );
      await insert();
      await insert();
      expect(await database.select(database.protectionEvents).get(), hasLength(1));
    });
  });

  group('AppDatabaseOpener', () {
    late Directory directory;

    setUp(() => directory = Directory.systemTemp.createTempSync('scrollvow-db-test'));
    tearDown(() {
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    });

    test('opens in memory when no directory is available', () async {
      final opened = await AppDatabaseOpener.open('');
      addTearDown(opened.database.close);
      expect(opened.inMemory, isTrue);
      expect(opened.recoveredFromCorruption, isFalse);
      expect(await opened.database.integrityProblems(), isEmpty);
    });

    test('creates and reopens a file database', () async {
      final first = await AppDatabaseOpener.open(directory.path);
      await first.database.writeConfiguration('marker', 'kept');
      await first.database.close();

      final second = await AppDatabaseOpener.open(directory.path);
      addTearDown(second.database.close);
      expect(second.recoveredFromCorruption, isFalse);
      expect(await second.database.readConfiguration('marker'), 'kept');
    });

    test('a damaged file is set aside and replaced', () async {
      final file = File(p.join(directory.path, AppDatabaseOpener.fileName));
      file.writeAsBytesSync(List<int>.filled(4096, 0x5A));

      final opened = await AppDatabaseOpener.open(directory.path);
      addTearDown(opened.database.close);

      expect(opened.recoveredFromCorruption, isTrue);
      expect(await opened.database.integrityProblems(), isEmpty);
      final leftovers = directory.listSync().map((entry) => p.basename(entry.path)).toList();
      expect(leftovers.any((name) => name.contains('.corrupt-')), isTrue);
    });
  });
}
