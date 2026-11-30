import 'package:meta/meta.dart';

// Protection integrity (VowGuard), mirrored from the native
// `IntegrityMonitor`.
//
// On an iPhone the report shown to the user is computed natively. This copy
// backs the simulated engine used in tests and previews, and the two are held
// together by `test_vectors/integrity_cases.json`.

/// The one-line answer to "what state is protection in?".
enum IntegrityState {
  /// Protected time is under way and nothing observable contradicts it.
  active,

  /// Protected time is coming.
  scheduled,

  /// Set up, with nothing on the timetable.
  idle,
  notConfigured,
  awaitingAuthorization,

  /// Set up, but something is stopping it from working fully.
  degraded,
  recoveryRequired,

  /// This build or this environment cannot enforce anything.
  unavailable;

  static IntegrityState fromName(String name) =>
      IntegrityState.values.firstWhere((state) => state.name == name);
}

/// Whether the things the app can read back match the plan.
enum ObservedState {
  match,
  mismatch,
  unknown;

  static ObservedState fromName(String name) =>
      ObservedState.values.firstWhere((state) => state.name == name);
}

/// The only evidence of enforcement an app ever gets: iOS asked the shield
/// extension how to draw a shield.
enum EvidenceLevel {
  seenThisWindow,
  seenEarlier,

  /// Not a fault. Nobody may have opened a blocked app yet.
  never,
  notApplicable;

  static EvidenceLevel fromName(String name) =>
      EvidenceLevel.values.firstWhere((level) => level.name == name);
}

enum FindingSeverity {
  info,
  warning,
  critical;

  static FindingSeverity fromName(String name) =>
      FindingSeverity.values.firstWhere((severity) => severity.name == name);
}

/// What the user, or the app on their behalf, can do about a finding.
enum FindingAction {
  noAction,
  authorize,
  chooseApps,
  reregister,
  restore,
  reconcile,
  openSettings,
  exportDiagnostics;

  /// The shared vectors write "none" for [noAction].
  static FindingAction fromName(String name) => name == 'none'
      ? FindingAction.noAction
      : FindingAction.values.firstWhere((action) => action.name == name);
}

/// Codes of the findings. The same strings the native monitor reports.
abstract final class IntegrityCode {
  static const String appGroupUnavailable = 'app_group_unavailable';
  static const String environmentSimulator = 'environment_simulator';
  static const String authorizationRequired = 'authorization_required';
  static const String authorizationRevoked = 'authorization_revoked';
  static const String authorizationRestricted = 'authorization_restricted';
  static const String authorizationUnavailable = 'authorization_unavailable';
  static const String entitlementMissing = 'entitlement_missing';
  static const String environmentUnsupported = 'environment_unsupported';
  static const String policyCorrupt = 'policy_corrupt';
  static const String policyMissing = 'policy_missing';
  static const String policyRecoveredFromBackup = 'policy_recovered_from_backup';
  static const String selectionVoided = 'selection_voided';
  static const String selectionEmpty = 'selection_empty';
  static const String shieldNotApplied = 'shield_not_applied';
  static const String shieldUnexpected = 'shield_unexpected';
  static const String legacyShield = 'legacy_shield';
  static const String monitoringMissing = 'monitoring_missing';
  static const String monitoringFailed = 'monitoring_failed';
  static const String monitoringOutdated = 'monitoring_outdated';
  static const String monitoringStale = 'monitoring_stale';
  static const String monitorNotRunning = 'monitor_not_running';
  static const String monitorLate = 'monitor_late';
  static const String pendingNotApplied = 'pending_not_applied';
  static const String clockSuspicious = 'clock_suspicious';
  static const String timeZoneGrace = 'time_zone_grace';
  static const String extensionErrors = 'extension_errors';

  // Found by the Flutter layer, about its own database.
  static const String historyRebuilt = 'app_history_rebuilt';
  static const String mirrorBehind = 'app_mirror_behind';
}

