import Foundation
import XCTest
@testable import ScrollVowCore

// MARK: - Shared vectors

/// Decoding of the JSON files in `test_vectors/` at the repository root. The
/// Dart test suite replays exactly the same files.
enum Vectors {
    struct PolicyFixture: Decodable {
        var activated: Bool
        var strictMode: Bool
        var cooldownMinutes: Int
        var denyAppRemoval: Bool
        var schedules: [FocusSchedule]
        var selectionLists: [SelectionList]
        var selectionCounts: SelectionCounts
        var vows: [Vow]?
        var budgets: [UsageBudget]?

        var document: PolicyDocument {
            var policy = PolicyDocument.initial(now: Fixtures.referenceDate)
            policy.activatedAt = activated ? Fixtures.referenceDate : nil
            policy.strictMode = strictMode
            policy.cooldownMinutes = cooldownMinutes
            policy.denyAppRemoval = denyAppRemoval
            policy.schedules = schedules
            policy.selectionLists = selectionLists
            policy.selectionCounts = selectionCounts
            policy.vows = vows ?? []
            policy.budgets = budgets ?? []
            return policy
        }
    }

    struct File<Case: Decodable>: Decodable {
        var cases: [Case]
    }

    static var directory: URL {
        // .../ios/Shared/Tests/ScrollVowCoreTests/TestSupport.swift -> repository root
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 {
            url.deleteLastPathComponent()
        }
        return url.appendingPathComponent("test_vectors", isDirectory: true)
    }

    static func load<Case: Decodable>(_ name: String, as type: Case.Type) throws -> [Case] {
        let data = try Data(contentsOf: directory.appendingPathComponent(name))
        return try JSONDecoder().decode(File<Case>.self, from: data).cases
    }
}

// MARK: - Fixtures

enum Fixtures {
    /// Monday 2 March 2026, 12:00:00 UTC.
    static let referenceDate = Date(timeIntervalSince1970: 1_772_452_800)
    /// The same Monday as a calendar day number: "today" in the vectors.
    static let today = 20_514

    static let utc = TimeZone(identifier: "UTC")!
    static let newYork = TimeZone(identifier: "America/New_York")!
    static let london = TimeZone(identifier: "Europe/London")!
    static let kolkata = TimeZone(identifier: "Asia/Kolkata")!

    static let weekdays = 0b001_1111
    static let allDays = 0b111_1111

    static func minutes(_ hour: Int, _ minute: Int = 0) -> Int { hour * 60 + minute }

    static var office: FocusSchedule {
        FocusSchedule(
            id: "office",
            name: "Office hours",
            kind: .office,
            isEnabled: true,
            windows: [ScheduleWindow(weekdayMask: weekdays, startMinute: minutes(9), endMinute: minutes(17))]
        )
    }

    static var sleep: FocusSchedule {
        FocusSchedule(
            id: "sleep",
            name: "Sleep",
            kind: .sleep,
            isEnabled: true,
            windows: [ScheduleWindow(weekdayMask: allDays, startMinute: minutes(23), endMinute: minutes(7))]
        )
    }

    /// Office hours on its own blocked list (slot 1).
    static var deepWork: FocusSchedule {
        FocusSchedule(
            id: "deep",
            name: "Deep work",
            kind: .study,
            isEnabled: true,
            windows: [ScheduleWindow(weekdayMask: weekdays, startMinute: minutes(10), endMinute: minutes(12))],
            selectionSlot: 1
        )
    }

    static let social = SelectionList(slot: 1, name: "Social", counts: SelectionCounts(applications: 2, categories: 0, webDomains: 0))

    static func policy(
        _ schedules: [FocusSchedule],
        activated: Bool = true,
        strictMode: Bool = true,
        cooldownMinutes: Int = 1440,
        lists: [SelectionList] = []
    ) -> PolicyDocument {
        var policy = PolicyDocument.initial(now: referenceDate)
        policy.activatedAt = activated ? referenceDate : nil
        policy.strictMode = strictMode
        policy.cooldownMinutes = cooldownMinutes
        policy.schedules = schedules
        policy.selectionLists = lists
        return policy
    }

