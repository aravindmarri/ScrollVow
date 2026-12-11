import 'package:drift/drift.dart';

part 'app_database.g.dart';

// The Flutter-side database (Drift + SQLite).
//
// What lives here: preferences, a *mirror* of the native policy for display,
// the history of observed protection events, and derived statistics.
//
// What does not live here: anything enforcement depends on. The native policy
// file in the App Group container is the source of truth for what is blocked
// and when. If this database were deleted, protection would carry on
// unchanged and the mirror would be rebuilt from the native engine.
//
// Generated code: `dart run build_runner build` (see tool/bootstrap).

/// Single-row table (id = 1) of user preferences.
@DataClassName('UserPreferencesRow')
class UserPreferences extends Table {
  IntColumn get id => integer()();
  TextColumn get themeMode => text().withDefault(const Constant('system'))();
  BoolColumn get aiEnabled => boolean().withDefault(const Constant(false))();
  BoolColumn get diagnosticsEnabled => boolean().withDefault(const Constant(false))();
  IntColumn get reminderMinutes => integer().withDefault(const Constant(0))();
  TextColumn get goalText => text().nullable()();
  DateTimeColumn get onboardingCompletedAt => dateTime().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Mirror of the schedules in the native policy.
@DataClassName('ScheduleRow')
class FocusSchedules extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get kind => text()();
  BoolColumn get isEnabled => boolean()();
  IntColumn get sortOrder => integer()();

  /// The blocked list the schedule shields. Null is the main list.
  IntColumn get selectionSlot => integer().nullable()();

  /// The vow the schedule belongs to. Null follows the policy's own rules.
  TextColumn get vowId => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Mirror of the named blocked lists in the native policy. Names and counts
/// only: the tokens never leave native code.
@DataClassName('SelectionListRow')
class SelectionLists extends Table {
  IntColumn get slot => integer()();
  TextColumn get name => text()();
  IntColumn get applicationCount => integer().withDefault(const Constant(0))();
  IntColumn get categoryCount => integer().withDefault(const Constant(0))();
  IntColumn get webDomainCount => integer().withDefault(const Constant(0))();

  @override
  Set<Column<Object>> get primaryKey => {slot};
}

@DataClassName('ScheduleWindowRow')
class ScheduleWindows extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get scheduleId =>
      text().references(FocusSchedules, #id, onDelete: KeyAction.cascade)();
  IntColumn get weekdayMask => integer()();
  IntColumn get startMinute => integer()();
  IntColumn get endMinute => integer()();
}

/// Single-row table (id = 1): mirror of the policy-level settings.
@DataClassName('PolicyRow')
class ProtectionPolicies extends Table {
  IntColumn get id => integer()();
  IntColumn get version => integer()();
  BoolColumn get isActivated => boolean()();
  DateTimeColumn get activatedAt => dateTime().nullable()();
  BoolColumn get strictMode => boolean()();
  IntColumn get cooldownMinutes => integer()();
  BoolColumn get denyAppRemoval => boolean()();
  IntColumn get applicationCount => integer()();
  IntColumn get categoryCount => integer()();
  IntColumn get webDomainCount => integer()();
  DateTimeColumn get syncedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Observed protection sessions, derived from the events below.
@DataClassName('SessionRow')
class ProtectionSessions extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get kind => text()();
  DateTimeColumn get startedAt => dateTime()();
  DateTimeColumn get endedAt => dateTime().nullable()();
  TextColumn get startEventId => text().unique()();
  TextColumn get endEventId => text().nullable()();
}

/// Mirror of pending (delayed) changes, kept after they resolve as history.
@DataClassName('PendingChangeRow')
class PendingScheduleChanges extends Table {
  TextColumn get id => text()();
  TextColumn get kind => text()();
  TextColumn get targetKey => text()();
  TextColumn get summary => text()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get effectiveAt => dateTime()();

