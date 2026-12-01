import FamilyControls
import Foundation
import ManagedSettings

/// The real `ShieldApplying`: system-level shields through ManagedSettings.
///
/// Each blocked list has its own *named* `ManagedSettingsStore`. iOS computes
/// the effective restrictions from all stores together, so a list can only
/// ever add shields; clearing the store of a list that is no longer needed
/// cannot remove the shields another list still holds. Stores with the same
/// name are shared between the app and its extensions.
///
/// Store names come from a fixed set of slots. Before iOS 26.5 there is no
/// way to ask iOS which stores an app has configured, so a store with a name
/// nobody remembers could shield for ever. With a fixed set the reconciler
/// visits every one of them, every time.
///
/// These are genuine Screen Time shields rendered by iOS. Nothing here draws an
/// overlay, and the shields persist when the app and its extensions are not
/// running.
final class ManagedSettingsShieldApplier: ShieldApplying {
    private let selectionStore: SelectionStore

    init(selectionStore: SelectionStore) {
        self.selectionStore = selectionStore
    }

    static func storeName(forSlot slot: Int) -> ManagedSettingsStore.Name {
        ManagedSettingsStore.Name("scrollvow.list.\(slot)")
    }

    /// Names used when there was one store per kind of schedule. They are
    /// never written any more, only cleared.
    static var legacyStoreNames: [ManagedSettingsStore.Name] {
        ScheduleKind.allCases.map { ManagedSettingsStore.Name("scrollvow." + $0.rawValue) }
    }

    static let guardStoreName = ManagedSettingsStore.Name("scrollvow.guard")

    private func managedStore(forSlot slot: Int) -> ManagedSettingsStore {
        ManagedSettingsStore(named: ManagedSettingsShieldApplier.storeName(forSlot: slot))
    }

    private static func isShielding(_ store: ManagedSettingsStore) -> Bool {
        let shield = store.shield
        return shield.applications != nil
            || shield.applicationCategories != nil
            || shield.webDomains != nil
            || shield.webDomainCategories != nil
    }

    private static func clear(_ store: ManagedSettingsStore) {
        store.shield.applications = nil
        store.shield.applicationCategories = nil
        store.shield.webDomains = nil
        store.shield.webDomainCategories = nil
    }

    func applyShield(forSlot slot: Int) -> Bool {
        guard let selection = selectionStore.load(slot: slot), !SelectionStore.isEmpty(selection) else {
            // Nothing to shield. Make sure a stale shield is not left behind.
            clearShield(forSlot: slot)
            return false
        }

        let store = managedStore(forSlot: slot)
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

    func clearShield(forSlot slot: Int) {
        ManagedSettingsShieldApplier.clear(managedStore(forSlot: slot))
    }

    func isShieldApplied(forSlot slot: Int) -> Bool {
        ManagedSettingsShieldApplier.isShielding(managedStore(forSlot: slot))
    }

    func clearLegacyShields() {
        for name in ManagedSettingsShieldApplier.legacyStoreNames {
            ManagedSettingsShieldApplier.clear(ManagedSettingsStore(named: name))
        }
    }

    func isLegacyShieldApplied() -> Bool {
        ManagedSettingsShieldApplier.legacyStoreNames.contains { name in
            ManagedSettingsShieldApplier.isShielding(ManagedSettingsStore(named: name))
        }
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
