import 'dart:convert';

import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/platform/protection_gateway.dart';
import '../../../core/platform/protection_models.dart';
import '../../../core/utilities/clock.dart';
import '../../../core/utilities/time_format.dart';
import '../../insights/domain/statistics.dart';
import '../../schedules/domain/schedule_models.dart';

/// Keeps the Flutter database in step with the native engine.
///
/// The direction of truth is always native -> Dart:
///
///  * The policy is read from the native engine and *mirrored* here. The
///    mirror carries the native policy version; a mirror is only ever written
///    from a readable native policy, inside one transaction.
///  * Events are pulled from the native journal, stored idempotently, and only
///    then acknowledged so the native side can drop them.
///
/// Nothing in this class can change what is blocked. Changes go through
/// [ProtectionGateway.requestPolicyChange] and come back here as a new policy
/// to mirror.
class ProtectionRepository {
  ProtectionRepository({
    required this.gateway,
    required this.database,
    required this.clock,
    required this.logger,
  });

  final ProtectionGateway gateway;
  final AppDatabase database;
  final Clock clock;
  final AppLogger logger;

  static const String _authorizationLostKey = 'authorization_lost_since';
  static const Duration _eventRetention = Duration(days: 400);
  static const List<String> _compromisingEvents = [
    'authorizationLost',
    'configurationError',
    'monitoringFailed',
  ];

  // --- Policy ---------------------------------------------------------------

  /// Reads the native policy and mirrors it.
  Future<PolicySnapshot> syncPolicy() async {
    final policy = await gateway.getPolicy();
    await mirror(policy);
    return policy;
  }

  /// Writes [policy] to the mirror atomically. An unreadable native policy is
  /// never mirrored: the existing mirror is what recovery is built from.
  Future<void> mirror(PolicySnapshot policy) async {
    if (!policy.isReadable) {
      logger.warning('sync', 'native policy unreadable; mirror left unchanged');
      return;
    }
    final now = clock.now();
    await database.transaction(() async {
      await database
          .into(database.protectionPolicies)
          .insertOnConflictUpdate(
            ProtectionPoliciesCompanion.insert(
              id: const Value(1),
              version: policy.version,
              isActivated: policy.isActivated,
              activatedAt: Value(policy.activatedAt),
              strictMode: policy.strictMode,
              cooldownMinutes: policy.cooldownMinutes,
              denyAppRemoval: policy.denyAppRemoval,
              applicationCount: policy.applicationCount,
              categoryCount: policy.categoryCount,
              webDomainCount: policy.webDomainCount,
              syncedAt: now,
            ),
          );

      await database.delete(database.selectionLists).go();
      for (final list in policy.selectionLists) {
        await database
            .into(database.selectionLists)
            .insert(
              SelectionListsCompanion.insert(
                slot: Value(list.slot),
                name: list.name,
                applicationCount: Value(list.applicationCount),
                categoryCount: Value(list.categoryCount),
                webDomainCount: Value(list.webDomainCount),
              ),
            );
      }

      await database.delete(database.scheduleWindows).go();
      await database.delete(database.focusSchedules).go();
      for (final (index, schedule) in policy.schedules.indexed) {
        await database
            .into(database.focusSchedules)
            .insert(
              FocusSchedulesCompanion.insert(
                id: schedule.id,
                name: schedule.name,
                kind: schedule.kind.name,
                isEnabled: schedule.isEnabled,
                sortOrder: index,
                selectionSlot: Value(schedule.selectionSlot),
                vowId: Value(schedule.vowId),
              ),
            );
        for (final window in schedule.windows) {
          await database
              .into(database.scheduleWindows)
              .insert(
                ScheduleWindowsCompanion.insert(
                  scheduleId: schedule.id,
                  weekdayMask: window.weekdayMask,
                  startMinute: window.startMinute,
                  endMinute: window.endMinute,
                ),
              );
        }
      }

      await database.delete(database.vows).go();
      for (final (index, vow) in policy.vows.indexed) {
        await database
            .into(database.vows)
            .insert(
              VowsCompanion.insert(
                id: vow.id,
                name: vow.name,
                motivation: vow.motivation,
                mode: vow.mode.name,
                startDay: vow.startDay,
                lastDay: Value(vow.lastDay),
                cooldownMinutes: vow.cooldownMinutes,
                committedOn: Value(vow.committedOn),
                endedEarlyOn: Value(vow.endedEarlyOn),
                archivedSchedules: Value(
                  jsonEncode([for (final schedule in vow.archivedSchedules) schedule.toJson()]),
                ),
                sortOrder: index,
              ),
            );
      }

      await database.delete(database.budgets).go();
      for (final budget in policy.budgets) {
        await database
            .into(database.budgets)
            .insert(
              BudgetsCompanion.insert(
                slot: Value(budget.slot),
                minutesPerDay: budget.minutesPerDay,
              ),
            );
      }

      // Pending changes: whatever the engine no longer lists has resolved.
      final listed = policy.pendingChanges.map((change) => change.id).toList();
      await (database.update(
        database.pendingScheduleChanges,
      )..where((row) => row.status.equals('pending') & row.id.isNotIn(listed))).write(
        PendingScheduleChangesCompanion(status: const Value('resolved'), resolvedAt: Value(now)),
      );
      for (final change in policy.pendingChanges) {
        await database
            .into(database.pendingScheduleChanges)
            .insertOnConflictUpdate(
              PendingScheduleChangesCompanion.insert(
                id: change.id,
                kind: change.kind.name,
                targetKey: change.targetKey,
                summary: change.summary,
                createdAt: change.createdAt,
                effectiveAt: change.effectiveAt,
                status: 'pending',
              ),
            );
      }
    });
  }

