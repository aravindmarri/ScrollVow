import XCTest
@testable import ScrollVowCore

/// Blocked lists: the rules that are not already pinned down by the shared
/// vectors (which cover validation, the operations and the reduction rule).
final class BlockedListTests: XCTestCase {
    private let now = Fixtures.referenceDate

    private var officeOnSocial: FocusSchedule {
        var schedule = Fixtures.office
        schedule.selectionSlot = 1
        return schedule
    }

    // MARK: Reading older documents

    func testADocumentWrittenBeforeListsExistedStillReads() throws {
        let json = """
        {"schemaVersion":1,"version":3,"updatedAt":1772452800000,"activatedAt":1772452800000,
         "strictMode":true,"cooldownMinutes":1440,"denyAppRemoval":false,
         "schedules":[{"id":"office","name":"Office hours","kind":"office","isEnabled":true,
                       "windows":[{"weekdayMask":31,"startMinute":540,"endMinute":1020}]}],
         "pendingChanges":[],"selectionCounts":{"applications":3,"categories":1,"webDomains":0}}
        """

        let policy = try SVCoding.decoder().decode(PolicyDocument.self, from: Data(json.utf8))

        XCTAssertEqual(policy.schemaVersion, 1)
        XCTAssertTrue(policy.selectionLists.isEmpty)
        XCTAssertEqual(policy.schedules.first?.selectionSlot, nil)
        XCTAssertEqual(policy.schedules.first?.listSlot, SelectionList.mainSlot)
        XCTAssertEqual(policy.slotsInUse, [SelectionList.mainSlot])
        XCTAssertNoThrow(try PolicyValidator.validate(policy))
    }

