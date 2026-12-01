import Foundation

// MARK: - Monitoring

struct MonitoringFailure: Codable, Equatable, Sendable {
    var activityName: String
    var code: String
    var message: String
}

/// The outcome of registering schedules with DeviceActivity.
struct MonitoringReport: Codable, Equatable, Sendable {
    var requested: Int
    var registered: Int
    var failures: [MonitoringFailure]
    var at: Date

    var isHealthy: Bool { failures.isEmpty && registered == requested }
}

// MARK: - Runtime state

/// Facts observed at run time, shared between the app and its extensions.
/// Unlike `PolicyDocument` this may be written by any process (under the
/// state lock), and losing it never weakens protection.
struct RuntimeState: Codable, Equatable, Sendable {
    /// Kinds whose shield is currently applied.
    var activeKinds: [ScheduleKind]
    /// Blocked lists whose store is currently shielding.
    var activeSlots: [Int]
    /// When the present uninterrupted stretch of protection began.
    var protectedSince: Date?
    var lastReconcileAt: Date?
    var lastTrigger: String?
    /// Shields are up only because of clock or time-zone caution.
    var conservativeHold: Bool
    /// Screen Time access has been approved at least once.
    var everAuthorized: Bool
    /// Whether access was approved the last time the app checked.
    var authorizationApproved: Bool
    /// Lists whose tokens iOS voided when authorization was revoked. Each has
    /// to be chosen again before it can shield anything.
    var voidedSlots: [Int]
    var monitoring: MonitoringReport?
    /// Policy version the DeviceActivity registrations were built from.
    var registeredPolicyVersion: Int?
    var lastIssueCodes: [String]
    /// When the monitor extension last reconciled.
    var lastExtensionReconcileAt: Date?
    /// When the monitor extension last found the configuration unreadable.
    var lastExtensionErrorAt: Date?
    /// Schedule boundaries in a row that passed without the monitor extension
    /// being seen to run. See `BoundaryAudit`.
    var missedBoundaries: Int
    /// Daily budgets iOS has reported as reached, by list and calendar day.
    /// Written by the monitor extension; only the last few days are kept.
    var budgetsReached: [BudgetReach] = []
    /// What the budget activity was last registered with: each budget's list,
    /// minutes and selection fingerprint. Re-registering restarts iOS's count
    /// on systems before iOS 17.4, so it is done only when this changes.
    var registeredBudgetSignature: String?

    init() {
        activeKinds = []
        activeSlots = []
        protectedSince = nil
        lastReconcileAt = nil
        lastTrigger = nil
        conservativeHold = false
        everAuthorized = false
        authorizationApproved = false
        voidedSlots = []
        monitoring = nil
        registeredPolicyVersion = nil
        lastIssueCodes = []
        lastExtensionReconcileAt = nil
        lastExtensionErrorAt = nil
        missedBoundaries = 0
    }

    /// True when any list has to be chosen again.
    var selectionVoided: Bool { !voidedSlots.isEmpty }

    private enum CodingKeys: String, CodingKey {
        case activeKinds, activeSlots, protectedSince, lastReconcileAt, lastTrigger, conservativeHold
        case everAuthorized, authorizationApproved, voidedSlots, monitoring, registeredPolicyVersion
        case lastIssueCodes, lastExtensionReconcileAt, lastExtensionErrorAt, missedBoundaries
        case budgetsReached, registeredBudgetSignature
    }

    /// Written by versions that had a single blocked list.
    private enum LegacyKeys: String, CodingKey {
        case selectionVoided
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        activeKinds = try container.decodeIfPresent([ScheduleKind].self, forKey: .activeKinds) ?? []
        activeSlots = try container.decodeIfPresent([Int].self, forKey: .activeSlots) ?? []
        protectedSince = try container.decodeIfPresent(Date.self, forKey: .protectedSince)
        lastReconcileAt = try container.decodeIfPresent(Date.self, forKey: .lastReconcileAt)
        lastTrigger = try container.decodeIfPresent(String.self, forKey: .lastTrigger)
        conservativeHold = try container.decodeIfPresent(Bool.self, forKey: .conservativeHold) ?? false
        everAuthorized = try container.decodeIfPresent(Bool.self, forKey: .everAuthorized) ?? false
        authorizationApproved = try container.decodeIfPresent(Bool.self, forKey: .authorizationApproved) ?? false
        monitoring = try container.decodeIfPresent(MonitoringReport.self, forKey: .monitoring)
        registeredPolicyVersion = try container.decodeIfPresent(Int.self, forKey: .registeredPolicyVersion)
        lastIssueCodes = try container.decodeIfPresent([String].self, forKey: .lastIssueCodes) ?? []
        lastExtensionReconcileAt = try container.decodeIfPresent(Date.self, forKey: .lastExtensionReconcileAt)
        lastExtensionErrorAt = try container.decodeIfPresent(Date.self, forKey: .lastExtensionErrorAt)
        missedBoundaries = try container.decodeIfPresent(Int.self, forKey: .missedBoundaries) ?? 0
        budgetsReached = try container.decodeIfPresent([BudgetReach].self, forKey: .budgetsReached) ?? []
        registeredBudgetSignature = try container.decodeIfPresent(String.self, forKey: .registeredBudgetSignature)

