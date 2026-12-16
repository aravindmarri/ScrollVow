import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/platform/protection_models.dart';
import '../../../core/utilities/time_format.dart';
import '../../../shared/widgets/schedule_inputs.dart';
import '../../../shared/widgets/sv_widgets.dart';
import '../../accountability/presentation/pin_sheets.dart';
import '../../vowkey/presentation/vow_key_prompt.dart';
import 'protection_controllers.dart';

/// The one way the UI changes the policy.
///
///  1. Ask the native engine how it would treat the change (preview).
///  2. If it would be delayed, say so plainly - when it takes effect and why -
///     and let the user decide whether to schedule it.
///  3. If the accountability PIN is needed, ask for it.
///  4. If a VowKey is needed, ask for it to be scanned.
///  5. Submit, and report what the engine actually did.
///
/// There is no branch in here that applies a reducing change immediately
/// while strict mode is on, because there is no such call to make: the native
/// engine decides, and this function only relays its answer.
///
/// Returns the engine's result, or `null` when the user backed out.
Future<PolicyChangeResult?> runPolicyChange(
  BuildContext context,
  WidgetRef ref,
  PolicyChangeRequest request, {
  required String description,
}) async {
  final controller = ref.read(policyProvider.notifier);
  final logger = ref.read(loggerProvider);
  final clock = ref.read(clockProvider);

  final PolicyChangePreview preview;
  try {
    preview = await controller.preview(request);
  } on Object catch (error) {
    logger.failure('policy', 'preview', error);
    if (context.mounted) {
      await _showMessage(context, 'Could not check this change', SvFailure.describe(error));
    }
    return null;
  }
  if (!context.mounted) return null;

  if (!preview.isValid) {
    await _showMessage(
      context,
      'This change is not possible',
      preview.message ?? 'The change is not valid.',
    );
    return null;
  }

  if (preview.willBeDelayed) {
    final effectiveAt = clock.now().add(Duration(seconds: preview.delaySeconds));
    final confirmed = await _confirmDelay(context, description, preview, effectiveAt);
    if (confirmed != true || !context.mounted) return null;
  }

  var submitted = request;
  String? pinError;
  var needsVowKey = preview.requiresVowKey;
  while (true) {
    if ((preview.requiresPin && submitted.accountabilityPin == null) || pinError != null) {
      if (!context.mounted) return null;
      final pin = await showPinEntrySheet(
        context,
        reason: 'Ask your accountability partner to enter their PIN to request this change.',
        errorText: pinError,
        partnerCodes: ref.read(accountabilityProvider).value?.usesPartnerCodes ?? false,
      );
      if (pin == null || !context.mounted) return null;
      submitted = request.withPin(pin);
    }
    if (needsVowKey) {
      if (!context.mounted) return null;
      final shown = await showVowKeyPrompt(
        context,
        ref,
        reason: 'This change weakens your protection, so it needs one of your VowKeys.',
      );
      if (!shown || !context.mounted) return null;
      needsVowKey = false;
    }

    final PolicyChangeResult result;
    try {
      result = await controller.submit(submitted);
    } on Object catch (error) {
      logger.failure('policy', 'submit', error);
      if (context.mounted) {
        await _showMessage(context, 'The change was not saved', SvFailure.describe(error));
      }
      return null;
    }
    if (!context.mounted) return result;

    switch (result.outcome) {
      case PolicyChangeOutcome.applied:
        showSvSnack(context, 'Saved.');
        return result;
      case PolicyChangeOutcome.scheduled:
        final when = result.effectiveAt;
        showSvSnack(
          context,
          when == null
              ? 'Scheduled. Your current protection stays in place until then.'
              : 'Scheduled for ${TimeFormat.moment(when, clock.now(), use24Hour: use24HourTime(context))}. '
                    'Your current protection stays in place until then.',
        );
        return result;
      case PolicyChangeOutcome.pinRequired:
        pinError = 'A PIN is needed for this change.';
      case PolicyChangeOutcome.pinInvalid:
        pinError = result.message ?? 'That PIN is not correct.';
      case PolicyChangeOutcome.vowKeyRequired:
        // The key shown was not fresh, or none was: ask again, keeping the
        // PIN that was already accepted.
        needsVowKey = true;
      case PolicyChangeOutcome.pinLockedOut:
        final minutes = ((result.lockoutSeconds ?? 60) / 60).ceil();
        await _showMessage(
          context,
          'Too many incorrect attempts',
          'PIN entry is paused for about $minutes ${minutes == 1 ? 'minute' : 'minutes'}. '
              'Nothing was changed.',
        );
        return result;
      case PolicyChangeOutcome.rejected:
        await _showMessage(
          context,
          'This change is not possible',
          result.message ?? 'The protection engine refused the change.',
        );
        return result;
      case PolicyChangeOutcome.unauthorized:
        await _showMessage(
          context,
          'Screen Time access is needed',
          result.message ?? 'Allow Screen Time access first.',
        );
        return result;
    }
  }
}