@immutable
class IntegrityFinding {
  const IntegrityFinding({
    required this.code,
    required this.severity,
    this.action = FindingAction.noAction,
    this.slot,
  });

  factory IntegrityFinding.fromJson(Map<String, Object?> json) => IntegrityFinding(
    code: json['code']! as String,
    severity: FindingSeverity.fromName(json['severity']! as String),
    action: FindingAction.fromName(json['action']! as String),
    slot: json['slot'] as int?,
  );

  final String code;
  final FindingSeverity severity;
  final FindingAction action;

  /// The blocked list the finding is about, when it is about one.
  final int? slot;

  @override
  bool operator ==(Object other) =>
      other is IntegrityFinding &&
      other.code == code &&
      other.severity == severity &&
      other.action == action &&
      other.slot == slot;

  @override
  int get hashCode => Object.hash(code, severity, action, slot);

  @override
  String toString() =>
      'IntegrityFinding($code, ${severity.name}, ${action.name}${slot == null ? '' : ', list $slot'})';
}

/// What can be observed about one blocked list.
@immutable
class SlotFact {
  const SlotFact({
    required this.slot,
    this.referenced = false,
    this.items = 0,
    this.voided = false,
    this.shieldApplied = false,
  });

  factory SlotFact.fromJson(Map<String, Object?> json) => SlotFact(
    slot: json['slot']! as int,
    referenced: json['referenced']! as bool,
    items: json['items']! as int,
    voided: json['voided']! as bool,
    shieldApplied: json['shieldApplied']! as bool,
  );

  final int slot;

  /// A schedule that is switched on shields this list.
  final bool referenced;
  final int items;
  final bool voided;
  final bool shieldApplied;
}

/// Everything the monitor is told. Each field is something that was read, not
/// something that was inferred.
@immutable
class IntegrityFacts {
  const IntegrityFacts({
    this.appGroupAvailable = true,
    this.isSimulator = false,
    this.authorization = 'approved',
    this.policy = 'loaded',
    this.activated = true,
    this.intendedSlots = const [],
    this.nextStartKnown = false,
    this.slots = const [],
    this.legacyShieldApplied = false,
    this.monitoringPlanned = const [],
    this.monitoringRegistered = const [],
    this.monitoringFailures = 0,
    this.monitoringUpToDate = true,
    this.clockSuspicious = false,
    this.timeZoneGrace = false,
    this.missedBoundaries = 0,
    this.recentExtensionErrors = 0,
    this.pendingDue = 0,
    this.secondsSinceShieldSeen,
    this.secondsSinceWindowStart,
  });

  factory IntegrityFacts.fromJson(Map<String, Object?> json) => IntegrityFacts(
    appGroupAvailable: json['appGroupAvailable']! as bool,
    isSimulator: json['isSimulator']! as bool,
    authorization: json['authorization']! as String,
    policy: json['policy']! as String,
    activated: json['activated']! as bool,
    intendedSlots: (json['intendedSlots']! as List<Object?>).cast<int>(),
    nextStartKnown: json['nextStartKnown']! as bool,
    slots: [
      for (final slot in json['slots']! as List<Object?>)
        SlotFact.fromJson((slot! as Map<Object?, Object?>).cast<String, Object?>()),
    ],
    legacyShieldApplied: json['legacyShieldApplied']! as bool,
    monitoringPlanned: (json['monitoringPlanned']! as List<Object?>).cast<String>(),
    monitoringRegistered: (json['monitoringRegistered']! as List<Object?>).cast<String>(),
    monitoringFailures: json['monitoringFailures']! as int,
    monitoringUpToDate: json['monitoringUpToDate']! as bool,
    clockSuspicious: json['clockSuspicious']! as bool,
    timeZoneGrace: json['timeZoneGrace']! as bool,
    missedBoundaries: json['missedBoundaries']! as int,
    recentExtensionErrors: json['recentExtensionErrors']! as int,
    pendingDue: json['pendingDue']! as int,
    secondsSinceShieldSeen: json['secondsSinceShieldSeen'] as int?,
    secondsSinceWindowStart: json['secondsSinceWindowStart'] as int?,
  );

