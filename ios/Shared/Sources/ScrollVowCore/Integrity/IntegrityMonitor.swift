import Foundation

// MARK: - Facts

/// Screen Time authorization, as far as the app could tell.
enum AuthorizationFact: String, Codable, Sendable {
    case approved
    case notDetermined
    case denied
    case revoked
    case restricted
    case unavailable
    case missingEntitlement
    case unsupportedEnvironment
}

/// How the policy file read.
enum PolicyFact: String, Codable, Sendable {
    case loaded
    case recoveredFromBackup
    case missing
    case corrupt
}

/// What can be observed about one blocked list.
struct SlotFact: Codable, Equatable, Sendable {
    var slot: Int
    /// A schedule that is switched on shields this list.
    var referenced: Bool
    /// Items in the stored selection. Zero when it is empty or unreadable.
    var items: Int
    /// iOS voided the tokens; the list has to be chosen again.
    var voided: Bool
    /// The store of this list reads back as shielding something.
    var shieldApplied: Bool
}

/// Everything the integrity monitor is told. Nothing in here is inferred: each
/// field is something the app read from a file, a store or a system API.
struct IntegrityFacts: Codable, Equatable, Sendable {
    var appGroupAvailable: Bool
    var isSimulator: Bool
    var authorization: AuthorizationFact
    var policy: PolicyFact
    var activated: Bool
    /// Blocked lists the plan says should be shielded now.
    var intendedSlots: [Int]
    /// The plan has protected time somewhere in the week.
    var nextStartKnown: Bool
    var slots: [SlotFact]
    /// A store written by a version that kept one store per kind is shielding.
    var legacyShieldApplied: Bool
    var monitoringPlanned: [String]
    var monitoringRegistered: [String]
    var monitoringFailures: Int
    /// The registrations were made from the current version of the policy.
    var monitoringUpToDate: Bool
    var clockSuspicious: Bool
    var timeZoneGrace: Bool
    var missedBoundaries: Int
    var recentExtensionErrors: Int
    /// Changes whose delay has run out but which are still waiting.
    var pendingDue: Int
    var secondsSinceShieldSeen: Int?
    var secondsSinceWindowStart: Int?
}

// MARK: - Report

/// The one-line answer to "what state is protection in?".
enum IntegrityState: String, Codable, CaseIterable, Sendable {
    /// Protected time is under way and nothing observable contradicts it.
    case active
    /// Protected time is coming.
    case scheduled
    /// Set up, with nothing on the timetable.
    case idle
    case notConfigured
    case awaitingAuthorization
    /// Set up, but something is stopping it from working fully.
    case degraded
    case recoveryRequired
    /// This build or this environment cannot enforce anything.
    case unavailable
}

/// Whether the things the app can read back match the plan.
enum ObservedState: String, Codable, Sendable {
    case match
    case mismatch
    case unknown
}

/// The only evidence of enforcement an app ever gets: iOS asked the shield
/// extension how to draw a shield.
enum EvidenceLevel: String, Codable, Sendable {
    case seenThisWindow
    case seenEarlier
    /// Not a fault. Nobody may have opened a blocked app yet.
    case never
    case notApplicable
}

enum FindingSeverity: String, Codable, Sendable {
    case info
    case warning
    case critical
}

/// What the user, or the app on the user's behalf, can do about a finding.
enum FindingAction: String, Codable, Sendable {
    case noAction = "none"
    case authorize
    case chooseApps
    case reregister
    case restore
    case reconcile
    case openSettings
    case exportDiagnostics
}

