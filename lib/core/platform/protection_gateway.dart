import '../../features/schedules/domain/schedule_models.dart';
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

  // Selection (counts only; tokens never leave native code). [slot] names the
  // blocked list; 0 is the main list.
  Future<SelectionSummary> presentActivityPicker({int slot = SelectionList.mainSlot});
  Future<SelectionSummary> getSelectionSummary({int slot = SelectionList.mainSlot});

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

  /// What the policy is expected to do over the coming days, by the rules
  /// that enforce it. With [draftSchedules], those schedules are simulated in
  /// place of the ones in force and pending changes are left out.
  ///
  /// A preview. Nothing in the answer says what the device is doing.
  Future<PolicySimulation> simulatePolicy({List<FocusSchedule>? draftSchedules, int dayCount = 7});

  // Accountability
  Future<AccountabilityStatus> getAccountabilityStatus();
  Future<PinOperationResult> setAccountabilityPin(String newPin, {String? currentPin});
  Future<PinOperationResult> verifyAccountabilityPin(String pin);

  /// Switches the partner to codes from their own authenticator app. The
  /// secret is shown natively and never reaches Dart.
  Future<PinOperationResult> setUpPartnerCodes({String? currentPin});

  /// Every time the partner's approval was asked for, newest first.
  Future<List<PartnerApproval>> getPartnerApprovals();

  // Encrypted backup. Sealing, the share sheet and the Files picker are
  // native; the passphrase is used there and never stored.

  /// Seals [contents] with [passphrase] and offers the file to keep.
  Future<bool> exportBackup(String contents, String passphrase);

  /// Lets the user pick a backup file; held natively for [openBackup].
  Future<bool> pickBackup();

  /// Opens the file picked last with [passphrase].
  Future<BackupOpenResult> openBackup(String passphrase);

  // VowKey: NFC tags and QR codes as friction. Scanning happens natively;
  // what a tag or code holds never crosses the bridge.
  Future<VowKeyStatus> getVowKeyStatus();
  Future<VowKeyResult> registerVowKey(VowKeyKind kind, String name);

  /// A registered key counts for the next weakening change, once, within
  /// two minutes.
  Future<VowKeyResult> presentVowKey(VowKeyKind kind);

  /// Needs a key shown first.
  Future<VowKeyResult> removeVowKey(String id);
  Future<VowKeyResult> requestVowKeyReset();
  Future<VowKeyResult> cancelVowKeyReset();

  // History
  Future<List<ProtectionEvent>> getProtectionEvents();
  Future<void> acknowledgeProtectionEvents(List<String> eventIds);

  /// The native engine's local record of changes, newest first. There is no
  /// call to add to it or remove from it.
  Future<List<ChangeRecord>> getChangeHistory();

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
  Future<void> setApprovedShieldMessages(List<ShieldMessage> messages);

  // LifeSync (read only: nothing here can write to a calendar)
  Future<CalendarAccess> getCalendarAccess();
  Future<CalendarAccess> requestCalendarAccess();
  Future<List<DeviceCalendar>> listCalendars();

  /// Occurrences in [calendarIds] from [from] for [days] days (at most 14),
  /// sorted by start. Empty without full access.
  Future<List<CalendarOccurrence>> listCalendarEvents({
    required List<String> calendarIds,
    required DateTime from,
    required int days,
  });

  // Environment and diagnostics
  Future<EnvironmentInfo> getEnvironmentInfo();
  Future<void> setDiagnosticsEnabled({required bool enabled});
  Future<void> logDiagnostic(DiagnosticLevel level, String category, String message);
  Future<bool> exportDiagnostics();
  Future<bool> setReminderMinutes(int minutes);

  /// Opens the page for this app in the system Settings app.
  Future<bool> openSystemSettings();
}
