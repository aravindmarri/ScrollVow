import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/platform/protection_models.dart';
import '../../../shared/widgets/sv_widgets.dart';
import '../../protection/presentation/change_flow.dart';
import '../../protection/presentation/protection_controllers.dart';
import '../../schedules/domain/schedule_evaluator.dart';
import '../../schedules/domain/schedule_models.dart';
import '../../settings/presentation/shield_messages_controller.dart';
import '../data/vow_journal.dart';
import '../domain/vow_presentation.dart';

/// Making, ending and deleting vows, and starting a focus session.
///
/// Every step is a request to the native engine through the change flow: it
/// decides what applies now and what waits. Nothing here changes a vow by
/// itself.
abstract final class VowActions {
  /// Focus sessions are vows whose identifiers start with this.
  static const String focusPrefix = 'focus-';

  /// The lengths offered for a focus session, in minutes.
  static const List<int> focusLengths = [25, 45, 60, 90, 120, 180];

  static String newIdentifier(WidgetRef ref, String prefix) =>
      '$prefix${ref.read(clockProvider).now().microsecondsSinceEpoch.toRadixString(36)}';

  static bool isFocusSession(Vow vow) => vow.id.startsWith(focusPrefix);

  /// Asks before making [vow], then makes it.
  static Future<bool> make(BuildContext context, WidgetRef ref, Vow vow) async {
    final confirmed = await _confirm(
      context,
      title: 'Make “${vow.name}”?',
      message: VowPresentation.commitment(vow),
      action: 'Make the vow',
    );
    if (confirmed != true || !context.mounted) return false;
    final result = await runPolicyChange(
      context,
      ref,
      PolicyChangeRequest.commitVow(vow.id),
      description: 'Make the vow “${vow.name}”',
    );
    return result?.succeeded ?? false;
  }

  /// Asks before ending [vow] early, then requests it. The engine decides
  /// whether it waits.
  static Future<bool> endEarly(BuildContext context, WidgetRef ref, Vow vow) async {
    final confirmed = await _confirm(
      context,
      title: 'End “${vow.name}” early?',
      message:
          '${VowPresentation.rule(vow)} Once it ends, its schedules stop from that day on. '
          'Your other schedules and vows are not affected.',
      action: 'End early',
    );
    if (confirmed != true || !context.mounted) return false;
    final result = await runPolicyChange(
      context,
      ref,
      PolicyChangeRequest.endVow(vow.id),
      description: 'End the vow “${vow.name}” early',
    );
    return result?.succeeded ?? false;
  }

  /// Asks before deleting a draft or a finished vow, then deletes it.
  static Future<bool> delete(BuildContext context, WidgetRef ref, Vow vow) async {
    final confirmed = await _confirm(
      context,
      title: vow.isDraft ? 'Delete this draft?' : 'Delete “${vow.name}”?',
      message: vow.isDraft
          ? 'The draft and its schedules are removed, with its journal and its lines for the '
                'blocked screen. Nothing it would have protected is protected yet, so nothing '
                'else changes.'
          : 'The vow has finished. It is removed from this list together with its schedules, '
                'its journal and its lines for the blocked screen.',
      action: 'Delete',
    );
    if (confirmed != true || !context.mounted) return false;
    final result = await runPolicyChange(
      context,
      ref,
      PolicyChangeRequest.deleteVow(vow.id),
      description: 'Delete the vow “${vow.name}”',
    );
    if (result?.outcome != PolicyChangeOutcome.applied) return false;
    // What only belonged to the vow goes with it.
    await ref.read(shieldMessagesProvider.notifier).removeForVow(vow.id);
    await ref.read(vowJournalProvider).deleteFor(vow.id);
    return true;
  }

  /// Starts a focus session of [minutes] from now: a Focus vow for today with
  /// one schedule. With [locked], ending it early waits an hour.
  ///
  /// Returns the session's vow identifier, or `null` when it was not started.
  static Future<String?> startFocusSession(
    BuildContext context,
    WidgetRef ref, {
    required int minutes,
    required int slot,
    required bool locked,
  }) async {
    final controller = ref.read(policyProvider.notifier);
    final policy = ref.read(policyProvider).value;
    final (today, minute) = ScheduleEvaluator.calendarPosition(ref.read(clockProvider).now());

    // Finished sessions are cleared first, so that they do not use up the
    // vows a policy can hold. Deleting a finished vow loosens nothing; if the
    // engine says otherwise (a session that ran past midnight is still
    // running), it is left alone.
    for (final vow in policy?.vows ?? const <Vow>[]) {
      if (isFocusSession(vow) && policy!.stateOf(vow).isFinished) {
        await controller.submit(PolicyChangeRequest.deleteVow(vow.id));
      }
    }

    final id = newIdentifier(ref, focusPrefix);
    final vow = Vow(
      id: id,
      name: 'Focus session',
      mode: VowMode.focus,
      startDay: today,
      lastDay: today,
      cooldownMinutes: locked ? 60 : 0,
    );
    final schedule = FocusSchedule(
      id: '$id-time',
      name: 'Focus session',
      kind: ScheduleKind.custom,
      isEnabled: true,
      windows: [
        ScheduleWindow(
          weekdayMask: 1 << LocalDay.weekday(today),
          startMinute: minute,
          endMinute: (minute + minutes) % ScheduleWindow.minutesPerDay,
        ),
      ],
      vowId: id,
    ).onList(slot);

    for (final request in [
      PolicyChangeRequest.upsertVow(vow),
      PolicyChangeRequest.upsertSchedule(schedule),
      PolicyChangeRequest.commitVow(id),
    ]) {
      final PolicyChangeResult result;
      try {
        result = await controller.submit(request);
      } on Object catch (error) {
        ref.read(loggerProvider).failure('vows', 'focus session', error);
        await _abandon(ref, id);
        if (context.mounted) {
          await _tell(context, 'The session did not start', SvFailure.describe(error));
        }
        return null;
      }
      if (result.outcome != PolicyChangeOutcome.applied) {
        await _abandon(ref, id);
        if (context.mounted) {
          await _tell(
            context,
            'The session did not start',
            result.message ?? 'The protection engine refused it.',
          );
        }
        return null;
      }
    }
    return id;
  }

  /// Removes a session that did not get as far as being made. A draft holds
  /// nothing, so this never waits. If it fails, the draft stays in the vow
  /// list, where it can be deleted by hand.
  static Future<void> _abandon(WidgetRef ref, String id) async {
    try {
      await ref.read(policyProvider.notifier).submit(PolicyChangeRequest.deleteVow(id));
    } on Object catch (error) {
      ref.read(loggerProvider).failure('vows', 'remove an unfinished focus session', error);
    }
  }

  static Future<bool?> _confirm(
    BuildContext context, {
    required String title,
    required String message,
    required String action,
  }) => showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(child: Text(message)),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Not now'),
        ),
        FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: Text(action)),
      ],
    ),
  );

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
