import Foundation

/// What became of one request for the partner's approval.
enum PartnerApprovalResult: String, Codable, Sendable, CaseIterable {
    /// The PIN or code was right: the change was let through to its delay.
    case approved
    /// The PIN or code was wrong.
    case refused
    /// Too many wrong attempts: nothing was checked.
    case lockedOut
}

/// One entry in the approval history.
struct PartnerApproval: Codable, Equatable, Sendable {
    var at: Date
    var result: PartnerApprovalResult
    var method: PartnerMethod
    /// The kind of change it was for. `nil` for a selection change.
    var kind: PolicyOperation.Kind?
}

/// A bounded local record of every time the partner's approval was asked
/// for, so the partner can look back at what they agreed to, and at wrong
/// attempts made without them. It holds no PIN, code or secret.
struct PartnerApprovalLog: Codable, Equatable, Sendable {
    static let limit = 100

    /// Oldest first.
    private(set) var entries: [PartnerApproval]

    init(entries: [PartnerApproval] = []) {
        self.entries = entries
    }

    mutating func append(_ entry: PartnerApproval) {
        entries.append(entry)
        if entries.count > Self.limit {
            entries.removeFirst(entries.count - Self.limit)
        }
    }

    var newestFirst: [PartnerApproval] { entries.reversed() }

    static func result(of verification: PinVerification) -> PartnerApprovalResult? {
        switch verification {
        case .success: return .approved
        case .incorrect: return .refused
        case .lockedOut: return .lockedOut
        case .notSet, .storageFailure: return nil
        }
    }
}