enum IntegrityCode: String, Codable, Sendable {
    case appGroupUnavailable = "app_group_unavailable"
    case environmentSimulator = "environment_simulator"
    case authorizationRequired = "authorization_required"
    case authorizationRevoked = "authorization_revoked"
    case authorizationRestricted = "authorization_restricted"
    case authorizationUnavailable = "authorization_unavailable"
    case entitlementMissing = "entitlement_missing"
    case environmentUnsupported = "environment_unsupported"
    case policyCorrupt = "policy_corrupt"
    case policyMissing = "policy_missing"
    case policyRecoveredFromBackup = "policy_recovered_from_backup"
    case selectionVoided = "selection_voided"
    case selectionEmpty = "selection_empty"
    case shieldNotApplied = "shield_not_applied"
    case shieldUnexpected = "shield_unexpected"
    case legacyShield = "legacy_shield"
    case monitoringMissing = "monitoring_missing"
    case monitoringFailed = "monitoring_failed"
    case monitoringOutdated = "monitoring_outdated"
    case monitoringStale = "monitoring_stale"
    case monitorNotRunning = "monitor_not_running"
    case monitorLate = "monitor_late"
    case pendingNotApplied = "pending_not_applied"
    case clockSuspicious = "clock_suspicious"
    case timeZoneGrace = "time_zone_grace"
    case extensionErrors = "extension_errors"
}

struct IntegrityFinding: Codable, Equatable, Sendable {
    var code: IntegrityCode
    var severity: FindingSeverity
    var action: FindingAction
    /// The blocked list the finding is about, when it is about one.
    var slot: Int?
}

/// Protection health, with three kinds of knowledge kept apart.
///
///  * `intended`: the plan says something should be shielded now.
///  * `observed`: the app read back its own stores and registrations, and
///    they match the plan or they do not. This shows that the request to
///    shield was recorded. It does not show that iOS is shielding.
///  * `evidence`: iOS asked the shield extension to draw a shield. This is
///    the only sign of enforcement an app can have, and it is absent whenever
///    nobody has opened a blocked app.
///
/// The interface must never turn the first two into a claim about the third.
struct IntegrityReport: Codable, Equatable, Sendable {
    var state: IntegrityState
    var intended: Bool
    var observed: ObservedState
    var evidence: EvidenceLevel
    var findings: [IntegrityFinding]
}

// MARK: - Monitor

