import Foundation
import ManagedSettings

/// Handles the buttons on the shield.
///
/// There is exactly one button, "Go Back", and it has exactly one effect: it
/// closes the shielded app or page. No response this extension can return
/// lifts a shield - `ShieldActionResponse` offers `.close`, `.defer` and
/// `.none`, and none of them is an unlock. The only thing recorded is that the
/// button was tapped (a count, with no information about which app it was,
/// because iOS does not tell us).
///
/// The class name is referenced by NSExtensionPrincipalClass in Info.plist.
final class ShieldActionExtension: ShieldActionDelegate {
    override func handle(
        action: ShieldAction,
        for application: ApplicationToken,
        completionHandler: @escaping (ShieldActionResponse) -> Void
    ) {
        respond(to: action, completionHandler: completionHandler)
    }

    override func handle(
        action: ShieldAction,
        for webDomain: WebDomainToken,
        completionHandler: @escaping (ShieldActionResponse) -> Void
    ) {
        respond(to: action, completionHandler: completionHandler)
    }

    override func handle(
        action: ShieldAction,
        for category: ActivityCategoryToken,
        completionHandler: @escaping (ShieldActionResponse) -> Void
    ) {
        respond(to: action, completionHandler: completionHandler)
    }

    private func respond(
        to action: ShieldAction,
        completionHandler: @escaping (ShieldActionResponse) -> Void
    ) {
        switch action {
        case .primaryButtonPressed:
            ShieldActionExtension.recordDismissal()
            completionHandler(ShieldActionResponse.close)
        case .secondaryButtonPressed:
            // No secondary button is ever configured. If iOS reports one
            // anyway, leave the shield exactly where it is.
            completionHandler(ShieldActionResponse.none)
        @unknown default:
            completionHandler(ShieldActionResponse.close)
        }
    }

    private static func recordDismissal() {
        guard let directory = StateDirectory.appGroup() else { return }
        try? directory.prepare()
        FileLock(url: directory.lockURL).withLock {
            EventJournal(url: directory.journalURL)
                .append(ProtectionEvent(type: .shieldDismissed, at: Date()))
        }
    }
}
