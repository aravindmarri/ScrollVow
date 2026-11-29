import FamilyControls
import Foundation

/// Screen Time authorization for an individual (the device owner), through
/// Apple's FamilyControls framework.
///
/// ScrollVow only ever asks for `.individual` authorization. It never requests
/// child authorization and never claims to be a parent or guardian.
@MainActor
final class AuthorizationService {
    enum State: Equatable {
        case notDetermined
        case approved
        case denied
        case revoked
        case restricted
        case unavailable
        case missingEntitlement
        case unsupportedEnvironment
    }

    struct Status: Equatable {
        var state: State
        var detail: String?
        var canRequest: Bool

        var isApproved: Bool { state == .approved }

        static let approved = Status(state: .approved, detail: nil, canRequest: false)
    }

    private let center = AuthorizationCenter.shared
    private var lastFailure: Status?
    private var didAttemptSilentRefresh = false

    static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }

    /// `approvedWithDataAccess` (iOS 26.4+) grants everything `approved` does.
    /// It is matched by name so this file compiles against older SDKs too.
    static func isApproved(_ status: AuthorizationStatus) -> Bool {
        switch status {
        case .approved:
            return true
        case .denied, .notDetermined:
            return false
        default:
            return String(describing: status).lowercased().contains("approved")
        }
    }

    private var isSystemApproved: Bool {
        AuthorizationService.isApproved(center.authorizationStatus)
    }

    /// The current status, without ever showing a prompt the user did not
    /// cause - with one documented exception.
    ///
    /// `AuthorizationCenter.authorizationStatus` starts at `.notDetermined` in
    /// every new process and, per Apple's documentation, is only set after a
    /// call to `requestAuthorization(for:)`. That call does not prompt while
    /// access is still granted. So when access was approved in an earlier run,
    /// this asks once per launch to learn the real status. If the user has
    /// revoked access in Settings in the meantime, iOS will show its
    /// authorization alert at that point; declining it reports `.revoked`.
    func currentStatus(previouslyApproved: Bool) async -> Status {
        if isSystemApproved {
            lastFailure = nil
            return .approved
        }

        if previouslyApproved && !didAttemptSilentRefresh {
            didAttemptSilentRefresh = true
            // Give the system a moment to publish the persisted status.
            for _ in 0..<5 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                if isSystemApproved {
                    return .approved
                }
            }
            do {
                try await center.requestAuthorization(for: .individual)
            } catch {
                lastFailure = AuthorizationService.status(for: error)
            }
            if isSystemApproved {
                lastFailure = nil
                return .approved
            }
        }

        if previouslyApproved {
            let detail = lastFailure?.detail
                ?? "Screen Time access was turned off for ScrollVow. Nothing is being blocked until you allow it again."
            return Status(state: .revoked, detail: detail, canRequest: true)
        }
        if let lastFailure {
            return lastFailure
        }
        if AuthorizationService.isSimulator {
            return Status(
                state: .unsupportedEnvironment,
                detail: "The iOS Simulator cannot enforce Screen Time shields. Use a physical iPhone.",
                canRequest: true
            )
        }
        switch center.authorizationStatus {
        case .denied:
            return Status(state: .denied, detail: "Screen Time access was declined.", canRequest: true)
        default:
            return Status(state: .notDetermined, detail: nil, canRequest: true)
        }
    }

    /// Asks the user for Screen Time access. Only called from a user action.
    func request(previouslyApproved: Bool) async -> Status {
        do {
            try await center.requestAuthorization(for: .individual)
            lastFailure = nil
        } catch {
            lastFailure = AuthorizationService.status(for: error)
        }
        if isSystemApproved {
            lastFailure = nil
            return .approved
        }
        if let lastFailure {
            return lastFailure
        }
        return await currentStatus(previouslyApproved: previouslyApproved)
    }

    /// Maps system errors onto states the UI can explain honestly.
    static func status(for error: Error) -> Status {
        if let familyError = error as? FamilyControlsError {
            switch familyError {
            case .authorizationCanceled:
                return Status(state: .denied, detail: "The request was cancelled.", canRequest: true)
            case .restricted:
                return Status(
                    state: .restricted,
                    detail: "Screen Time is restricted on this device, for example by a parent or an organisation.",
                    canRequest: false
                )
            case .authorizationConflict:
                return Status(
                    state: .unavailable,
                    detail: "Another app or a family organiser already manages Screen Time on this device.",
                    canRequest: false
                )
            case .invalidAccountType:
                return Status(
                    state: .unavailable,
                    detail: "This Apple Account cannot authorise Screen Time for itself.",
                    canRequest: false
                )
            case .authenticationMethodUnavailable:
                return Status(
                    state: .unavailable,
                    detail: "Set a device passcode, Face ID or Touch ID, then try again.",
                    canRequest: true
                )
            case .networkError:
                return Status(
                    state: .unavailable,
                    detail: "iOS needs a network connection to grant Screen Time access for the first time.",
                    canRequest: true
                )
            case .unavailable:
                return Status(
                    state: .unavailable,
                    detail: "Screen Time access is not available on this device right now.",
                    canRequest: true
                )
            default:
                return Status(
                    state: .unavailable,
                    detail: "Screen Time access could not be granted (\(String(describing: familyError))).",
                    canRequest: true
                )
            }
        }

        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && nsError.code == 4099 {
            // The connection to the Family Controls agent was refused by the
            // sandbox, which is what a build without the entitlement looks like.
            return Status(
                state: .missingEntitlement,
                detail: "This build was signed without the Family Controls entitlement, so iOS will not let it use Screen Time.",
                canRequest: false
            )
        }
        if isSimulator {
            return Status(
                state: .unsupportedEnvironment,
                detail: "The iOS Simulator cannot enforce Screen Time shields. Use a physical iPhone.",
                canRequest: true
            )
        }
        return Status(
            state: .unavailable,
            detail: "Screen Time access could not be granted (\(nsError.domain) \(nsError.code)).",
            canRequest: true
        )
    }
}