/// Turns observable facts into a state, the three levels above and a list of
/// findings, each with something to do about it.
///
/// A pure function: no clock, no file, no system service. The Dart layer has
/// the same function for its simulated engine, and both replay
/// `test_vectors/integrity_cases.json`.
enum IntegrityMonitor {
    static func assess(_ facts: IntegrityFacts) -> IntegrityReport {
        var findings: [IntegrityFinding] = []
        func add(_ code: IntegrityCode, _ severity: FindingSeverity, _ action: FindingAction = .noAction, slot: Int? = nil) {
            findings.append(IntegrityFinding(code: code, severity: severity, action: action, slot: slot))
        }

        let anyShield = facts.legacyShieldApplied || facts.slots.contains { $0.shieldApplied }
        let approved = facts.authorization == .approved

        if !facts.appGroupAvailable {
            add(.appGroupUnavailable, .critical)
        }
        if facts.isSimulator {
            add(.environmentSimulator, .critical)
        }
        switch facts.authorization {
        case .approved:
            break
        case .notDetermined, .denied:
            add(.authorizationRequired, .critical, .authorize)
        case .revoked:
            add(.authorizationRevoked, .critical, .authorize)
        case .restricted:
            add(.authorizationRestricted, .critical, .openSettings)
        case .unavailable:
            add(.authorizationUnavailable, .critical)
        case .missingEntitlement:
            add(.entitlementMissing, .critical)
        case .unsupportedEnvironment:
            add(.environmentUnsupported, .critical)
        }

        switch facts.policy {
        case .corrupt:
            add(.policyCorrupt, .critical, .restore)
        case .missing:
            if anyShield {
                add(.policyMissing, .critical, .restore)
            }
        case .recoveredFromBackup:
            add(.policyRecoveredFromBackup, .info)
        case .loaded:
            break
        }

        let readable = facts.policy == .loaded || facts.policy == .recoveredFromBackup
        // Stores and registrations are only worth judging where enforcement
        // is possible.
        let judged = facts.appGroupAvailable && !facts.isSimulator && readable && facts.activated && approved

        if readable && facts.activated {
            for slot in facts.slots where slot.referenced {
                if slot.voided {
                    add(.selectionVoided, .critical, .chooseApps, slot: slot.slot)
                } else if slot.items == 0 {
                    add(.selectionEmpty, .critical, .chooseApps, slot: slot.slot)
                }
            }
        }

        if judged {
            for slot in facts.slots {
                let intended = facts.intendedSlots.contains(slot.slot)
                if intended && !slot.voided && slot.items > 0 && !slot.shieldApplied {
                    add(.shieldNotApplied, .critical, .reconcile, slot: slot.slot)
                } else if !intended && slot.shieldApplied {
                    add(.shieldUnexpected, .warning, .reconcile, slot: slot.slot)
                }
            }
            if facts.legacyShieldApplied {
                add(.legacyShield, .warning, .reconcile)
            }

            let planned = Set(facts.monitoringPlanned)
            let registered = Set(facts.monitoringRegistered)
            if !planned.isSubset(of: registered) {
                add(.monitoringMissing, .critical, .reregister)
            } else if facts.monitoringFailures > 0 {
                add(.monitoringFailed, .critical, .reregister)
            } else if !facts.monitoringUpToDate {
                add(.monitoringOutdated, .warning, .reregister)
            }
            if !registered.isSubset(of: planned) {
                add(.monitoringStale, .warning, .reregister)
            }

            if facts.missedBoundaries >= 3 {
                add(.monitorNotRunning, .warning, .reregister)
            } else if facts.missedBoundaries > 0 {
                add(.monitorLate, .info)
            }
            if facts.pendingDue > 0 {
                add(.pendingNotApplied, .warning, .reconcile)
            }
        }

        if facts.clockSuspicious {
            add(.clockSuspicious, .info)
        }
        if facts.timeZoneGrace {
            add(.timeZoneGrace, .info)
        }
        if facts.recentExtensionErrors > 0 {
            add(.extensionErrors, .warning, .exportDiagnostics)
        }

        let critical = findings.contains { $0.severity == .critical }
        let intendedNow = judged && !facts.intendedSlots.isEmpty

        let state: IntegrityState
        if !facts.appGroupAvailable
            || facts.isSimulator
            || facts.authorization == .missingEntitlement
            || facts.authorization == .unsupportedEnvironment {
            state = .unavailable
        } else if facts.policy == .corrupt || (facts.policy == .missing && anyShield) {
            state = .recoveryRequired
        } else if !facts.activated {
            state = .notConfigured
        } else if !approved {
            state = .awaitingAuthorization
        } else if critical {
            state = .degraded
        } else if intendedNow {
            state = .active
        } else if facts.nextStartKnown {
            state = .scheduled
        } else {
            state = .idle
        }

        let mismatchCodes: Set<IntegrityCode> = [
            .shieldNotApplied, .shieldUnexpected, .legacyShield, .monitoringMissing, .monitoringFailed,
        ]
        let observed: ObservedState
        if !judged {
            observed = .unknown
        } else if findings.contains(where: { mismatchCodes.contains($0.code) }) {
            observed = .mismatch
        } else {
            observed = .match
        }

        let evidence: EvidenceLevel
        if !intendedNow {
            evidence = .notApplicable
        } else if let seen = facts.secondsSinceShieldSeen {
            if let window = facts.secondsSinceWindowStart, seen <= window {
                evidence = .seenThisWindow
            } else {
                evidence = .seenEarlier
            }
        } else {
            evidence = .never
        }

        return IntegrityReport(
            state: state,
            intended: intendedNow,
            observed: observed,
            evidence: evidence,
            findings: findings
        )
    }
}

// MARK: - Gathering the facts

extension IntegrityFacts {
    /// An extension error older than this is no longer reported.
    static let extensionErrorWindow: TimeInterval = 24 * 60 * 60

