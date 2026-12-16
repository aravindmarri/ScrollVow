import CryptoKit
import FamilyControls
import Foundation
import ManagedSettings

/// Persistence for the user's `FamilyActivitySelection`s, one per blocked list.
///
/// The tokens inside a selection are opaque: iOS never tells us which apps or
/// sites they stand for. They are stored with Apple's own `Codable` conformance
/// in the App Group container, never interpreted, never logged, and never sent
/// across the Flutter bridge. Everything outside this file sees counts only.
final class SelectionStore {
    enum Stage {
        /// The selection that is enforced.
        case current
        /// A reduced selection waiting for its strict-mode cooldown.
        case pending
        /// A reduced selection waiting for the accountability PIN.
        case draft

        var fileSuffix: String? {
            switch self {
            case .current: return nil
            case .pending: return "pending"
            case .draft: return "draft"
            }
        }
    }

    private let directory: StateDirectory

    init(directory: StateDirectory) {
        self.directory = directory
    }

    private func url(slot: Int, stage: Stage) -> URL {
        directory.selectionURL(slot: slot, stage: stage.fileSuffix)
    }

    func load(slot: Int, _ stage: Stage = .current) -> FamilyActivitySelection? {
        guard let data = try? Data(contentsOf: url(slot: slot, stage: stage)) else { return nil }
        return try? PropertyListDecoder().decode(FamilyActivitySelection.self, from: data)
    }

    func save(_ selection: FamilyActivitySelection, slot: Int, to stage: Stage = .current) throws {
        try directory.prepare()
        let data = try PropertyListEncoder().encode(selection)
        try data.write(to: url(slot: slot, stage: stage), options: StateDirectory.writeOptions)
    }

    /// A digest of the stored selection's file, which changes whenever the
    /// selection does. Used to tell whether a budget's registration with iOS
    /// is still current without comparing tokens. `nil` when nothing is
    /// stored.
    func fingerprint(slot: Int) -> String? {
        guard let data = try? Data(contentsOf: url(slot: slot, stage: .current)) else { return nil }
        return SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    func remove(slot: Int, _ stage: Stage) {
        try? FileManager.default.removeItem(at: url(slot: slot, stage: stage))
    }

    /// Removes everything stored for a list that has been deleted.
    func removeAll(slot: Int) {
        remove(slot: slot, .current)
        remove(slot: slot, .pending)
        remove(slot: slot, .draft)
    }

    func exists(slot: Int, _ stage: Stage = .current) -> Bool {
        FileManager.default.fileExists(atPath: url(slot: slot, stage: stage).path)
    }

    /// Makes the selection in `stage` the enforced one for its list.
    @discardableResult
    func promote(slot: Int, _ stage: Stage) -> Bool {
        guard let selection = load(slot: slot, stage) else { return false }
        do {
            try save(selection, slot: slot, to: .current)
            remove(slot: slot, stage)
            return true
        } catch {
            return false
        }
    }

    func counts(slot: Int) -> SelectionCounts {
        load(slot: slot).map(SelectionStore.counts) ?? .empty
    }

    /// Slots, among `slots`, that have a stored selection.
    func slotsWithSelection(among slots: [Int]) -> [Int] {
        slots.filter { exists(slot: $0) }
    }

    /// Which lists are known to contain everything another list contains.
    ///
    /// A list that is losing items counts as what it will be afterwards (its
    /// pending selection), so that nothing can lean on a list that is about to
    /// shrink. An empty or missing selection contains nothing and is contained
    /// in nothing: a schedule on an empty list shields nothing, and saying it
    /// is "covered" by another would be true and useless.
    func relations(among slots: [Int]) -> ListRelations {
        var current: [Int: FamilyActivitySelection] = [:]
        var lasting: [Int: FamilyActivitySelection] = [:]
        for slot in slots {
            guard let selection = load(slot: slot), !SelectionStore.isEmpty(selection) else { continue }
            current[slot] = selection
            lasting[slot] = load(slot: slot, .pending) ?? selection
        }

        var pairs = Set<ListRelations.Pair>()
        for (smaller, contents) in current {
            for (larger, container) in lasting where larger != smaller {
                if !SelectionStore.isReduction(from: contents, to: container) {
                    pairs.insert(ListRelations.Pair(smaller: smaller, larger: larger))
                }
            }
        }
        return ListRelations(pairs: pairs)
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