    /// A date from wall-clock components in a given zone.
    static func date(
        _ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0,
        in timeZone: TimeZone
    ) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
        return calendar.date(from: components)!
    }

    static func temporaryDirectory() -> StateDirectory {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("scrollvow-tests-" + UUID().uuidString, isDirectory: true)
        return StateDirectory(root: url)
    }
}

// MARK: - Fakes

/// A clock the test moves by hand.
final class FakeClock: SystemClock {
    var wall: Date
    var monotonic: Double
    var timeZone: TimeZone

    init(wall: Date = Fixtures.referenceDate, monotonic: Double = 1_000, timeZone: TimeZone = Fixtures.utc) {
        self.wall = wall
        self.monotonic = monotonic
        self.timeZone = timeZone
    }

    func read() -> ClockReading {
        ClockReading(wall: wall, monotonic: monotonic, timeZone: timeZone)
    }

    /// Real time passes: both clocks move together.
    func advance(_ seconds: Double) {
        wall = wall.addingTimeInterval(seconds)
        monotonic += seconds
    }

    /// The user changes the clock in Settings: only the wall clock moves.
    func tamper(by seconds: Double) {
        wall = wall.addingTimeInterval(seconds)
    }

    /// The device restarts after being off for `offSeconds`, then runs for
    /// `uptime` seconds before the next reading.
    func reboot(offSeconds: Double, uptime: Double) {
        wall = wall.addingTimeInterval(offSeconds + uptime)
        monotonic = uptime
    }
}

/// Records what the reconciler asks ManagedSettings to do.
final class FakeShields: ShieldApplying {
    /// Slots whose stored selection is empty or missing.
    var emptySlots = Set<Int>()
    /// A shield left behind by a version with one store per kind.
    var legacyShield = false
    private(set) var shielded = Set<Int>()
    private(set) var removalGuard = false
    private(set) var applyCalls: [Int] = []
    private(set) var clearCalls: [Int] = []
    private(set) var legacyClearCount = 0

    func applyShield(forSlot slot: Int) -> Bool {
        applyCalls.append(slot)
        guard !emptySlots.contains(slot) else {
            shielded.remove(slot)
            return false
        }
        shielded.insert(slot)
        return true
    }

    func clearShield(forSlot slot: Int) {
        clearCalls.append(slot)
        shielded.remove(slot)
    }

    func isShieldApplied(forSlot slot: Int) -> Bool {
        shielded.contains(slot)
    }

    func clearLegacyShields() {
        legacyClearCount += 1
        legacyShield = false
    }

    func isLegacyShieldApplied() -> Bool {
        legacyShield
    }

    func setRemovalGuard(_ enabled: Bool) {
        removalGuard = enabled
    }

    /// Puts a shield in place without going through the reconciler.
    func plantShield(inSlot slot: Int) {
        shielded.insert(slot)
    }

    func resetCallLog() {
        applyCalls = []
        clearCalls = []
    }
}

// MARK: - Strict mode without a date

/// The strict-mode engine needs the calendar day only for vows. Tests that
/// have no vows call it as they always did, on the vectors' Monday. Code
/// outside the tests has to say which day it is.
extension StrictModeEngine {
    static func applying(_ operation: PolicyOperation, to policy: PolicyDocument) throws -> PolicyDocument {
        try applying(operation, to: policy, today: Fixtures.today)
    }

    static func assess(
        _ operation: PolicyOperation,
        in policy: PolicyDocument,
        selectionReduces: Bool = false,
        relations: ListRelations = .none
    ) throws -> ChangeAssessment {
        try assess(operation, in: policy, today: Fixtures.today, selectionReduces: selectionReduces, relations: relations)
    }

    static func submit(
        _ operation: PolicyOperation,
        to policy: PolicyDocument,
        now: Date,
        selectionReduces: Bool = false,
        relations: ListRelations = .none,
        makeIdentifier: () -> String = { UUID().uuidString }
    ) throws -> SubmissionResult {
        try submit(
            operation,
            to: policy,
            now: now,
            today: Fixtures.today,
            selectionReduces: selectionReduces,
            relations: relations,
            makeIdentifier: makeIdentifier
        )
    }

    static func applyDueChanges(in policy: PolicyDocument, now: Date, credits: [String: Double]) -> DueChangeResult {
        applyDueChanges(in: policy, now: now, today: Fixtures.today, credits: credits)
    }
}
