import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/platform/protection_models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/sv_logo.dart';
import '../../../shared/widgets/sv_widgets.dart';
import '../../protection/presentation/protection_controllers.dart';
import '../../settings/presentation/shield_messages_controller.dart';
import '../domain/onboarding_draft.dart';
import 'onboarding_controller.dart';
import 'onboarding_steps.dart';

/// First-run setup: eight steps, ending with an explicit confirmation.
///
/// Nothing is enforced until the last step. Each "Continue" is only enabled
/// when its step is genuinely satisfied - in particular, the flow cannot move
/// past Screen Time access without access having actually been granted.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  static const int stepCount = 8;

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  int _step = 0;
  bool _confirmed = false;
  bool _activating = false;
  String? _activationError;

  void _goTo(int step) => setState(() {
    _step = step.clamp(0, OnboardingScreen.stepCount - 1).toInt();
    _activationError = null;
  });

  Future<void> _activate() async {
    final draft = ref.read(onboardingDraftProvider);
    final controller = ref.read(policyProvider.notifier);
    final logger = ref.read(loggerProvider);
    // Read now: once activation succeeds the router leaves this screen.
    final messages = ref.read(shieldMessagesProvider.notifier);
    setState(() {
      _activating = true;
      _activationError = null;
    });
    try {
      final result = await controller.activate(draft.activationRequest);
      if (!mounted) return;
      if (result.outcome == PolicyChangeOutcome.applied) {
        logger.notice('onboarding', 'protection activated');
        if (draft.reason.trim().isNotEmpty) {
          // A line the user wrote is theirs to have on the shield; a failure
          // here leaves protection as it is and the reason can be added later
          // in Settings.
          try {
            await messages.approve(draft.reason, fromModel: false);
          } on Object catch (error) {
            logger.failure('onboarding', 'reason', error);
          }
        }
        // The router reacts to the activated policy and leaves onboarding.
        return;
      }
      setState(() {
        _activating = false;
        _activationError = result.message ?? 'Protection could not be activated.';
      });
    } on Object catch (error) {
      logger.failure('onboarding', 'activation', error);
      if (!mounted) return;
      setState(() {
        _activating = false;
        _activationError = SvFailure.describe(error);
      });
    }
  }

  /// Whether the current step may be left, and if not, why.
  String? _blocker(OnboardingDraft draft) {
    switch (_step) {
      case 2:
        final authorization = ref.watch(authorizationProvider).value;
        return authorization?.isApproved == true ? null : 'Allow Screen Time access to continue.';
      case 3:
        if (!draft.officeEnabled) return null;
        return OnboardingSteps.windowsProblem(draft.officeWindows);
      case 4:
        if (draft.sleepEnabled) {
          final problem = OnboardingSteps.windowsProblem(draft.sleepWindows);
          if (problem != null) return problem;
        }
        return draft.schedules.isEmpty ? 'Add office hours, sleeping hours or both.' : null;
      case 5:
        final selection = ref.watch(selectionProvider).value;
        return selection == null || selection.isEmpty
            ? 'Choose at least one app, category or website.'
            : null;
      case 7:
        if (draft.problem != null) return draft.problem;
        return _confirmed ? null : 'Tick the confirmation to activate.';
      default:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final draft = ref.watch(onboardingDraftProvider);
    final blocker = _blocker(draft);
    final isLast = _step == OnboardingScreen.stepCount - 1;

    final Widget body = switch (_step) {
      0 => const WelcomeStep(),
      1 => const PrivacyStep(),
      2 => const AuthorizationStep(),
      3 => const OfficeHoursStep(),
      4 => const SleepHoursStep(),
      5 => const SelectionStep(),
      6 => const StrictModeStep(),
      _ => ReviewStep(
        confirmed: _confirmed,
        onConfirmedChanged: (value) => setState(() => _confirmed = value),
        onEdit: _goTo,
      ),
    };

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: _step == 0
            ? null
            : IconButton(
                onPressed: _activating ? null : () => _goTo(_step - 1),
                icon: const Icon(SvIcons.back),
                tooltip: 'Back',
              ),
        title: _step == 0 ? null : const SvLogo(size: 30),
        centerTitle: true,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(4),
          child: Semantics(
            label: 'Step ${_step + 1} of ${OnboardingScreen.stepCount}',
            child: LinearProgressIndicator(
              value: (_step + 1) / OnboardingScreen.stepCount,
              minHeight: 3,
            ),
          ),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                key: ValueKey<int>(_step),
                padding: const EdgeInsets.fromLTRB(
                  SvSpacing.lg,
                  SvSpacing.lg,
                  SvSpacing.lg,
                  SvSpacing.md,
                ),
                child: body,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(SvSpacing.lg, 0, SvSpacing.lg, SvSpacing.md),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_activationError != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: SvSpacing.sm),
                      child: SvNotice(tone: SvNoticeTone.problem, message: _activationError!),
                    )
                  else if (blocker != null && _step >= 2)
                    Padding(
                      padding: const EdgeInsets.only(bottom: SvSpacing.sm),
                      child: Text(
                        blocker,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      key: const Key('onboarding-primary'),
                      onPressed: blocker != null || _activating
                          ? null
                          : (isLast ? _activate : () => _goTo(_step + 1)),
                      child: Text(switch (_step) {
                        0 => 'Get started',
                        7 => _activating ? 'Activating…' : 'Activate protection',
                        _ => 'Continue',
                      }),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
