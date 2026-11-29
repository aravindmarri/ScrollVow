import 'protection_models.dart';

/// The bridge call itself failed: the native side is missing, threw, or
/// returned something unusable. This is distinct from a request the engine
/// understood and refused (those come back as a result with an outcome).
class BridgeFailure implements Exception {
  const BridgeFailure(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'BridgeFailure($code): $message';
}

/// Everything the Flutter layer can ask the native protection engine to do.
///
/// Note what is absent. There is no "disable protection", no "clear shields"
/// and no "set policy". The only way to change what is enforced is
/// [requestPolicyChange] (or the picker), and both are judged by the native
/// strict-mode engine before anything happens.
abstract interface class ProtectionGateway {
  /// True when this gateway reaches the real native engine. The debug gateway
  /// returns false, and the UI then says, permanently and prominently, that
  /// nothing is being blocked.
  bool get enforcesProtection;

  // Authorization
  Future<AuthorizationStatus> requestAuthorization();
  Future<AuthorizationStatus> getAuthorizationStatus();

  // Selection (counts only; tokens never leave native code)
  Future<SelectionSummary> presentActivityPicker();
  Future<SelectionSummary> getSelectionSummary();

  // Policy
  Future<PolicySnapshot> getPolicy();
  Future<PolicyChangeResult> activateProtection(ActivationRequest request);
  Future<MonitoringReport> registerSchedules();
  Future<ProtectionStatus> reconcileProtection();
  Future<ProtectionStatus> getProtectionStatus();
  Future<List<PendingChange>> getPendingChanges();
  Future<PolicyChangePreview> previewPolicyChange(PolicyChangeRequest request);
  Future<PolicyChangeResult> requestPolicyChange(PolicyChangeRequest request);
  Future<PolicySnapshot> cancelPendingChange(String changeId);

  // Accountability
  Future<AccountabilityStatus> getAccountabilityStatus();
  Future<PinOperationResult> setAccountabilityPin(String newPin, {String? currentPin});
  Future<PinOperationResult> verifyAccountabilityPin(String pin);

  // History
  Future<List<ProtectionEvent>> getProtectionEvents();
  Future<void> acknowledgeProtectionEvents(List<String> eventIds);

  // On-device AI (optional, advisory, read-only)
  Future<AIAvailability> getAIAvailability();
  Future<void> setAIEnabled({required bool enabled});
  Future<RoutineSuggestion> generateRoutineSuggestion(String routineText);
  Future<GeneratedText> generateLocalInsights({
    required List<InsightFact> facts,
    required String periodLabel,
    String? goal,
  });
  Future<List<String>> generateEncouragements(String goal);
  Future<GeneratedText> askAssistant(String question, List<InsightFact> facts);
  Future<void> setApprovedShieldMessages(List<String> messages);

  // Environment and diagnostics
  Future<EnvironmentInfo> getEnvironmentInfo();
  Future<void> setDiagnosticsEnabled({required bool enabled});
  Future<void> logDiagnostic(DiagnosticLevel level, String category, String message);
  Future<bool> exportDiagnostics();
  Future<bool> setReminderMinutes(int minutes);
}
