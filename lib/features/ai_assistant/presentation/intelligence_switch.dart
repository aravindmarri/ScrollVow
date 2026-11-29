import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/platform/protection_models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/sv_widgets.dart';
import '../../protection/presentation/protection_controllers.dart';
import '../../settings/presentation/preferences_controller.dart';

/// The opt-in for on-device AI, with an honest account of whether it can work.
///
/// It appears twice: in Settings, and on the privacy step of onboarding so
/// that "describe your routine" can be offered on first run. The switch only
/// records a choice. Whether the model can actually be used is decided by the
/// native side, and whenever the answer is "no" the reason is shown beneath
/// the switch instead of leaving a control that silently does nothing.
///
/// Nothing here can affect protection: the choice is a preference, and the
/// features it unlocks are read-only.
class IntelligenceSwitch extends ConsumerWidget {
  const IntelligenceSwitch({super.key});

  static const Key switchKey = Key('ai-switch');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preferences = ref.watch(preferencesProvider).value;
    final availability = ref.watch(aiAvailabilityProvider).value;
    final enabled = preferences?.aiEnabled ?? false;

    // Why the model cannot be used although the user asked for it, if that is
    // the case. "Turned off" is skipped: to someone who has just turned it on
    // that is the stale reading, still on screen while the fresh check runs.
    final String? unavailableReason = switch (availability) {
      final current?
          when enabled &&
              !current.isAvailable &&
              current.state != AIAvailabilityState.disabledByUser =>
        current.detail ??
            'Apple Intelligence is not available on this iPhone. Everything else works without it.',
      _ => null,
    };

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SwitchListTile.adaptive(
          key: switchKey,
          secondary: const Icon(SvIcons.sparkle),
          title: const Text('Use Apple Intelligence'),
          subtitle: const Text(
            'Optional. Runs entirely on this iPhone. It can suggest and summarise; it can '
            'never change or weaken your protection.',
          ),
          value: enabled,
          onChanged: (value) => ref.read(preferencesProvider.notifier).setAiEnabled(enabled: value),
        ),
        if (unavailableReason != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(SvSpacing.md, 0, SvSpacing.md, SvSpacing.md),
            child: SvNotice(message: unavailableReason),
          ),
      ],
    );
  }
}
