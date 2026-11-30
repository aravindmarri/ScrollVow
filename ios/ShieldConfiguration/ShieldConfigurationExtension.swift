import ManagedSettings
import ManagedSettingsUI
import UIKit

/// Supplies the appearance of the system shield iOS draws over a blocked app
/// or website.
///
/// What this screen deliberately does NOT have:
///  * no "Ignore Limit", "Snooze", "One more minute" or unlock button - a
///    `ShieldConfiguration` built without a secondary button shows only the
///    primary one;
///  * no live countdown - iOS does not refresh a shield while it is visible,
///    so the screen states the scheduled release time instead;
///  * no animation and no shaming language.
///
/// The class name is referenced by NSExtensionPrincipalClass in Info.plist.
final class ShieldConfigurationExtension: ShieldConfigurationDataSource {
    override func configuration(shielding application: Application) -> ShieldConfiguration {
        ShieldAppearance.configuration(for: .application)
    }

    override func configuration(
        shielding application: Application,
        in category: ActivityCategory
    ) -> ShieldConfiguration {
        ShieldAppearance.configuration(for: .application)
    }

    override func configuration(shielding webDomain: WebDomain) -> ShieldConfiguration {
        ShieldAppearance.configuration(for: .website)
    }

    override func configuration(
        shielding webDomain: WebDomain,
        in category: ActivityCategory
    ) -> ShieldConfiguration {
        ShieldAppearance.configuration(for: .website)
    }
}

enum ShieldAppearance {
    /// Brand copper (#C98B63). It has enough contrast against both the light
    /// and the dark system material to be used unchanged in either appearance.
    static let copper = UIColor(red: 201.0 / 255.0, green: 139.0 / 255.0, blue: 99.0 / 255.0, alpha: 1)
    /// Brand obsidian (#101114), used for the label on the copper button.
    static let obsidian = UIColor(red: 16.0 / 255.0, green: 17.0 / 255.0, blue: 20.0 / 255.0, alpha: 1)

    static func configuration(for subject: ShieldSubject) -> ShieldConfiguration {
        let copy = currentCopy(for: subject)
        // Text uses the system's semantic colours and the background uses an
        // adaptive system material, so the shield follows light and dark mode
        // without this extension having to know which one is active.
        return ShieldConfiguration(
            backgroundBlurStyle: .systemChromeMaterial,
            backgroundColor: nil,
            icon: lockIcon(),
            title: ShieldConfiguration.Label(text: copy.title, color: .label),
            subtitle: ShieldConfiguration.Label(text: copy.subtitle, color: .secondaryLabel),
            primaryButtonLabel: ShieldConfiguration.Label(text: copy.primaryButton, color: obsidian),
            primaryButtonBackgroundColor: copper,
            secondaryButtonLabel: nil
        )
    }

    /// Reads the shared policy and writes nothing. If anything is unreadable
    /// the copy falls back to wording that needs no schedule information.
    static func currentCopy(for subject: ShieldSubject) -> ShieldCopy {
        let directory = StateDirectory.appGroup()
        var policy: PolicyDocument?
        var messages: [String] = []
        if let directory {
            // iOS asking how to draw a shield is the only sign an app ever
            // gets that one is being shown. Note the time; nothing else, and
            // in particular nothing about which app it was.
            ShieldEvidence.recordShown(in: directory, at: Date())
            if case .loaded(let loaded, _) = PolicyStore(directory: directory).load() {
                policy = loaded
            }
            messages = StateFiles.load([String].self, from: directory.shieldMessagesURL) ?? []
        }
        return ShieldCopywriter.compose(
            subject: subject,
            policy: policy,
            instant: EvaluationInstant(date: Date(), timeZone: TimeZone.current),
            approvedMessages: messages
        )
    }

    static func lockIcon() -> UIImage? {
        let symbolConfiguration = UIImage.SymbolConfiguration(pointSize: 48, weight: .semibold)
        let image = UIImage(systemName: "lock.fill", withConfiguration: symbolConfiguration)?
            .withTintColor(copper, renderingMode: .alwaysOriginal)
        image?.accessibilityLabel = "Protected"
        return image
    }
}
