import Foundation

/// What happened to a change to the policy.
enum ChangeEvent: String, Codable, Sendable, CaseIterable {
    /// Requested and applied at once: it kept or added protection, or nothing
    /// required it to wait.
    case applied
    /// Requested and waiting for its delay.
    case scheduled
    /// A waiting change was cancelled. Protection stayed as it was.
    case cancelled
    /// A waiting change was applied once its delay had passed.
    case appliedAfterWait
    /// A waiting change could no longer be applied, for example because what
    /// it changed had been deleted. Nothing changed.
    case dropped
    /// Protection was activated, or a configuration was restored.
    case activated
}

/// One entry in the change history.
struct ChangeRecord: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var at: Date
    var event: ChangeEvent
    /// The kind of operation. `nil` for activation, which is not one.
    var kind: PolicyOperation.Kind?
    /// Forgotten-PIN recovery rather than removing the PIN with it.
    var isPinRecovery: Bool
    /// The sentence shown for the change. It may name a schedule, a list or a
    /// vow, which is why the history never leaves the device and never goes
    /// into the diagnostics file.
    var summary: String
    var reasons: [ReductionReason]
    /// How long the change had to wait, in seconds. Zero when it applied at
    /// once.
    var delaySeconds: Int
    /// What the change was about, as the pending-change target key, so a
    /// vow's page can show its own history. `nil` for activation.
    var targetKey: String?
}

/// A local, bounded record of the changes made to the policy: what was asked
/// for, what waited, what was cancelled and what was applied.
///
/// It is written by the app's engine and read by the Flutter side through the
/// bridge, which cannot write to it. It is a record for the user, not a
/// safeguard: deleting the app removes it, as it removes everything else.
struct ChangeHistory: Codable, Equatable, Sendable {
    /// The most entries kept. The oldest go first.
    static let limit = 200

    /// Oldest first.
    private(set) var records: [ChangeRecord]

    init(records: [ChangeRecord] = []) {
        self.records = records
    }

    mutating func append(_ record: ChangeRecord) {
        records.append(record)
        if records.count > Self.limit {
            records.removeFirst(records.count - Self.limit)
        }
    }

    /// Newest first, as the history is shown.
    var newestFirst: [ChangeRecord] {
        records.reversed()
    }
}

extension ChangeRecord {
    /// The record of a change that has just been requested.
    static func requested(
        _ operation: PolicyOperation,
        assessment: ChangeAssessment,
        in policy: PolicyDocument,
        at date: Date,
        makeIdentifier: () -> String = { UUID().uuidString }
    ) -> ChangeRecord {
        ChangeRecord(
            id: makeIdentifier(),
            at: date,
            event: assessment.willBeDelayed ? .scheduled : .applied,
            kind: operation.kind,
            isPinRecovery: operation.isPinRecovery,
            summary: StrictModeEngine.summary(for: operation, in: policy),
            reasons: assessment.reasons,
            delaySeconds: Int(assessment.delaySeconds.rounded()),
            targetKey: StrictModeEngine.targetKey(for: operation)
        )
    }

    /// The record of what became of a waiting change.
    static func resolved(
        _ change: PendingChange,
        as event: ChangeEvent,
        at date: Date,
        makeIdentifier: () -> String = { UUID().uuidString }
    ) -> ChangeRecord {
        ChangeRecord(
            id: makeIdentifier(),
            at: date,
            event: event,
            kind: change.operation.kind,
            isPinRecovery: change.operation.isPinRecovery,
            summary: change.summary,
            reasons: change.reasons,
            delaySeconds: Int(change.requiredElapsedSeconds.rounded()),
            targetKey: change.targetKey
        )
    }
}