  final bool appGroupAvailable;
  final bool isSimulator;

  /// The name of an `AuthorizationState`.
  final String authorization;

  /// `loaded`, `recoveredFromBackup`, `missing` or `corrupt`.
  final String policy;
  final bool activated;

  /// Blocked lists the plan says should be shielded now.
  final List<int> intendedSlots;

  /// The plan has protected time somewhere in the week.
  final bool nextStartKnown;
  final List<SlotFact> slots;
  final bool legacyShieldApplied;
  final List<String> monitoringPlanned;
  final List<String> monitoringRegistered;
  final int monitoringFailures;
  final bool monitoringUpToDate;
  final bool clockSuspicious;
  final bool timeZoneGrace;
  final int missedBoundaries;
  final int recentExtensionErrors;
  final int pendingDue;
  final int? secondsSinceShieldSeen;
  final int? secondsSinceWindowStart;
}

/// Protection health, with three kinds of knowledge kept apart.
///
///  * [intended]: the plan says something should be shielded now.
///  * [observed]: the app read back its own stores and registrations, and
///    they match the plan or they do not. That shows the request to shield
///    was recorded. It does not show that iOS is shielding.
///  * [evidence]: iOS asked the shield extension to draw a shield. This is
///    the only sign of enforcement an app can have, and it is absent whenever
///    nobody has opened a blocked app.
///
/// The interface must never turn the first two into a claim about the third.
@immutable
class IntegrityReport {
  const IntegrityReport({
    required this.state,
    required this.intended,
    required this.observed,
    required this.evidence,
    this.findings = const [],
    this.shieldsSeenCount = 0,
    this.missedBoundaries = 0,
    this.lastShieldSeenAt,
    this.protectedSince,
    this.lastExtensionRunAt,
  });

  /// What is shown when the engine could not be asked at all.
  static const IntegrityReport unknown = IntegrityReport(
    state: IntegrityState.unavailable,
    intended: false,
    observed: ObservedState.unknown,
    evidence: EvidenceLevel.notApplicable,
  );

  final IntegrityState state;
  final bool intended;
  final ObservedState observed;
  final EvidenceLevel evidence;
  final List<IntegrityFinding> findings;

  /// How many times iOS has asked the shield extension to draw a shield.
  final int shieldsSeenCount;

  /// Schedule boundaries in a row at which the monitor extension was not
  /// seen to run.
  final int missedBoundaries;
  final DateTime? lastShieldSeenAt;
  final DateTime? protectedSince;
  final DateTime? lastExtensionRunAt;

  bool get hasCritical => findings.any((finding) => finding.severity == FindingSeverity.critical);

  /// Findings in the order they should be dealt with: the most serious first,
  /// otherwise as the monitor reported them.
  List<IntegrityFinding> get orderedFindings => [
    for (final severity in const [
      FindingSeverity.critical,
      FindingSeverity.warning,
      FindingSeverity.info,
    ])
      for (final finding in findings)
        if (finding.severity == severity) finding,
  ];

  IntegrityReport copyWith({
    List<IntegrityFinding>? findings,
    int? shieldsSeenCount,
    int? missedBoundaries,
    DateTime? lastShieldSeenAt,
    DateTime? protectedSince,
    DateTime? lastExtensionRunAt,
  }) => IntegrityReport(
    state: state,
    intended: intended,
    observed: observed,
    evidence: evidence,
    findings: findings ?? this.findings,
    shieldsSeenCount: shieldsSeenCount ?? this.shieldsSeenCount,
    missedBoundaries: missedBoundaries ?? this.missedBoundaries,
    lastShieldSeenAt: lastShieldSeenAt ?? this.lastShieldSeenAt,
    protectedSince: protectedSince ?? this.protectedSince,
    lastExtensionRunAt: lastExtensionRunAt ?? this.lastExtensionRunAt,
  );
}