Future<bool?> _confirmDelay(
  BuildContext context,
  String description,
  PolicyChangePreview preview,
  DateTime effectiveAt,
) {
  final delay = TimeFormat.delay((preview.delaySeconds / 60).round());
  final when = TimeFormat.moment(effectiveAt, DateTime.now(), use24Hour: use24HourTime(context));
  final reasons = preview.reasons.map((reason) => reason.explanation).join(', and ');
  final removed = preview.removedMinutesPerWeek;

  return showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('This change will wait'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(description, style: Theme.of(dialogContext).textTheme.titleSmall),
            const SizedBox(height: 12),
            Text(
              'Because it ${reasons.isEmpty ? 'reduces your protection' : reasons}, it takes effect '
              'in $delay (around $when), not now.',
            ),
            if (removed > 0) ...[
              const SizedBox(height: 8),
              Text('It removes ${TimeFormat.minutes(removed)} of protected time per week.'),
            ],
            const SizedBox(height: 8),
            const Text(
              'Until then your current protection stays exactly as it is. You can cancel the '
              'request at any time, and it is applied the next time you open ScrollVow after the '
              'wait.',
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Keep as it is'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Schedule the change'),
        ),
      ],
    ),
  );
}

Future<void> _showMessage(BuildContext context, String title, String message) => showDialog<void>(
  context: context,
  builder: (dialogContext) => AlertDialog(
    title: Text(title),
    content: Text(message),
    actions: [
      FilledButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('OK')),
    ],
  ),
);

/// Presents Apple's picker and explains what the engine did with the choice.
///
/// [announce] controls the brief "Blocked list updated." confirmation. A screen
/// that shows the selection itself, such as onboarding, turns it off: there the
/// snack bar would sit on top of the Continue button until it timed out.
///
/// [slot] names the blocked list to change; 0 is the main list.
Future<SelectionSummary?> runSelectionChange(
  BuildContext context,
  WidgetRef ref, {
  bool announce = true,
  int slot = SelectionList.mainSlot,
}) async {
  final logger = ref.read(loggerProvider);
  final clock = ref.read(clockProvider);

  final SelectionSummary summary;
  try {
    summary = await ref.read(selectionProvider.notifier).pick(slot: slot);
  } on Object catch (error) {
    logger.failure('selection', 'picker', error);
    if (context.mounted) {
      await _showMessage(context, 'Could not open the picker', SvFailure.describe(error));
    }
    return null;
  }
  if (!context.mounted) return summary;

  switch (summary.outcome) {
    case SelectionOutcome.unchanged:
    case SelectionOutcome.cancelled:
      break;
    case SelectionOutcome.applied:
      if (announce) showSvSnack(context, 'Blocked list updated.');
    case SelectionOutcome.reductionScheduled:
      final when = summary.pendingEffectiveAt;
      await _showMessage(
        context,
        'Removals will wait',
        'Anything you added is blocked from now on. Items you removed stay blocked until '
            '${when == null ? 'the change delay has passed' : TimeFormat.moment(when, clock.now(), use24Hour: use24HourTime(context))}.',
      );
    case SelectionOutcome.pinRequired:
      if (!context.mounted) return summary;
      await runPolicyChange(
        context,
        ref,
        PolicyChangeRequest.commitSelectionDraft(slot: slot),
        description: 'Remove items from the blocked list',
      );
    case SelectionOutcome.vowKeyRequired:
      await _showMessage(
        context,
        'Show your VowKey first',
        'Taking items off this list weakens your protection. Anything you added is blocked '
            'from now on; show one of your VowKeys, then choose again to remove items.',
      );
      if (!context.mounted) return summary;
      final shown = await showVowKeyPrompt(
        context,
        ref,
        reason: 'Show a VowKey, then choose what to remove again.',
      );
      if (shown && context.mounted) {
        return runSelectionChange(context, ref, announce: announce, slot: slot);
      }
    case SelectionOutcome.limitExceeded:
    case SelectionOutcome.unauthorized:
    case SelectionOutcome.failed:
      await _showMessage(
        context,
        'The blocked list was not changed',
        summary.message ?? 'The selection could not be saved.',
      );
  }
  return summary;
}