  /// `pending` while the native engine still lists it, `resolved` afterwards.
  TextColumn get status => text()();
  DateTimeColumn get resolvedAt => dateTime().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Single-row table (id = 1). Holds no secret: the PIN verifier lives in the
/// iOS Keychain and never reaches Dart.
@DataClassName('AccountabilityRow')
class AccountabilitySettings extends Table {
  IntColumn get id => integer()();
  BoolColumn get pinEnabled => boolean().withDefault(const Constant(false))();
  TextColumn get partnerLabel => text().nullable()();
  DateTimeColumn get configuredAt => dateTime().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Text produced for the user: summaries, suggestions and encouragements.
@DataClassName('AiInsightRow')
class AiInsights extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// `weekly`, `encouragement` or `suggestion`.
  TextColumn get kind => text()();
  TextColumn get content => text()();

  /// Encouragements are only shown on the shield once approved.
  BoolColumn get approved => boolean().withDefault(const Constant(false))();

  /// `model` (on-device language model) or `deterministic` (plain code).
  TextColumn get source => text()();
  TextColumn get periodKey => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
}

/// One row per calendar day, derived from schedules and observed events.
@DataClassName('DailySummaryRow')
class DailySummaries extends Table {
  /// yyyymmdd, e.g. 20260302.
  IntColumn get day => integer()();

  /// Minutes the schedule called for on that day.
  IntColumn get scheduledMinutes => integer()();

  /// Minutes a shield was observed to be applied.
  IntColumn get protectedMinutes => integer()();
  IntColumn get sessionCount => integer()();
  IntColumn get shieldDismissals => integer()();

  /// False when protection was known to be compromised that day.
  BoolColumn get intact => boolean()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {day};
}

/// Small key/value store for app-level bookkeeping.
@DataClassName('AppConfigurationRow')
class AppConfigurations extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column<Object>> get primaryKey => {key};
}

/// A record of every schema version this database has been through.
@DataClassName('SchemaMigrationRow')
class SchemaMigrations extends Table {
  IntColumn get version => integer()();
  DateTimeColumn get appliedAt => dateTime()();
  TextColumn get note => text()();

  @override
  Set<Column<Object>> get primaryKey => {version};
}

/// Commitments, mirrored from the native policy so that a configuration can
/// be restored with them. The motivation is the user's own words and never
/// leaves the device.
@DataClassName('VowRow')
class Vows extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get motivation => text()();
  TextColumn get mode => text()();
  IntColumn get startDay => integer()();
  IntColumn get lastDay => integer().nullable()();
  IntColumn get cooldownMinutes => integer()();
  IntColumn get committedOn => integer().nullable()();
  IntColumn get endedEarlyOn => integer().nullable()();

  /// Schedules filed away after the vow finished, as JSON. Kept for the
  /// vow's history; nothing queries them.
  TextColumn get archivedSchedules => text().withDefault(const Constant('[]'))();
  IntColumn get sortOrder => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Daily usage budgets, mirrored so that a configuration can be restored
/// with them.
@DataClassName('BudgetRow')
class Budgets extends Table {
  IntColumn get slot => integer()();
  IntColumn get minutesPerDay => integer()();

  @override
  Set<Column<Object>> get primaryKey => {slot};
}

/// Private notes written about a vow. They never leave the device and never
/// go into the diagnostics file.
@DataClassName('JournalEntryRow')
class JournalEntries extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// The vow the note is about.
  TextColumn get vowId => text()();
  DateTimeColumn get writtenAt => dateTime()();
  TextColumn get body => text()();
}

/// Things to do instead of scrolling (VowReset), in the user's own words.
@DataClassName('ResetAlternativeRow')
class ResetAlternatives extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get label => text()();
  IntColumn get sortOrder => integer()();
}

/// Times the user said they did an alternative. Recorded only when the user
/// says so; never inferred, never in the diagnostics file.
@DataClassName('ResetEntryRow')
class ResetEntries extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// The alternative's label when it was recorded.
  TextColumn get label => text()();
  DateTimeColumn get doneAt => dateTime()();
}

