import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/platform/protection_models.dart';

// View-models for everything protection-related. Each one is a thin wrapper
// that asks the native engine and exposes the answer as an AsyncValue; none
// of them holds a rule of its own.

// ---------------------------------------------------------------------------
// Authorization
// ---------------------------------------------------------------------------
class AuthorizationController extends AsyncNotifier<AuthorizationStatus> {
  @override
  Future<AuthorizationStatus> build() => ref.watch(gatewayProvider).getAuthorizationStatus();

  /// Asks iOS for Screen Time access. Only ever called from a button.
  Future<AuthorizationStatus> request() async {
    final gateway = ref.read(gatewayProvider);
    final logger = ref.read(loggerProvider);
    final next = await AsyncValue.guard(gateway.requestAuthorization);
    if (!ref.mounted) return next.value ?? _unknown;
    state = next;
    if (next.hasError) logger.failure('authorization', 'request', next.error!);
    ref.invalidate(protectionStatusProvider);
    return next.value ?? _unknown;
  }

  Future<void> refresh() async {
    final gateway = ref.read(gatewayProvider);
    final next = await AsyncValue.guard(gateway.getAuthorizationStatus);
    if (ref.mounted) state = next;
  }

  static const AuthorizationStatus _unknown = AuthorizationStatus(
    state: AuthorizationState.unavailable,
    canRequest: true,
    detail: 'ScrollVow could not reach its protection engine.',
  );
}

final authorizationProvider = AsyncNotifierProvider<AuthorizationController, AuthorizationStatus>(
  AuthorizationController.new,
);

// ---------------------------------------------------------------------------
// Policy
// ---------------------------------------------------------------------------
class PolicyController extends AsyncNotifier<PolicySnapshot> {
  @override
  Future<PolicySnapshot> build() => ref.watch(repositoryProvider).syncPolicy();

  Future<void> refresh() async {
    final repository = ref.read(repositoryProvider);
    final next = await AsyncValue.guard(repository.syncPolicy);
    if (ref.mounted) state = next;
  }

  /// Asks the native engine how it would treat [request], without applying it.
  Future<PolicyChangePreview> preview(PolicyChangeRequest request) =>
      ref.read(gatewayProvider).previewPolicyChange(request);

  /// Submits a change. The native strict-mode engine decides whether it
  /// applies now, waits, needs the PIN, or is refused.
  Future<PolicyChangeResult> submit(PolicyChangeRequest request) async {
    final gateway = ref.read(gatewayProvider);
    final result = await gateway.requestPolicyChange(request);
    await _adopt(result.policy);
    return result;
  }

  Future<PolicyChangeResult> activate(ActivationRequest request) async {
    final gateway = ref.read(gatewayProvider);
    final result = await gateway.activateProtection(request);
    await _adopt(result.policy);
    return result;
  }

  /// Cancelling keeps the current protection, so it needs no confirmation
  /// from the engine beyond doing it.
  Future<void> cancelPending(String changeId) async {
    final gateway = ref.read(gatewayProvider);
    await _adopt(await gateway.cancelPendingChange(changeId));
  }

  Future<void> _adopt(PolicySnapshot policy) async {
    final repository = ref.read(repositoryProvider);
    await repository.mirror(policy);
    if (!ref.mounted) return;
    state = AsyncData(policy);
    ref.invalidate(protectionStatusProvider);
    ref.invalidate(selectionProvider);
    ref.invalidate(accountabilityProvider);
  }
}

final policyProvider = AsyncNotifierProvider<PolicyController, PolicySnapshot>(
  PolicyController.new,
);

// ---------------------------------------------------------------------------
// Live status
// ---------------------------------------------------------------------------
class ProtectionStatusController extends AsyncNotifier<ProtectionStatus> {
  @override
  Future<ProtectionStatus> build() => _reconcile();

  /// Asks the native engine to reconcile and report. History import rides
  /// along; a failure there never hides the status.
  Future<ProtectionStatus> _reconcile() async {
    final gateway = ref.read(gatewayProvider);
    final repository = ref.read(repositoryProvider);
    final logger = ref.read(loggerProvider);

    final status = await gateway.reconcileProtection();
    try {
      await repository.importEvents();
      final policy = await gateway.getPolicy();
      await repository.refreshRecentSummaries(
        policy.schedules,
        activated: policy.isActivated,
        vows: policy.vows,
      );
    } on Object catch (error) {
      logger.failure('sync', 'history import', error);
    }
    return status;
  }

  Future<void> refresh() async {
    final next = await AsyncValue.guard(_reconcile);
    if (!ref.mounted) return;
    state = next;
    // A reconciliation can apply a change whose delay has elapsed.
    final known = ref.read(policyProvider).value?.version;
    final current = next.value?.policyVersion;
    if (current != null && known != null && current != known) {
      ref.invalidate(policyProvider);
    }
  }
}

final protectionStatusProvider =
    AsyncNotifierProvider<ProtectionStatusController, ProtectionStatus>(
      ProtectionStatusController.new,
    );

// ---------------------------------------------------------------------------
// Selection (counts only)
// ---------------------------------------------------------------------------
class SelectionController extends AsyncNotifier<SelectionSummary> {
  @override
  Future<SelectionSummary> build() => ref.watch(gatewayProvider).getSelectionSummary();

  /// Opens Apple's picker for the blocked list in [slot]. The result says
  /// what the engine did with the choice: applied, scheduled, waiting for a
  /// PIN, and so on.
  Future<SelectionSummary> pick({int slot = SelectionList.mainSlot}) async {
    final gateway = ref.read(gatewayProvider);
    final summary = await gateway.presentActivityPicker(slot: slot);
    if (!ref.mounted) return summary;
    // This provider holds the main list. The others are read from the policy.
    if (slot == SelectionList.mainSlot) state = AsyncData(summary);
    ref.invalidate(policyProvider);
    ref.invalidate(protectionStatusProvider);
    return summary;
  }
}

final selectionProvider = AsyncNotifierProvider<SelectionController, SelectionSummary>(
  SelectionController.new,
);

// ---------------------------------------------------------------------------
// Accountability
// ---------------------------------------------------------------------------
class AccountabilityController extends AsyncNotifier<AccountabilityStatus> {
  @override
  Future<AccountabilityStatus> build() => ref.watch(gatewayProvider).getAccountabilityStatus();

  /// [newPin] and [currentPin] are passed straight to the native vault and are
  /// not kept, logged or stored anywhere in the Flutter layer.
  Future<PinOperationResult> setPin(String newPin, {String? currentPin}) async {
    final gateway = ref.read(gatewayProvider);
    final result = await gateway.setAccountabilityPin(newPin, currentPin: currentPin);
    if (ref.mounted) ref.invalidateSelf();
    return result;
  }
}

final accountabilityProvider =
    AsyncNotifierProvider<AccountabilityController, AccountabilityStatus>(
      AccountabilityController.new,
    );

// ---------------------------------------------------------------------------
// On-device AI availability
// ---------------------------------------------------------------------------
final aiAvailabilityProvider = FutureProvider<AIAvailability>(
  (ref) => ref.watch(gatewayProvider).getAIAvailability(),
);
