import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/onboarding_draft.dart';

/// Holds what has been entered during onboarding. Purely in memory: nothing
/// is written anywhere, and nothing is enforced, until activation.
class OnboardingController extends Notifier<OnboardingDraft> {
  @override
  OnboardingDraft build() => const OnboardingDraft();

  void update(OnboardingDraft Function(OnboardingDraft draft) change) => state = change(state);
}

final onboardingDraftProvider = NotifierProvider<OnboardingController, OnboardingDraft>(
  OnboardingController.new,
);