  /// The policy as last mirrored, or `null` when nothing was ever mirrored.
  /// Used to restore the native configuration if its files become unreadable.
  Future<ActivationRequest?> mirroredActivation() async {
    final row = await (database.select(
      database.protectionPolicies,
    )..where((table) => table.id.equals(1))).getSingleOrNull();
    if (row == null || !row.isActivated) return null;
    final schedules = await mirroredSchedules();
    if (schedules.isEmpty) return null;
    return ActivationRequest(
      schedules: schedules,
      strictMode: row.strictMode,
      cooldownMinutes: row.cooldownMinutes,
      denyAppRemoval: row.denyAppRemoval,
      // The lists go back with the schedules that point at them. Their
      // tokens never left the native store; only the names are restored.
      selectionLists: await mirroredLists(),
      // So do the vows, as they were: a restore never loosens a commitment.
      vows: await mirroredVows(),
      budgets: await mirroredBudgets(),
    );
  }

  Future<List<UsageBudget>> mirroredBudgets() async {
    final rows = await (database.select(
      database.budgets,
    )..orderBy([(table) => OrderingTerm.asc(table.slot)])).get();
    return [for (final row in rows) UsageBudget(slot: row.slot, minutesPerDay: row.minutesPerDay)];
  }

  /// The vows as last mirrored. A row this version cannot read (a mode it
  /// does not know) is left out rather than guessed at.
  Future<List<Vow>> mirroredVows() async {
    final rows = await (database.select(
      database.vows,
    )..orderBy([(table) => OrderingTerm.asc(table.sortOrder)])).get();
    final vows = <Vow>[];
    for (final row in rows) {
      final mode = VowMode.tryParse(row.mode);
      if (mode == null) {
        logger.warning('policy', 'a mirrored vow has a mode this version does not know');
        continue;
      }
      vows.add(
        Vow(
          id: row.id,
          name: row.name,
          motivation: row.motivation,
          mode: mode,
          startDay: row.startDay,
          lastDay: row.lastDay,
          cooldownMinutes: row.cooldownMinutes,
          committedOn: row.committedOn,
          endedEarlyOn: row.endedEarlyOn,
          archivedSchedules: [
            for (final schedule in jsonDecode(row.archivedSchedules) as List<Object?>)
              FocusSchedule.fromJson((schedule! as Map<Object?, Object?>).cast<String, Object?>()),
          ],
        ),
      );
    }
    return vows;
  }

