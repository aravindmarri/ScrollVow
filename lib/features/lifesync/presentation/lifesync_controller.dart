import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meta/meta.dart';

import '../../../app/providers.dart';
import '../../../core/platform/protection_models.dart';
import '../../../shared/widgets/sv_widgets.dart';
import '../../protection/presentation/change_flow.dart';
import '../../protection/presentation/protection_controllers.dart';
import '../domain/lifesync_planner.dart';

/// LifeSync settings, kept in the local database and nowhere else.
class LifeSyncSettingsController extends AsyncNotifier<LifeSyncSettings> {
  static const String storageKey = 'lifesync.settings';

  @override
  Future<LifeSyncSettings> build() async {
    final stored = await ref.watch(databaseProvider).readConfiguration(storageKey);
    if (stored == null || stored.isEmpty) return const LifeSyncSettings();
    try {
      return LifeSyncSettings.fromJson((jsonDecode(stored) as Map<Object?, Object?>).cast());
    } on Object catch (error) {
      // Unreadable settings read no calendars, which protects nothing new and
      // removes nothing: the user chooses again.
      ref.read(loggerProvider).failure('lifesync', 'read settings', error);
      return const LifeSyncSettings();
    }
  }

  Future<void> save(LifeSyncSettings settings) async {
    await ref
        .read(databaseProvider)
        .writeConfiguration(storageKey, jsonEncode(settings.toJson()));
    state = AsyncData(settings);
  }
}

final lifeSyncSettingsProvider = AsyncNotifierProvider<LifeSyncSettingsController, LifeSyncSettings>(
  LifeSyncSettingsController.new,
);

final calendarAccessProvider = FutureProvider.autoDispose<CalendarAccess>(
  (ref) => ref.watch(gatewayProvider).getCalendarAccess(),
);

final deviceCalendarsProvider = FutureProvider.autoDispose<List<DeviceCalendar>>((ref) async {
  final access = await ref.watch(calendarAccessProvider.future);
  if (!access.canRead) return const [];
  return ref.watch(gatewayProvider).listCalendars();
});

/// The calendar as it is now, and the protection it asks for.
@immutable
class LifeSyncView {
  const LifeSyncView({required this.occurrences, required this.plan, required this.today});

  final List<CalendarOccurrence> occurrences;
  final LifeSyncPlan plan;

  /// A [LocalDay] number.
  final int today;
}

/// Read again whenever the screen is opened or a setting changes. iOS does
/// not let LifeSync follow a calendar in the background.
final lifeSyncViewProvider = FutureProvider.autoDispose<LifeSyncView>((ref) async {
  final settings = await ref.watch(lifeSyncSettingsProvider.future);
  final access = await ref.watch(calendarAccessProvider.future);
  final now = ref.watch(clockProvider).now();
  final occurrences = access.canRead && settings.calendarIds.isNotEmpty
      ? await ref
            .watch(gatewayProvider)
            .listCalendarEvents(
              calendarIds: settings.calendarIds,
              from: DateTime(now.year, now.month, now.day),
              days: LifeSyncPlanner.horizonDays,
            )
      : const <CalendarOccurrence>[];
  return LifeSyncView(
    occurrences: occurrences,
    plan: LifeSyncPlanner.plan(occurrences, settings, now),
    today: LocalDay.of(now),
  );
});

/// Applying a day's plan. Every step is a request to the native engine,
/// which decides what applies now and what waits.
abstract final class LifeSyncActions {
  /// Sets up or updates a day's calendar protection.
  static Future<bool> protect(
    BuildContext context,
    WidgetRef ref,
    DayPlan plan,
    LifeSyncSettings settings, {
    required String dayLabel,
  }) async {
    final policy = ref.read(policyProvider).value;
    final schedule = LifeSyncPlanner.scheduleFor(plan, settings);
    final existing = policy?.vows
        .where((vow) => vow.id == LifeSyncPlanner.vowId(plan.day))
        .firstOrNull;
    if (existing != null && !policy!.stateOf(existing).isFinished) {
      // More time applies at once; less waits as the vow says.
      final result = await runPolicyChange(
        context,
        ref,
        PolicyChangeRequest.upsertSchedule(schedule),
        description: 'Update the calendar protection for $dayLabel',
      );
      return result?.succeeded ?? false;
    }

    final controller = ref.read(policyProvider.notifier);
    // Finished calendar vows, including one this day's protection was ended
    // with, are cleared first so they do not use up the vows a policy can
    // hold. Deleting a finished vow loosens nothing.
    for (final vow in policy?.vows ?? const <Vow>[]) {
      if (LifeSyncPlanner.isLifeSync(vow) && policy!.stateOf(vow).isFinished) {
        await controller.submit(PolicyChangeRequest.deleteVow(vow.id));
      }
    }

    final vow = LifeSyncPlanner.vowFor(plan.day, settings);
    for (final request in [
      PolicyChangeRequest.upsertVow(vow),
      PolicyChangeRequest.upsertSchedule(schedule),
      PolicyChangeRequest.commitVow(vow.id),
    ]) {
      final PolicyChangeResult result;
      try {
        result = await controller.submit(request);
      } on Object catch (error) {
        ref.read(loggerProvider).failure('lifesync', 'protect a day', error);
        await _abandon(ref, vow.id);
        if (context.mounted) {
          await _tell(context, 'Nothing was protected', SvFailure.describe(error));
        }
        return false;
      }
      if (result.outcome != PolicyChangeOutcome.applied) {
        await _abandon(ref, vow.id);
        if (context.mounted) {
          await _tell(
            context,
            'Nothing was protected',
            result.message ?? 'The protection engine refused it.',
          );
        }
        return false;
      }
    }
    return true;
  }

  /// Ends a day's calendar protection early, through the change flow: with a
  /// lock it waits. The engine keeps a vow in force until it has ended, so
  /// this ends it rather than deleting it.
  static Future<bool> end(
    BuildContext context,
    WidgetRef ref,
    int day, {
    required String dayLabel,
  }) async {
    final result = await runPolicyChange(
      context,
      ref,
      PolicyChangeRequest.endVow(LifeSyncPlanner.vowId(day)),
      description: 'End the calendar protection for $dayLabel',
    );
    return result?.succeeded ?? false;
  }

  /// Removes a day's vow that did not get as far as being made. A draft
  /// holds nothing, so this never waits. If it fails, the draft stays in the
  /// vow list, where it can be deleted by hand.
  static Future<void> _abandon(WidgetRef ref, String id) async {
    final policy = ref.read(policyProvider).value;
    final vow = policy?.vows.where((vow) => vow.id == id).firstOrNull;
    if (vow == null || vow.committedOn != null) return;
    try {
      await ref.read(policyProvider.notifier).submit(PolicyChangeRequest.deleteVow(id));
    } on Object catch (error) {
      ref.read(loggerProvider).failure('lifesync', 'remove an unfinished day', error);
    }
  }

  static Future<void> _tell(BuildContext context, String title, String message) => showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        FilledButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('OK')),
      ],
    ),
  );
}
