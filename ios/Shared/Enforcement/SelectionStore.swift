import FamilyControls
import Foundation
import ManagedSettings

/// Persistence for the user's `FamilyActivitySelection`.
///
/// The tokens inside a selection are opaque: iOS never tells us which apps or
/// sites they stand for. They are stored with Apple's own `Codable` conformance
/// in the App Group container, never interpreted, never logged, and never sent
/// across the Flutter bridge. Everything outside this file sees counts only.
final class SelectionStore {
    enum Slot {
        /// The selection that is enforced.
        case current
        /// A reduced selection waiting for its strict-mode cooldown.
        case pending
        /// A reduced selection waiting for the accountability PIN.
        case draft
    }

    private let directory: StateDirectory

    init(directory: StateDirectory) {
        self.directory = directory
    }

    private func url(for slot: Slot) -> URL {
        switch slot {
        case .current: return directory.selectionURL
        case .pending: return directory.pendingSelectionURL
        case .draft: return directory.draftSelectionURL
        }
    }

    func load(_ slot: Slot) -> FamilyActivitySelection? {
        guard let data = try? Data(contentsOf: url(for: slot)) else { return nil }
        return try? PropertyListDecoder().decode(FamilyActivitySelection.self, from: data)
    }

    func save(_ selection: FamilyActivitySelection, to slot: Slot) throws {
        try directory.prepare()
        let data = try PropertyListEncoder().encode(selection)
        try data.write(to: url(for: slot), options: StateDirectory.writeOptions)
    }

    func remove(_ slot: Slot) {
        try? FileManager.default.removeItem(at: url(for: slot))
    }

    func exists(_ slot: Slot) -> Bool {
        FileManager.default.fileExists(atPath: url(for: slot).path)
    }

    /// Makes the selection in `slot` the enforced one.
    @discardableResult
    func promote(_ slot: Slot) -> Bool {
        guard let selection = load(slot) else { return false }
        do {
            try save(selection, to: .current)
            remove(slot)
            return true
        } catch {
            return false
        }
    }

    func currentCounts() -> SelectionCounts {
        load(.current).map(SelectionStore.counts) ?? .empty
    }

    // MARK: Set algebra on opaque tokens

    static func counts(_ selection: FamilyActivitySelection) -> SelectionCounts {
        SelectionCounts(
            applications: selection.applicationTokens.count,
            categories: selection.categoryTokens.count,
            webDomains: selection.webDomainTokens.count
        )
    }

    static func isEmpty(_ selection: FamilyActivitySelection) -> Bool {
        selection.applicationTokens.isEmpty
            && selection.categoryTokens.isEmpty
            && selection.webDomainTokens.isEmpty
    }

    /// True when `proposed` drops any token that `current` contains.
    ///
    /// This is deliberately conservative. Swapping an app for the category it
    /// belongs to would in practice block more, but tokens cannot be compared
    /// across types, so it still counts as a reduction and waits.
    static func isReduction(from current: FamilyActivitySelection, to proposed: FamilyActivitySelection) -> Bool {
        !current.applicationTokens.isSubset(of: proposed.applicationTokens)
            || !current.categoryTokens.isSubset(of: proposed.categoryTokens)
            || !current.webDomainTokens.isSubset(of: proposed.webDomainTokens)
    }

    static func union(_ lhs: FamilyActivitySelection, _ rhs: FamilyActivitySelection) -> FamilyActivitySelection {
        var result = lhs
        result.applicationTokens = lhs.applicationTokens.union(rhs.applicationTokens)
        result.categoryTokens = lhs.categoryTokens.union(rhs.categoryTokens)
        result.webDomainTokens = lhs.webDomainTokens.union(rhs.webDomainTokens)
        return result
    }

    static func isEqual(_ lhs: FamilyActivitySelection, _ rhs: FamilyActivitySelection) -> Bool {
        lhs.applicationTokens == rhs.applicationTokens
            && lhs.categoryTokens == rhs.categoryTokens
            && lhs.webDomainTokens == rhs.webDomainTokens
    }

    /// ManagedSettings shields at most fifty tokens of each type at once.
    static func exceedsSystemLimits(_ selection: FamilyActivitySelection) -> Bool {
        selection.applicationTokens.count > PolicyLimits.maxTokensPerType
            || selection.categoryTokens.count > PolicyLimits.maxTokensPerType
            || selection.webDomainTokens.count > PolicyLimits.maxTokensPerType
    }
}
