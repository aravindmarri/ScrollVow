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
    var lastReconcileAt: Date?
    var lastTrigger: String?
    /// Shields are up only because of clock or time-zone caution.
    var conservativeHold: Bool
    /// Screen Time access has been approved at least once.
    var everAuthorized: Bool
    /// Whether access was approved the last time the app checked.
    var authorizationApproved: Bool
    /// iOS voids selection tokens when authorization is revoked.
    var selectionVoided: Bool
    var monitoring: MonitoringReport?
    /// Policy version the DeviceActivity registrations were built from.
    var registeredPolicyVersion: Int?
    var lastIssueCodes: [String]

    init() {
        activeKinds = []
        lastReconcileAt = nil
        lastTrigger = nil
        conservativeHold = false
        everAuthorized = false
        authorizationApproved = false
        selectionVoided = false
        monitoring = nil
        registeredPolicyVersion = nil
        lastIssueCodes = []
    }

    private enum CodingKeys: String, CodingKey {
        case activeKinds, lastReconcileAt, lastTrigger, conservativeHold, everAuthorized
        case authorizationApproved, selectionVoided, monitoring, registeredPolicyVersion, lastIssueCodes
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        activeKinds = try container.decodeIfPresent([ScheduleKind].self, forKey: .activeKinds) ?? []
        lastReconcileAt = try container.decodeIfPresent(Date.self, forKey: .lastReconcileAt)
        lastTrigger = try container.decodeIfPresent(String.self, forKey: .lastTrigger)
        conservativeHold = try container.decodeIfPresent(Bool.self, forKey: .conservativeHold) ?? false
        everAuthorized = try container.decodeIfPresent(Bool.self, forKey: .everAuthorized) ?? false
        authorizationApproved = try container.decodeIfPresent(Bool.self, forKey: .authorizationApproved) ?? false
        selectionVoided = try container.decodeIfPresent(Bool.self, forKey: .selectionVoided) ?? false
        monitoring = try container.decodeIfPresent(MonitoringReport.self, forKey: .monitoring)
        registeredPolicyVersion = try container.decodeIfPresent(Int.self, forKey: .registeredPolicyVersion)
        lastIssueCodes = try container.decodeIfPresent([String].self, forKey: .lastIssueCodes) ?? []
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