        if let slots = try container.decodeIfPresent([Int].self, forKey: .voidedSlots) {
            voidedSlots = slots
        } else {
            let legacy = try decoder.container(keyedBy: LegacyKeys.self)
            let wasVoided = try legacy.decodeIfPresent(Bool.self, forKey: .selectionVoided) ?? false
            voidedSlots = wasVoided ? [SelectionList.mainSlot] : []
        }
    }
}

/// What the shield extension has seen.
///
/// iOS does not tell an app that a shield is up. It does ask the shield
/// configuration extension how to draw one, and that request is the only
/// evidence the app ever gets that a shield was really shown. Its absence
/// proves nothing: nobody may have opened a blocked app, and iOS may reuse a
/// configuration it already has.
struct ShieldEvidence: Codable, Equatable, Sendable {
    var lastShownAt: Date?
    var shownCount: Int

    init(lastShownAt: Date? = nil, shownCount: Int = 0) {
        self.lastShownAt = lastShownAt
        self.shownCount = shownCount
    }

    /// Records one request to draw a shield. Called by the shield
    /// configuration extension; it must stay cheap and must never fail loudly.
    static func recordShown(in directory: StateDirectory, at date: Date) {
        try? directory.prepare()
        FileLock(url: directory.lockURL).withLock {
            var evidence = StateFiles.load(ShieldEvidence.self, from: directory.evidenceURL) ?? ShieldEvidence()
            evidence.lastShownAt = date
            evidence.shownCount += 1
            StateFiles.save(evidence, to: directory.evidenceURL)
        }
    }
}

/// User preferences that native code needs outside the Flutter runtime.
struct NativeSettings: Codable, Equatable, Sendable {
    var aiEnabled: Bool
    var reminderMinutes: Int

    init() {
        aiEnabled = false
        reminderMinutes = 0
    }

    private enum CodingKeys: String, CodingKey {
        case aiEnabled, reminderMinutes
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        aiEnabled = try container.decodeIfPresent(Bool.self, forKey: .aiEnabled) ?? false
        reminderMinutes = try container.decodeIfPresent(Int.self, forKey: .reminderMinutes) ?? 0
    }
}

// MARK: - Event journal

enum ProtectionEventType: String, Codable, Sendable {
    case sessionStarted
    case sessionEnded
    case shieldDismissed
    case authorizationLost
    case authorizationRestored
    case policyChanged
    case pendingApplied
    case clockSuspicious
    case configurationError
    case monitoringFailed
}

/// Something the engine observed. These are the only source of "actual"
/// history the app has; nothing here is inferred or estimated.
struct ProtectionEvent: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var at: Date
    var type: ProtectionEventType
    var kind: ScheduleKind?
    var detail: String?

    init(type: ProtectionEventType, at: Date, kind: ScheduleKind? = nil, detail: String? = nil, id: String = UUID().uuidString) {
        self.id = id
        self.at = at
        self.type = type
        self.kind = kind
        self.detail = detail
    }
}

/// Append-only, bounded journal of observed events (JSON lines).
///
/// The Flutter app imports the events into its own database and then
/// acknowledges them, at which point they are removed here. Callers that
/// append from more than one process hold the state `FileLock`.
final class EventJournal {
    static let maxBytes = 300 * 1024
    static let maxEntriesAfterCompaction = 1000

    private let url: URL

    init(url: URL) {
        self.url = url
    }

    func append(_ event: ProtectionEvent) {
        guard var line = try? SVCoding.encoder().encode(event) else { return }
        line.append(0x0A)

        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: url.path), let handle = try? FileHandle(forWritingTo: url) {
            let endOffset = (try? handle.seekToEnd()) ?? 0
            try? handle.write(contentsOf: line)
            try? handle.close()
            if endOffset > UInt64(EventJournal.maxBytes) {
                compact()
            }
        } else {
            try? line.write(to: url, options: StateDirectory.writeOptions)
        }
    }

    func readAll() -> [ProtectionEvent] {
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) else {
            return []
        }
        let decoder = SVCoding.decoder()
        return text.split(separator: "\n").compactMap { line in
            guard let lineData = line.data(using: .utf8) else { return nil }
            return try? decoder.decode(ProtectionEvent.self, from: lineData)
        }
    }

    func remove(ids: Set<String>) {
        guard !ids.isEmpty else { return }
        rewrite(readAll().filter { !ids.contains($0.id) })
    }

    /// Drops the oldest entries. History that was never imported is lost, but
    /// the journal can never grow without bound.
    private func compact() {
        let events = readAll()
        guard events.count > EventJournal.maxEntriesAfterCompaction else { return }
        rewrite(Array(events.suffix(EventJournal.maxEntriesAfterCompaction)))
    }

    private func rewrite(_ events: [ProtectionEvent]) {
        let encoder = SVCoding.encoder()
        var data = Data()
        for event in events {
            guard let line = try? encoder.encode(event) else { continue }
            data.append(line)
            data.append(0x0A)
        }
        try? data.write(to: url, options: StateDirectory.writeOptions)
    }
}