/// Events observed by the native engine and its extensions, imported once.
/// The primary key makes the import idempotent.
@DataClassName('EventRow')
class ProtectionEvents extends Table {
  TextColumn get id => text()();
  TextColumn get eventType => text()();
  TextColumn get kind => text().nullable()();
  DateTimeColumn get occurredAt => dateTime()();
  TextColumn get detail => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// One step in the schema's history.
class SchemaStep {
  const SchemaStep(this.version, this.note, this.migrate);

  final int version;
  final String note;

  /// Upgrades a database from `version - 1`. `null` for the initial schema.
  final Future<void> Function(Migrator migrator, AppDatabase database)? migrate;
}

@DriftDatabase(
  tables: [
    UserPreferences,
    FocusSchedules,
    ScheduleWindows,
    ProtectionPolicies,
    ProtectionSessions,
    PendingScheduleChanges,
    AccountabilitySettings,
    AiInsights,
    DailySummaries,
    AppConfigurations,
    SchemaMigrations,
    ProtectionEvents,
    SelectionLists,
    Vows,
    JournalEntries,
    Budgets,
    ResetAlternatives,
    ResetEntries,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  /// Every schema version, oldest first. To change the schema: add a step
  /// here, bump nothing else, and add a test in
  /// test/core/database/app_database_test.dart.
  static const List<SchemaStep> schemaSteps = [
    SchemaStep(1, 'Initial schema', null),
    SchemaStep(2, 'Blocked lists', _addBlockedLists),
    SchemaStep(3, 'Vows', _addVows),
    SchemaStep(4, 'Daily budgets', _addBudgets),
    SchemaStep(5, 'Resets', _addResets),
  ];

  /// Version 2: a schedule can shield a named list of its own.
  static Future<void> _addBlockedLists(Migrator migrator, AppDatabase database) async {
    await migrator.addColumn(database.focusSchedules, database.focusSchedules.selectionSlot);
    await migrator.createTable(database.selectionLists);
  }

  /// Version 3: commitments, schedules that belong to one, and a private
  /// journal for each.
  static Future<void> _addVows(Migrator migrator, AppDatabase database) async {
    await migrator.addColumn(database.focusSchedules, database.focusSchedules.vowId);
    await migrator.createTable(database.vows);
    await migrator.createTable(database.journalEntries);
  }

  /// Version 4: daily usage budgets.
  static Future<void> _addBudgets(Migrator migrator, AppDatabase database) async {
    await migrator.createTable(database.budgets);
  }

  /// Version 5: alternatives to scrolling and the times they were done.
  static Future<void> _addResets(Migrator migrator, AppDatabase database) async {
    await migrator.createTable(database.resetAlternatives);
    await migrator.createTable(database.resetEntries);
  }

  @override
  int get schemaVersion => schemaSteps.last.version;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (migrator) async {
      await migrator.createAll();
      await _recordStep(schemaSteps.last);
    },
    onUpgrade: (migrator, from, to) async {
      for (final step in schemaSteps) {
        if (step.version <= from || step.version > to) continue;
        await step.migrate?.call(migrator, this);
        await _recordStep(step);
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );

  Future<void> _recordStep(SchemaStep step) => into(schemaMigrations).insertOnConflictUpdate(
    SchemaMigrationsCompanion.insert(
      version: Value(step.version),
      appliedAt: DateTime.now(),
      note: step.note,
    ),
  );

  /// Problems SQLite reports with the file. Empty means healthy.
  Future<List<String>> integrityProblems() async {
    final problems = <String>[];
    final integrity = await customSelect('PRAGMA integrity_check').get();
    for (final row in integrity) {
      final message = row.data.values.first?.toString() ?? '';
      if (message != 'ok') problems.add(message);
    }
    final foreignKeys = await customSelect('PRAGMA foreign_key_check').get();
    if (foreignKeys.isNotEmpty) {
      problems.add('${foreignKeys.length} foreign key violations');
    }
    return problems;
  }

  // --- Key/value helpers -----------------------------------------------------
  Future<String?> readConfiguration(String key) async {
    final row = await (select(
      appConfigurations,
    )..where((table) => table.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> writeConfiguration(String key, String value) =>
      into(appConfigurations)
          .insertOnConflictUpdate(AppConfigurationsCompanion.insert(key: key, value: value));
}
