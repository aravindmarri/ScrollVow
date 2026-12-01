import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scrollvow/core/database/app_database.dart';
import 'package:scrollvow/core/logging/app_logger.dart';
import 'package:scrollvow/core/platform/fake_protection_gateway.dart';
import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/core/utilities/clock.dart';
import 'package:scrollvow/features/protection/data/protection_repository.dart';
import 'package:scrollvow/features/schedules/domain/schedule_models.dart';

import '../../support/fixtures.dart';

void main() {
  late ManualClock clock;
  late FakeProtectionGateway gateway;
  late AppDatabase database;
  late ProtectionRepository repository;

  setUp(() {
    clock = ManualClock(Fixtures.mondayMorning);
    gateway = FakeProtectionGateway(now: clock.now)
      ..seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
    database = AppDatabase(NativeDatabase.memory());
    repository = ProtectionRepository(
      gateway: gateway,
      database: database,
      clock: clock,
      logger: AppLogger(gateway),
    );
  });

  tearDown(() => database.close());

  ProtectionEvent event(String id, ProtectionEventType type, DateTime at, {ScheduleKind? kind}) =>
      ProtectionEvent(id: id, at: at, type: type, kind: kind);

  group('policy mirror', () {
    test('mirrors schedules, settings and the native version', () async {
      final policy = await repository.syncPolicy();

      final row = await database.select(database.protectionPolicies).getSingle();
      expect(row.version, policy.version);
      expect(row.isActivated, isTrue);
      expect(row.strictMode, isTrue);
      expect(row.cooldownMinutes, 1440);
      expect(row.applicationCount, 3);
      expect(await repository.mirroredSchedules(), [Fixtures.office, Fixtures.sleep]);
    });

    test('a later sync replaces the mirror rather than adding to it', () async {
      await repository.syncPolicy();
      await gateway.requestPolicyChange(
        const PolicyChangeRequest.upsertSchedule(Fixtures.longerOffice),
      );
      await repository.syncPolicy();

      expect(await repository.mirroredSchedules(), [Fixtures.longerOffice, Fixtures.sleep]);
      expect(await database.select(database.protectionPolicies).get(), hasLength(1));
      expect(await database.select(database.scheduleWindows).get(), hasLength(2));
    });

    test('pending changes are mirrored and marked resolved when they disappear', () async {
      await gateway.requestPolicyChange(const PolicyChangeRequest.setStrictMode(enabled: false));
      await repository.syncPolicy();
      var rows = await database.select(database.pendingScheduleChanges).get();
      expect(rows.single.status, 'pending');

      await gateway.cancelPendingChange(rows.single.id);
      await repository.syncPolicy();
      rows = await database.select(database.pendingScheduleChanges).get();
      expect(rows.single.status, 'resolved');
      expect(rows.single.resolvedAt, isNotNull);
    });

    test('an unreadable native policy never overwrites the mirror', () async {
      await repository.syncPolicy();
      gateway.policyReadable = false;

      final policy = await repository.syncPolicy();

      expect(policy.isReadable, isFalse);
      expect(await repository.mirroredSchedules(), [Fixtures.office, Fixtures.sleep]);
    });

    test('the mirror can be turned back into an activation request', () async {
      expect(await repository.mirroredActivation(), isNull);
      await repository.syncPolicy();

      final request = await repository.mirroredActivation();

      expect(request, isNotNull);
      expect(request!.schedules, [Fixtures.office, Fixtures.sleep]);
      expect(request.strictMode, isTrue);
      expect(request.cooldownMinutes, 1440);
      expect(request.selectionLists, isEmpty);
    });

    test('blocked lists are mirrored with the schedules that use them', () async {
      gateway.seedActivePolicy(
        schedules: const [Fixtures.office, Fixtures.evening],
        lists: const [Fixtures.social],
      );

      await repository.syncPolicy();

      expect(await repository.mirroredLists(), const [Fixtures.social]);
      expect(await repository.mirroredSchedules(), [Fixtures.office, Fixtures.evening]);
      // Recovery puts the lists back with the schedules that point at them.
      final request = await repository.mirroredActivation();
      expect(request!.selectionLists, const [Fixtures.social]);
      expect(request.schedules.last.selectionSlot, 1);
    });

    test('vows are mirrored and go back with a restored configuration as they were', () async {
      gateway.seedActivePolicy(
        schedules: const [Fixtures.office, Fixtures.vowEvening],
        vows: const [Fixtures.evenings],
      );

      await repository.syncPolicy();

      expect(await repository.mirroredVows(), const [Fixtures.evenings]);
      expect(await repository.mirroredSchedules(), [Fixtures.office, Fixtures.vowEvening]);
      final request = await repository.mirroredActivation();
      expect(request!.vows, const [Fixtures.evenings]);
      expect(request.schedules.last.vowId, 'evenings');

      // The restore itself: a fresh engine takes the vow back, still made.
      final fresh = FakeProtectionGateway(now: clock.now);
      await fresh.requestAuthorization();
      await fresh.presentActivityPicker();
      final restored = await fresh.activateProtection(request);
      expect(restored.outcome, PolicyChangeOutcome.applied);
      expect(restored.policy.vows, const [Fixtures.evenings]);
      expect(restored.policy.stateOf(Fixtures.evenings), VowState.active);
    });

    test('a list that was renamed or deleted is not kept in the mirror', () async {
      await gateway.requestPolicyChange(const PolicyChangeRequest.createSelectionList('Social'));
      await gateway.requestPolicyChange(const PolicyChangeRequest.createSelectionList('Games'));
      await repository.syncPolicy();
      expect((await repository.mirroredLists()).map((list) => list.name), ['Social', 'Games']);

      await gateway.requestPolicyChange(
        const PolicyChangeRequest.renameSelectionList(1, 'Evenings'),
      );
      await gateway.requestPolicyChange(const PolicyChangeRequest.deleteSelectionList(2));
      await repository.syncPolicy();

      expect(await repository.mirroredLists(), const [SelectionList(slot: 1, name: 'Evenings')]);
    });
  });

  group('event import', () {
    test('events are stored, turned into sessions and acknowledged', () async {
      gateway
        ..addEvent(
          event(
            '1',
            ProtectionEventType.sessionStarted,
            DateTime(2026, 3, 2, 9),
            kind: ScheduleKind.office,
          ),
        )
        ..addEvent(event('2', ProtectionEventType.shieldDismissed, DateTime(2026, 3, 2, 9, 30)))
        ..addEvent(
          event(
            '3',
            ProtectionEventType.sessionEnded,
            DateTime(2026, 3, 2, 17),
            kind: ScheduleKind.office,
          ),
        );

      expect(await repository.importEvents(), 3);

      expect(await database.select(database.protectionEvents).get(), hasLength(3));
      final sessions = await repository.sessionsSince(DateTime(2026, 3, 1));
      expect(sessions, hasLength(1));
      expect(sessions.single.kind, ScheduleKind.office);
      expect(sessions.single.start, DateTime(2026, 3, 2, 9));
      expect(sessions.single.end, DateTime(2026, 3, 2, 17));
      expect(
        await gateway.getProtectionEvents(),
        isEmpty,
        reason: 'acknowledged events are dropped',
      );
    });

    test('importing twice does not duplicate anything', () async {
      final started = event(
        '1',
        ProtectionEventType.sessionStarted,
        DateTime(2026, 3, 2, 9),
        kind: ScheduleKind.office,
      );
      gateway.addEvent(started);
      await repository.importEvents();
      // The same event is delivered again, as it would be after an
      // interrupted acknowledgement.
      gateway.addEvent(started);
      await repository.importEvents();

      expect(await database.select(database.protectionEvents).get(), hasLength(1));
      expect(await repository.sessionsSince(DateTime(2026, 3, 1)), hasLength(1));
    });

    test('a session without an end stays open', () async {
      gateway.addEvent(
        event(
          '1',
          ProtectionEventType.sessionStarted,
          DateTime(2026, 3, 2, 9),
          kind: ScheduleKind.office,
        ),
      );
      await repository.importEvents();
      final sessions = await repository.sessionsSince(DateTime(2026, 3, 1));
      expect(sessions.single.end, isNull);
    });

    test('overlapping sessions of different kinds are kept apart', () async {
      gateway
        ..addEvent(
          event(
            '1',
            ProtectionEventType.sessionStarted,
            DateTime(2026, 3, 2, 22),
            kind: ScheduleKind.office,
          ),
        )
        ..addEvent(
          event(
            '2',
            ProtectionEventType.sessionStarted,
            DateTime(2026, 3, 2, 23),
            kind: ScheduleKind.sleep,
          ),
        )
        ..addEvent(
          event(
            '3',
            ProtectionEventType.sessionEnded,
            DateTime(2026, 3, 3, 6),
            kind: ScheduleKind.office,
          ),
        )
        ..addEvent(
          event(
            '4',
            ProtectionEventType.sessionEnded,
            DateTime(2026, 3, 3, 7),
            kind: ScheduleKind.sleep,
          ),
        );
      await repository.importEvents();

      final sessions = await repository.sessionsSince(DateTime(2026, 3, 1));
      expect(sessions.map((session) => session.kind), [ScheduleKind.office, ScheduleKind.sleep]);
    });

    test('nothing to import is not an error', () async {
      expect(await repository.importEvents(), 0);
    });
  });

  group('daily summaries', () {
    test('today is summarised from the schedule and observed events', () async {
      clock.set(DateTime(2026, 3, 2, 18));
      gateway
        ..addEvent(
          event(
            '1',
            ProtectionEventType.sessionStarted,
            DateTime(2026, 3, 2, 9),
            kind: ScheduleKind.office,
          ),
        )
        ..addEvent(event('2', ProtectionEventType.shieldDismissed, DateTime(2026, 3, 2, 10)))
        ..addEvent(event('3', ProtectionEventType.shieldDismissed, DateTime(2026, 3, 2, 11)))
        ..addEvent(
          event(
            '4',
            ProtectionEventType.sessionEnded,
            DateTime(2026, 3, 2, 17),
            kind: ScheduleKind.office,
          ),
        );
      await repository.importEvents();
      await repository.refreshRecentSummaries(const [
        Fixtures.office,
        Fixtures.sleep,
      ], activated: true);

      final today = (await repository.recentSummaries()).single;
      expect(today.day, DateTime(2026, 3, 2));
      expect(today.scheduledMinutes, 960);
      expect(today.observedMinutes, 480);
      expect(today.sessionCount, 1);
      expect(today.shieldDismissals, 2);
      expect(today.intact, isTrue);
    });

    test('losing authorization marks the day as not intact', () async {
      gateway.addEvent(
        event('1', ProtectionEventType.authorizationLost, DateTime(2026, 3, 2, 9, 30)),
      );
      await repository.importEvents();
      await repository.refreshRecentSummaries(const [Fixtures.office], activated: true);

      expect((await repository.recentSummaries()).single.intact, isFalse);
    });

    test('a day stays not intact while authorization remains lost', () async {
      gateway.addEvent(
        event('1', ProtectionEventType.authorizationLost, DateTime(2026, 3, 2, 9, 30)),
      );
      await repository.importEvents();
      await repository.refreshRecentSummaries(const [Fixtures.office], activated: true);

      clock.set(DateTime(2026, 3, 3, 12));
      await repository.refreshRecentSummaries(const [Fixtures.office], activated: true);
      var days = await repository.recentSummaries();
      expect(days.first.day, DateTime(2026, 3, 3));
      expect(days.first.intact, isFalse);

      gateway.addEvent(
        event('2', ProtectionEventType.authorizationRestored, DateTime(2026, 3, 4, 8)),
      );
      await repository.importEvents();
      clock.set(DateTime(2026, 3, 5, 12));
      await repository.refreshRecentSummaries(const [Fixtures.office], activated: true);
      days = await repository.recentSummaries();
      expect(days.first.day, DateTime(2026, 3, 5));
      expect(days.first.intact, isTrue);
    });

    test('a finished day keeps the schedule that was in force', () async {
      await repository.refreshRecentSummaries(const [Fixtures.office], activated: true);

      clock.set(DateTime(2026, 3, 3, 10));
      await repository.refreshRecentSummaries(const [Fixtures.longerOffice], activated: true);

      final days = await repository.recentSummaries();
      expect(days.map((day) => day.scheduledMinutes), [600, 480]);
    });

    test('nothing is scheduled before activation', () async {
      await repository.refreshRecentSummaries(const [Fixtures.office], activated: false);
      expect((await repository.recentSummaries()).single.scheduledMinutes, 0);
    });
  });
}