    func testTheStoreBringsAnOlderDocumentUpToTheCurrentVersion() throws {
        let directory = Fixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory.root) }
        let store = PolicyStore(directory: directory)
        var old = Fixtures.policy([Fixtures.office])
        old.schemaVersion = 1
        try store.save(old)

        guard case .loaded(let loaded, let recovered) = store.load() else {
            return XCTFail("the document should load")
        }
        XCTAssertFalse(recovered)
        XCTAssertEqual(loaded.schemaVersion, PolicyDocument.currentSchemaVersion)
        XCTAssertEqual(loaded.schedules, old.schedules)
    }

    func testListsSurviveARoundTripThroughTheStore() throws {
        let directory = Fixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory.root) }
        let store = PolicyStore(directory: directory)
        let policy = Fixtures.policy([officeOnSocial, Fixtures.sleep], lists: [Fixtures.social])
        try store.save(policy)

        guard case .loaded(let loaded, _) = store.load() else {
            return XCTFail("the document should load")
        }
        XCTAssertEqual(loaded.selectionLists, [Fixtures.social])
        XCTAssertEqual(loaded.schedule(withId: "office")?.selectionSlot, 1)
        XCTAssertEqual(loaded.slotsInUse, [0, 1])
    }

    // MARK: Operations

    func testTheMainListIsWrittenAsNoSlot() throws {
        var explicit = Fixtures.office
        explicit.selectionSlot = 0

        let next = try StrictModeEngine.applying(.upsertSchedule(explicit), to: Fixtures.policy([]))

        XCTAssertNil(next.schedule(withId: "office")?.selectionSlot)
    }

    func testANewListTakesTheLowestFreeSlot() throws {
        let lists = [
            SelectionList(slot: 1, name: "One", counts: .empty),
            SelectionList(slot: 3, name: "Three", counts: .empty),
        ]

        let next = try StrictModeEngine.applying(
            .upsertSelectionList(slot: nil, name: "  Games  "),
            to: Fixtures.policy([Fixtures.office], lists: lists)
        )

        XCTAssertEqual(next.selectionList(inSlot: 2)?.name, "Games")
        XCTAssertEqual(next.selectionList(inSlot: 2)?.counts, .empty)
        XCTAssertEqual(next.selectionLists.count, 3)
    }

    func testEachListHasItsOwnPendingTarget() {
        XCTAssertEqual(StrictModeEngine.targetKey(for: .replaceSelection), "selection")
        XCTAssertEqual(StrictModeEngine.targetKey(for: .selectionChange(slot: 0)), "selection")
        XCTAssertEqual(StrictModeEngine.targetKey(for: .selectionChange(slot: 2)), "selection:2")
        XCTAssertEqual(PolicyOperation.selectionChange(slot: 0), PolicyOperation.replaceSelection)
    }

    func testAWaitingRemovalNamesTheList() throws {
        let policy = Fixtures.policy([officeOnSocial], lists: [Fixtures.social])

        let result = try StrictModeEngine.submit(
            .selectionChange(slot: 1),
            to: policy,
            now: now,
            selectionReduces: true,
            makeIdentifier: { "change" }
        )

        guard case .scheduled(let change) = result.outcome else {
            return XCTFail("a removal from a list in use must wait")
        }
        XCTAssertEqual(change.targetKey, "selection:1")
        XCTAssertEqual(change.summary, "Remove items from \u{201C}Social\u{201D}")
        XCTAssertEqual(change.reasons, [.selectionReduced])
    }

    func testDeletingAListDropsWaitingChangesThatPointAtIt() throws {
        // Office hours are on the main list. Moving them to "Social" has to
        // wait; a removal from "Social" does not, because nothing uses it yet.
        let policy = Fixtures.policy([Fixtures.office, Fixtures.sleep], lists: [Fixtures.social])
        let moved = try StrictModeEngine.submit(
            .upsertSchedule(officeOnSocial),
            to: policy,
            now: now,
            makeIdentifier: { "move" }
        )
        XCTAssertEqual(moved.policy.pendingChanges.map(\.id), ["move"])

        let deleted = try StrictModeEngine.submit(.deleteSelectionList(slot: 1), to: moved.policy, now: now)

        XCTAssertEqual(deleted.outcome, .applied)
        XCTAssertTrue(deleted.policy.selectionLists.isEmpty)
        // Otherwise the move would come due against whatever list takes slot 1 next.
        XCTAssertTrue(deleted.policy.pendingChanges.isEmpty)
        XCTAssertEqual(deleted.policy.schedule(withId: "office")?.listSlot, 0)
    }

    func testDeletingAListLeavesOtherWaitingChangesAlone() throws {
        let policy = Fixtures.policy([Fixtures.office], lists: [Fixtures.social])
        let waiting = try StrictModeEngine.submit(
            .setStrictMode(false),
            to: policy,
            now: now,
            makeIdentifier: { "strict" }
        )

        let deleted = try StrictModeEngine.submit(.deleteSelectionList(slot: 1), to: waiting.policy, now: now)

        XCTAssertEqual(deleted.policy.pendingChanges.map(\.id), ["strict"])
    }

    func testAChangeWhoseListHasGoneIsDroppedWhenItComesDue() throws {
        // Built by hand: a waiting move to a list that no longer exists.
        var policy = Fixtures.policy([Fixtures.office])
        policy.pendingChanges = [
            PendingChange(
                id: "orphan",
                operation: .upsertSchedule(officeOnSocial),
                targetKey: "schedule:office",
                createdAt: now,
                effectiveAt: now.addingTimeInterval(3600),
                requiredElapsedSeconds: 3600,
                reasons: [.coverageReduced],
                summary: "Reduce"
            ),
        ]

        let due = StrictModeEngine.applyDueChanges(
            in: policy,
            now: now.addingTimeInterval(7200),
            credits: ["orphan": 7200]
        )

        XCTAssertTrue(due.applied.isEmpty)
        XCTAssertEqual(due.dropped.map(\.id), ["orphan"])
        XCTAssertEqual(due.policy.schedule(withId: "office")?.listSlot, 0)
    }

    // MARK: Activation and restore

    func testRestoringAConfigurationBringsItsLists() throws {
        let restored = try StrictModeEngine.activating(
            PolicyDocument.initial(now: now),
            schedules: [officeOnSocial],
            strictMode: true,
            cooldownMinutes: 1440,
            denyAppRemoval: false,
            selectionLists: [SelectionList(slot: 1, name: " Social ", counts: .empty)],
            now: now
        )

        XCTAssertEqual(restored.selectionLists.map(\.name), ["Social"])
        XCTAssertTrue(restored.isActivated)
    }

    func testActivationRefusesAScheduleWhoseListIsMissing() {
        XCTAssertThrowsError(
            try StrictModeEngine.activating(
                PolicyDocument.initial(now: now),
                schedules: [officeOnSocial],
                strictMode: true,
                cooldownMinutes: 1440,
                denyAppRemoval: false,
                now: now
            )
        ) { error in
            XCTAssertEqual(error as? PolicyValidationError, .unknownSelectionList)
        }
    }

    // MARK: The reduction rule, spelled out

    func testAShortListCannotStandInForALongOne() throws {
        // The same hours on two lists. Shortening the schedule that shields
        // the main list removes protection even though, minute for minute,
        // "something" is still shielded.
        var shadow = Fixtures.office
        shadow.id = "shadow"
        shadow.selectionSlot = 1
        let policy = Fixtures.policy([Fixtures.office, shadow], lists: [Fixtures.social])
        var shorter = Fixtures.office
        shorter.windows = [ScheduleWindow(weekdayMask: Fixtures.weekdays, startMinute: 600, endMinute: 1020)]

        let assessment = try StrictModeEngine.assess(.upsertSchedule(shorter), in: policy)

        XCTAssertEqual(assessment.reasons, [.coverageReduced])
        XCTAssertEqual(assessment.removedMinutesPerWeek, 5 * 60)
        XCTAssertEqual(policy.coverage().minutesMissing(from: policy.coverage()), 0)
    }

    func testMovingToAListKnownToBeLargerIsNotAReduction() throws {
        let policy = Fixtures.policy([officeOnSocial], lists: [Fixtures.social])
        let mainContainsSocial = ListRelations([[1, 0]])

        let known = try StrictModeEngine.assess(.upsertSchedule(Fixtures.office), in: policy, relations: mainContainsSocial)
        let unknown = try StrictModeEngine.assess(.upsertSchedule(Fixtures.office), in: policy)

        XCTAssertFalse(known.isReduction)
        XCTAssertTrue(unknown.isReduction)
    }

    func testRelationsAreNotSymmetric() {
        let relations = ListRelations([[1, 0]])
        XCTAssertTrue(relations.isCovered(1, by: 0))
        XCTAssertFalse(relations.isCovered(0, by: 1))
        XCTAssertTrue(relations.isCovered(3, by: 3))
        XCTAssertFalse(ListRelations.none.isCovered(1, by: 0))
    }
}