  Future<List<SelectionList>> mirroredLists() async {
    final rows = await (database.select(
      database.selectionLists,
    )..orderBy([(table) => OrderingTerm.asc(table.slot)])).get();
    return [
      for (final row in rows)
        SelectionList(
          slot: row.slot,
          name: row.name,
          applicationCount: row.applicationCount,
          categoryCount: row.categoryCount,
          webDomainCount: row.webDomainCount,
        ),
    ];
  }

  Future<List<FocusSchedule>> mirroredSchedules() async {
    final scheduleRows = await (database.select(
      database.focusSchedules,
    )..orderBy([(table) => OrderingTerm.asc(table.sortOrder)])).get();
    final windowRows = await (database.select(
      database.scheduleWindows,
    )..orderBy([(table) => OrderingTerm.asc(table.id)])).get();
    return [
      for (final row in scheduleRows)
        FocusSchedule(
          id: row.id,
          name: row.name,
          kind: ScheduleKind.fromName(row.kind),
          isEnabled: row.isEnabled,
          windows: [
            for (final window in windowRows)
              if (window.scheduleId == row.id)
                ScheduleWindow(
                  weekdayMask: window.weekdayMask,
                  startMinute: window.startMinute,
                  endMinute: window.endMinute,
                ),
          ],
          selectionSlot: row.selectionSlot,
          vowId: row.vowId,
        ),
    ];
  }

  // --- Events ---------------------------------------------------------------

  /// Pulls observed events from the native journal. Returns how many were new
  /// to this call. Safe to call repeatedly and safe to interrupt at any point:
  /// events are acknowledged only after they have been stored.
  Future<int> importEvents() async {
    final events = await gateway.getProtectionEvents();
    if (events.isEmpty) return 0;

    await database.transaction(() async {
      for (final event in events) {
        await database
            .into(database.protectionEvents)
            .insert(
              ProtectionEventsCompanion.insert(
                id: event.id,
                eventType: event.type.name,
                kind: Value(event.kind?.name),
                occurredAt: event.at,
                detail: Value(event.detail),
              ),
              mode: InsertMode.insertOrIgnore,
            );
      }
      await _rebuildSessions();
      await _trackAuthorization(events);
    });

    await gateway.acknowledgeProtectionEvents([for (final event in events) event.id]);
    return events.length;
  }

  /// Sessions are derived data: rebuilt from the stored events every time.
  Future<void> _rebuildSessions() async {
    final rows =
        await (database.select(database.protectionEvents)
              ..where((table) => table.eventType.isIn(const ['sessionStarted', 'sessionEnded']))
              ..orderBy([(table) => OrderingTerm.asc(table.occurredAt)]))
            .get();

    final open = <String, EventRow>{};
    final sessions = <ProtectionSessionsCompanion>[];
    for (final row in rows) {
      final kind = row.kind;
      if (kind == null) continue;
      if (row.eventType == 'sessionStarted') {
        // A start without a matching end (the journal was truncated, say)
        // is kept open rather than guessed at.
        open.putIfAbsent(kind, () => row);
      } else {
        final start = open.remove(kind);
        if (start == null) continue;
        sessions.add(
          ProtectionSessionsCompanion.insert(
            kind: kind,
            startedAt: start.occurredAt,
            endedAt: Value(row.occurredAt),
            startEventId: start.id,
            endEventId: Value(row.id),
          ),
        );
      }
    }
    for (final start in open.values) {
      sessions.add(
        ProtectionSessionsCompanion.insert(
          kind: start.kind ?? ScheduleKind.custom.name,
          startedAt: start.occurredAt,
          startEventId: start.id,
        ),
      );
    }

    await database.delete(database.protectionSessions).go();
    await database.batch((batch) => batch.insertAll(database.protectionSessions, sessions));
  }

  Future<void> _trackAuthorization(List<ProtectionEvent> events) async {
    final ordered = [...events]..sort((a, b) => a.at.compareTo(b.at));
    for (final event in ordered) {
      if (event.type == ProtectionEventType.authorizationLost) {
        await database.writeConfiguration(_authorizationLostKey, event.at.toIso8601String());
      } else if (event.type == ProtectionEventType.authorizationRestored) {
        await database.writeConfiguration(_authorizationLostKey, '');
      }
    }
  }