/// Turns observable facts into a state, the three levels above and a list of
/// findings, each with something to do about it. A pure function.
abstract final class IntegrityMonitor {
  static const Map<String, (String, FindingAction)> _authorizationFindings = {
    'notDetermined': (IntegrityCode.authorizationRequired, FindingAction.authorize),
    'denied': (IntegrityCode.authorizationRequired, FindingAction.authorize),
    'revoked': (IntegrityCode.authorizationRevoked, FindingAction.authorize),
    'restricted': (IntegrityCode.authorizationRestricted, FindingAction.openSettings),
    'unavailable': (IntegrityCode.authorizationUnavailable, FindingAction.noAction),
    'missingEntitlement': (IntegrityCode.entitlementMissing, FindingAction.noAction),
    'unsupportedEnvironment': (IntegrityCode.environmentUnsupported, FindingAction.noAction),
  };

  static const Set<String> _mismatchCodes = {
    IntegrityCode.shieldNotApplied,
    IntegrityCode.shieldUnexpected,
    IntegrityCode.legacyShield,
    IntegrityCode.monitoringMissing,
    IntegrityCode.monitoringFailed,
  };

  static IntegrityReport assess(IntegrityFacts facts) {
    final findings = <IntegrityFinding>[];
    void add(
      String code,
      FindingSeverity severity, [
      FindingAction action = FindingAction.noAction,
      int? slot,
    ]) {
      findings.add(IntegrityFinding(code: code, severity: severity, action: action, slot: slot));
    }

    final anyShield = facts.legacyShieldApplied || facts.slots.any((slot) => slot.shieldApplied);
    final approved = facts.authorization == 'approved';

    if (!facts.appGroupAvailable) {
      add(IntegrityCode.appGroupUnavailable, FindingSeverity.critical);
    }
    if (facts.isSimulator) {
      add(IntegrityCode.environmentSimulator, FindingSeverity.critical);
    }
    if (!approved) {
      final (code, action) =
          _authorizationFindings[facts.authorization] ??
          (IntegrityCode.authorizationUnavailable, FindingAction.noAction);
      add(code, FindingSeverity.critical, action);
    }

    if (facts.policy == 'corrupt') {
      add(IntegrityCode.policyCorrupt, FindingSeverity.critical, FindingAction.restore);
    } else if (facts.policy == 'missing' && anyShield) {
      add(IntegrityCode.policyMissing, FindingSeverity.critical, FindingAction.restore);
    } else if (facts.policy == 'recoveredFromBackup') {
      add(IntegrityCode.policyRecoveredFromBackup, FindingSeverity.info);
    }

    final readable = facts.policy == 'loaded' || facts.policy == 'recoveredFromBackup';
    // Stores and registrations are only worth judging where enforcement is
    // possible.
    final judged =
        facts.appGroupAvailable && !facts.isSimulator && readable && facts.activated && approved;

    if (readable && facts.activated) {
      for (final slot in facts.slots) {
        if (!slot.referenced) continue;
        if (slot.voided) {
          add(
            IntegrityCode.selectionVoided,
            FindingSeverity.critical,
            FindingAction.chooseApps,
            slot.slot,
          );
        } else if (slot.items == 0) {
          add(
            IntegrityCode.selectionEmpty,
            FindingSeverity.critical,
            FindingAction.chooseApps,
            slot.slot,
          );
        }
      }
    }

    if (judged) {
      for (final slot in facts.slots) {
        final intended = facts.intendedSlots.contains(slot.slot);
        if (intended && !slot.voided && slot.items > 0 && !slot.shieldApplied) {
          add(
            IntegrityCode.shieldNotApplied,
            FindingSeverity.critical,
            FindingAction.reconcile,
            slot.slot,
          );
        } else if (!intended && slot.shieldApplied) {
          add(
            IntegrityCode.shieldUnexpected,
            FindingSeverity.warning,
            FindingAction.reconcile,
            slot.slot,
          );
        }
      }
      if (facts.legacyShieldApplied) {
        add(IntegrityCode.legacyShield, FindingSeverity.warning, FindingAction.reconcile);
      }

      final planned = facts.monitoringPlanned.toSet();
      final registered = facts.monitoringRegistered.toSet();
      if (!registered.containsAll(planned)) {
        add(IntegrityCode.monitoringMissing, FindingSeverity.critical, FindingAction.reregister);
      } else if (facts.monitoringFailures > 0) {
        add(IntegrityCode.monitoringFailed, FindingSeverity.critical, FindingAction.reregister);
      } else if (!facts.monitoringUpToDate) {
        add(IntegrityCode.monitoringOutdated, FindingSeverity.warning, FindingAction.reregister);
      }
      if (!planned.containsAll(registered)) {
        add(IntegrityCode.monitoringStale, FindingSeverity.warning, FindingAction.reregister);
      }

      if (facts.missedBoundaries >= 3) {
        add(IntegrityCode.monitorNotRunning, FindingSeverity.warning, FindingAction.reregister);
      } else if (facts.missedBoundaries > 0) {
        add(IntegrityCode.monitorLate, FindingSeverity.info);
      }
      if (facts.pendingDue > 0) {
        add(IntegrityCode.pendingNotApplied, FindingSeverity.warning, FindingAction.reconcile);
      }
    }

    if (facts.clockSuspicious) add(IntegrityCode.clockSuspicious, FindingSeverity.info);
    if (facts.timeZoneGrace) add(IntegrityCode.timeZoneGrace, FindingSeverity.info);
    if (facts.recentExtensionErrors > 0) {
      add(
        IntegrityCode.extensionErrors,
        FindingSeverity.warning,
        FindingAction.exportDiagnostics,
      );
    }

    final critical = findings.any((finding) => finding.severity == FindingSeverity.critical);
    final intendedNow = judged && facts.intendedSlots.isNotEmpty;

    final IntegrityState state;
    if (!facts.appGroupAvailable ||
        facts.isSimulator ||
        facts.authorization == 'missingEntitlement' ||
        facts.authorization == 'unsupportedEnvironment') {
      state = IntegrityState.unavailable;
    } else if (facts.policy == 'corrupt' || (facts.policy == 'missing' && anyShield)) {
      state = IntegrityState.recoveryRequired;
    } else if (!facts.activated) {
      state = IntegrityState.notConfigured;
    } else if (!approved) {
      state = IntegrityState.awaitingAuthorization;
    } else if (critical) {
      state = IntegrityState.degraded;
    } else if (intendedNow) {
      state = IntegrityState.active;
    } else if (facts.nextStartKnown) {
      state = IntegrityState.scheduled;
    } else {
      state = IntegrityState.idle;
    }

    final ObservedState observed;
    if (!judged) {
      observed = ObservedState.unknown;
    } else if (findings.any((finding) => _mismatchCodes.contains(finding.code))) {
      observed = ObservedState.mismatch;
    } else {
      observed = ObservedState.match;
    }

    final seen = facts.secondsSinceShieldSeen;
    final window = facts.secondsSinceWindowStart;
    final EvidenceLevel evidence;
    if (!intendedNow) {
      evidence = EvidenceLevel.notApplicable;
    } else if (seen == null) {
      evidence = EvidenceLevel.never;
    } else if (window != null && seen <= window) {
      evidence = EvidenceLevel.seenThisWindow;
    } else {
      evidence = EvidenceLevel.seenEarlier;
    }

    return IntegrityReport(
      state: state,
      intended: intendedNow,
      observed: observed,
      evidence: evidence,
      findings: findings,
    );
  }
}