    /// Assembles the facts from what a reconciliation just found, plus the few
    /// things only the app target can ask iOS.
    ///
    /// - Parameters:
    ///   - storedItems: number of items in the stored selection of a slot;
    ///     zero when there is none or it cannot be read.
    ///   - registeredActivities: names DeviceActivity reports as monitored.
    ///   - pendingDue: pending changes that are due and still not applied.
    static func gather(
        outcome: ReconcileOutcome,
        runtime: RuntimeState,
        evidence: ShieldEvidence?,
        shields: ShieldApplying,
        storedItems: (Int) -> Int,
        authorization: AuthorizationFact,
        isSimulator: Bool,
        registeredActivities: Set<String>,
        pendingDue: Int,
        now: Date
    ) -> IntegrityFacts {
        let policy = outcome.policy
        let policyFact: PolicyFact
        if outcome.issues.contains(.policyCorrupt) {
            policyFact = .corrupt
        } else if outcome.issues.contains(.policyMissing) {
            policyFact = .missing
        } else if outcome.issues.contains(.policyRecoveredFromBackup) {
            policyFact = .recoveredFromBackup
        } else {
            policyFact = .loaded
        }

        // A list a budget watches is in use too: emptied or voided, the
        // budget can never be reached.
        let inUse = (policy?.slotsInUse ?? []).union(policy?.budgets.map(\.slot) ?? [])
        let voided = Set(runtime.voidedSlots)
        var slots: [SlotFact] = []
        for slot in SelectionList.allSlots {
            let shielded = shields.isShieldApplied(forSlot: slot)
            let exists = slot == SelectionList.mainSlot || (policy?.hasList(inSlot: slot) ?? false)
            // A slot with no list is still reported when its store is
            // shielding: that is a store somebody forgot.
            guard exists || shielded else { continue }
            slots.append(
                SlotFact(
                    slot: slot,
                    referenced: inUse.contains(slot),
                    items: storedItems(slot),
                    voided: voided.contains(slot),
                    shieldApplied: shielded
                )
            )
        }

        let activated = policy?.isActivated ?? false
        let planned = policy.map { activated ? ActivityPlanner.activityNames(for: $0) : [] } ?? []
        let upToDate = planned.isEmpty || runtime.registeredPolicyVersion == policy?.version

        var recentErrors = 0
        if let errorAt = runtime.lastExtensionErrorAt, now.timeIntervalSince(errorAt) < extensionErrorWindow {
            recentErrors = 1
        }

        var sinceWindow: Int?
        if !outcome.appliedSlots.isEmpty, let since = runtime.protectedSince {
            sinceWindow = max(0, Int(now.timeIntervalSince(since)))
        }

        return IntegrityFacts(
            appGroupAvailable: true,
            isSimulator: isSimulator,
            authorization: authorization,
            policy: policyFact,
            activated: activated,
            intendedSlots: outcome.intendedSlots.sorted(),
            // From the calendar evaluation, so that a vow that has finished
            // no longer counts as something coming.
            nextStartKnown: outcome.primaryEvaluation.isActive || outcome.primaryEvaluation.nextStartAt != nil,
            slots: slots,
            legacyShieldApplied: shields.isLegacyShieldApplied(),
            monitoringPlanned: planned,
            monitoringRegistered: registeredActivities.sorted(),
            monitoringFailures: runtime.monitoring?.failures.count ?? 0,
            monitoringUpToDate: upToDate,
            clockSuspicious: outcome.issues.contains(.clockSuspicious),
            timeZoneGrace: outcome.issues.contains(.timeZoneGrace),
            missedBoundaries: runtime.missedBoundaries,
            recentExtensionErrors: recentErrors,
            pendingDue: pendingDue,
            secondsSinceShieldSeen: evidence?.lastShownAt.map { max(0, Int(now.timeIntervalSince($0))) },
            secondsSinceWindowStart: sinceWindow
        )
    }

    /// The facts when the App Group container cannot be reached at all.
    static func withoutSharedStorage(authorization: AuthorizationFact, isSimulator: Bool) -> IntegrityFacts {
        IntegrityFacts(
            appGroupAvailable: false,
            isSimulator: isSimulator,
            authorization: authorization,
            policy: .missing,
            activated: false,
            intendedSlots: [],
            nextStartKnown: false,
            slots: [],
            legacyShieldApplied: false,
            monitoringPlanned: [],
            monitoringRegistered: [],
            monitoringFailures: 0,
            monitoringUpToDate: true,
            clockSuspicious: false,
            timeZoneGrace: false,
            missedBoundaries: 0,
            recentExtensionErrors: 0,
            pendingDue: 0,
            secondsSinceShieldSeen: nil,
            secondsSinceWindowStart: nil
        )
    }
}