  /// When Go Back was tapped on a shield from [since] on, oldest first.
  Future<List<DateTime>> shieldDismissalsSince(DateTime since) async {
    final rows =
        await (database.select(database.protectionEvents)
              ..where(
                (table) =>
                    table.eventType.equals(ProtectionEventType.shieldDismissed.name) &
                    table.occurredAt.isBiggerOrEqualValue(since),
              )
              ..orderBy([(table) => OrderingTerm.asc(table.occurredAt)]))
            .get();
    return [for (final row in rows) row.occurredAt];
  }

  Future<List<ObservedSession>> sessionsSince(DateTime since) async {
    final rows =
        await (database.select(database.protectionSessions)
              ..where((table) => table.endedAt.isNull() | table.endedAt.isBiggerOrEqualValue(since))
              ..orderBy([(table) => OrderingTerm.asc(table.startedAt)]))
            .get();
    return [
      for (final row in rows)
        ObservedSession(
          kind: ScheduleKind.fromName(row.kind),
          start: row.startedAt,
          end: row.endedAt,
        ),
    ];
  }

  // --- Daily summaries --------------------------------------------------------

  /// Recomputes the summaries for today and yesterday. Older days are left
  /// exactly as they were recorded, so the history stays true to the schedule
  /// that was in force at the time even after the schedule changes.
  Future<void> refreshRecentSummaries(
    List<FocusSchedule> schedules, {
    required bool activated,
    List<Vow> vows = const [],
  }) async {
    final now = clock.now();
    final today = Statistics.startOfDay(now);
    final yesterday = DateTime(today.year, today.month, today.day - 1);
    final sessions = await sessionsSince(yesterday);
    final lostSince = await database.readConfiguration(_authorizationLostKey);
    final authorizationLost = lostSince != null && lostSince.isNotEmpty;

    for (final day in [yesterday, today]) {
      final key = TimeFormat.dayKey(day);
      final existing = await (database.select(
        database.dailySummaries,
      )..where((table) => table.day.equals(key))).getSingleOrNull();
      // Yesterday is only filled in if it was recorded while it was "today".
      if (day == yesterday && existing == null) continue;

      final nextDay = DateTime(day.year, day.month, day.day + 1);
      final dayEvents =
          await (database.select(database.protectionEvents)..where(
                (table) =>
                    table.occurredAt.isBiggerOrEqualValue(day) &
                    table.occurredAt.isSmallerThanValue(nextDay),
              ))
              .get();
      final compromised = dayEvents.any((event) => _compromisingEvents.contains(event.eventType));
      final dismissals = dayEvents.where((event) => event.eventType == 'shieldDismissed').length;
      final scheduled = activated ? Statistics.configuredMinutesOn(day, schedules, vows: vows) : 0;

      await database
          .into(database.dailySummaries)
          .insertOnConflictUpdate(
            DailySummariesCompanion.insert(
              day: Value(key),
              // The schedule for a finished day is not rewritten.
              scheduledMinutes: day == yesterday ? existing!.scheduledMinutes : scheduled,
              protectedMinutes: Statistics.observedMinutesOnDay(day, sessions, now: now),
              sessionCount: Statistics.sessionsStartedOn(day, sessions),
              shieldDismissals: dismissals,
              intact:
                  (existing?.intact ?? true) &&
                  !compromised &&
                  !(day == today && authorizationLost),
              updatedAt: now,
            ),
          );
    }

    await (database.delete(
      database.protectionEvents,
    )..where((table) => table.occurredAt.isSmallerThanValue(now.subtract(_eventRetention)))).go();
  }

  /// Summaries for the most recent [days] days that have a record, newest
  /// first.
  Future<List<DaySummary>> recentSummaries({int days = 35}) async {
    final rows =
        await (database.select(database.dailySummaries)
              ..orderBy([(table) => OrderingTerm.desc(table.day)])
              ..limit(days))
            .get();
    return [
      for (final row in rows)
        DaySummary(
          day: TimeFormat.dayFromKey(row.day),
          scheduledMinutes: row.scheduledMinutes,
          observedMinutes: row.protectedMinutes,
          sessionCount: row.sessionCount,
          shieldDismissals: row.shieldDismissals,
          intact: row.intact,
        ),
    ];
  }
}
