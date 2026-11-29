import FamilyControls
import Foundation
import ManagedSettings

/// The real `ShieldApplying`: system-level shields through ManagedSettings.
///
/// Each protection source has its own *named* `ManagedSettingsStore`. iOS
/// computes the effective restrictions from all stores together, so a source
/// can only ever add shields; clearing the store of a source that has ended
/// cannot remove the shields another source still holds. Stores with the same
/// name are shared between the app and its extensions.
///
/// These are genuine Screen Time shields rendered by iOS. Nothing here draws an
/// overlay, and the shields persist when the app and its extensions are not
/// running.
final class ManagedSettingsShieldApplier: ShieldApplying {
    private let selectionStore: SelectionStore

    init(selectionStore: SelectionStore) {
        self.selectionStore = selectionStore
    }

    static func storeName(for kind: ScheduleKind) -> ManagedSettingsStore.Name {
        ManagedSettingsStore.Name("scrollvow." + kind.rawValue)
    }

    static let guardStoreName = ManagedSettingsStore.Name("scrollvow.guard")

    private func managedStore(for kind: ScheduleKind) -> ManagedSettingsStore {
        ManagedSettingsStore(named: ManagedSettingsShieldApplier.storeName(for: kind))
    }

    func applyShield(for kind: ScheduleKind) -> Bool {
        guard let selection = selectionStore.load(.current), !SelectionStore.isEmpty(selection) else {
            // Nothing to shield. Make sure a stale shield is not left behind.
            clearShield(for: kind)
            return false
        }

        let store = managedStore(for: kind)
        let applications = selection.applicationTokens
        let categories = selection.categoryTokens
        let webDomains = selection.webDomainTokens

        store.shield.applications = applications.isEmpty ? nil : applications
        store.shield.webDomains = webDomains.isEmpty ? nil : webDomains
        if categories.isEmpty {
            store.shield.applicationCategories = nil
            store.shield.webDomainCategories = nil
        } else {
            // Only the categories the user picked. `.all` is never used, so
            // nothing the user did not choose can be shielded.
            store.shield.applicationCategories = .specific(categories, except: Set())
            store.shield.webDomainCategories = .specific(categories, except: Set())
        }
        return true
    }

    func clearShield(for kind: ScheduleKind) {
        let store = managedStore(for: kind)
        store.shield.applications = nil
        store.shield.applicationCategories = nil
        store.shield.webDomains = nil
        store.shield.webDomainCategories = nil
    }

    func isShieldApplied(for kind: ScheduleKind) -> Bool {
        let shield = managedStore(for: kind).shield
        return shield.applications != nil
            || shield.applicationCategories != nil
            || shield.webDomains != nil
            || shield.webDomainCategories != nil
    }

    func setRemovalGuard(_ enabled: Bool) {
        let store = ManagedSettingsStore(named: ManagedSettingsShieldApplier.guardStoreName)
        store.application.denyAppRemoval = enabled ? true : nil
    }
}

/// Everything an enforcement process needs, wired to the App Group container.
/// Built by the app and by each extension that takes part in enforcement.
final class EnforcementContext {
    let directory: StateDirectory
    let policyStore: PolicyStore
    let selectionStore: SelectionStore
    let shields: ManagedSettingsShieldApplier
    let journal: EventJournal
    let log: DiagnosticsLog
    let clock: SystemClock
    let reconciler: ProtectionReconciler
    let lock: FileLock

    /// Returns `nil` when the App Group container is not available, which
    /// means the build is missing its App Group entitlement.
    static func make(process: String) -> EnforcementContext? {
        guard let directory = StateDirectory.appGroup() else { return nil }
        return EnforcementContext(directory: directory, process: process)
    }

    init(directory: StateDirectory, process: String) {
        self.directory = directory
        try? directory.prepare()
        policyStore = PolicyStore(directory: directory)
        selectionStore = SelectionStore(directory: directory)
        shields = ManagedSettingsShieldApplier(selectionStore: selectionStore)
        journal = EventJournal(url: directory.journalURL)
        log = DiagnosticsLog(directory: directory, process: process)
        clock = DeviceClock()
        lock = FileLock(url: directory.lockURL)
        reconciler = ProtectionReconciler(
            directory: directory,
            policyStore: policyStore,
            clock: clock,
            shields: shields,
            journal: journal,
            log: log
        )
    }
}
