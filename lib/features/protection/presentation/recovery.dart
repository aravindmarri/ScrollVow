import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/platform/protection_models.dart';
import '../../../shared/widgets/sv_widgets.dart';
import 'protection_controllers.dart';

/// Set when the saved configuration is unreadable and there is no local copy
/// to restore from, and the user has chosen to go through setup again.
class SetupAgainController extends Notifier<bool> {
  @override
  bool build() => false;

  void request() => state = true;
}

final setupAgainProvider = NotifierProvider<SetupAgainController, bool>(SetupAgainController.new);

/// Recovery for a damaged native configuration.
///
/// The native engine keeps its policy in two checksummed files. If both are
/// unreadable it stops trusting them and leaves any shield that was up in
/// place. This flow restores the policy from the mirror in the Flutter
/// database - the schedules and settings as they were last known - and
/// re-activates it.
///
/// Recovery restores what existed; it is not a way to pick a weaker setup.
/// The mirror is submitted as it is, with no opportunity to edit it first.
Future<void> runConfigurationRecovery(BuildContext context, WidgetRef ref) async {
  final repository = ref.read(repositoryProvider);
  final logger = ref.read(loggerProvider);
  final policyController = ref.read(policyProvider.notifier);
  final setupAgain = ref.read(setupAgainProvider.notifier);

  final ActivationRequest? request;
  try {
    request = await repository.mirroredActivation();
  } on Object catch (error) {
    logger.failure('recovery', 'read mirror', error);
    if (context.mounted) showSvSnack(context, 'The local copy could not be read.');
    return;
  }
  if (!context.mounted) return;

  if (request == null) {
    final again = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Nothing to restore from'),
        content: const Text(
          'ScrollVow has no local copy of your schedules. You can go through setup again to '
          'create a new configuration.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Set up again'),
          ),
        ],
      ),
    );
    if (again ?? false) setupAgain.request();
    return;
  }

  final count = request.schedules.length;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Restore your configuration?'),
      content: Text(
        'ScrollVow will restore $count ${count == 1 ? 'schedule' : 'schedules'} and your strict-mode '
        'settings exactly as they were last saved on this device.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Restore'),
        ),
      ],
    ),
  );
  if (confirmed != true) return;

  try {
    final result = await policyController.activate(request);
    logger.notice('recovery', 'configuration restore: ${result.outcome.name}');
    if (!context.mounted) return;
    showSvSnack(
      context,
      result.outcome == PolicyChangeOutcome.applied
          ? 'Configuration restored.'
          : (result.message ?? 'The configuration could not be restored.'),
    );
  } on Object catch (error) {
    logger.failure('recovery', 'restore', error);
    if (context.mounted) showSvSnack(context, SvFailure.describe(error));
  }
}
