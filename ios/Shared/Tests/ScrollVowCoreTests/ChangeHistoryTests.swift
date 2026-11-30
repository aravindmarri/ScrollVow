import XCTest
@testable import ScrollVowCore

final class ChangeHistoryTests: XCTestCase {
    private let now = Fixtures.referenceDate

    private func record(_ number: Int) -> ChangeRecord {
        ChangeRecord(
            id: "r\(number)",
            at: now.addingTimeInterval(Double(number)),
            event: .applied,
            kind: .setStrictMode,
            isPinRecovery: false,
            summary: "Change \(number)",
            reasons: [],
            delaySeconds: 0,
            targetKey: "strictMode"
        )
    }

    func testTheHistoryKeepsTheNewestEntries() {
        var history = ChangeHistory()
        for number in 0..<(ChangeHistory.limit + 5) {
            history.append(record(number))
        }

        XCTAssertEqual(history.records.count, ChangeHistory.limit)
        XCTAssertEqual(history.records.first?.id, "r5")
        XCTAssertEqual(history.newestFirst.first?.id, "r\(ChangeHistory.limit + 4)")
    }

    func testARequestedReductionIsRecordedAsScheduledWithItsReasons() throws {
        let policy = Fixtures.policy([Fixtures.office, Fixtures.sleep])
        let operation = PolicyOperation.deleteSchedule(id: "office")
        let assessment = try StrictModeEngine.assess(operation, in: policy)

        let entry = ChangeRecord.requested(operation, assessment: assessment, in: policy, at: now) { "id" }

        XCTAssertEqual(entry.event, .scheduled)
        XCTAssertEqual(entry.kind, .deleteSchedule)
        XCTAssertEqual(entry.reasons, [.coverageReduced])
        XCTAssertEqual(entry.delaySeconds, 24 * 3600)
        XCTAssertEqual(entry.targetKey, "schedule:office")
        XCTAssertEqual(entry.summary, StrictModeEngine.summary(for: operation, in: policy))
    }

    func testAStrengtheningChangeIsRecordedAsApplied() throws {
        let policy = Fixtures.policy([Fixtures.office])
        let operation = PolicyOperation.upsertSchedule(Fixtures.sleep)
        let assessment = try StrictModeEngine.assess(operation, in: policy)

        let entry = ChangeRecord.requested(operation, assessment: assessment, in: policy, at: now)

        XCTAssertEqual(entry.event, .applied)
        XCTAssertEqual(entry.delaySeconds, 0)
        XCTAssertTrue(entry.reasons.isEmpty)
    }

    func testForgottenPinRecoveryIsToldApartFromRemovingThePin() throws {
        let policy = Fixtures.policy([Fixtures.office])
        let recovery = PolicyOperation.removeAccountabilityPin(recovery: true)
        let assessment = try StrictModeEngine.assess(recovery, in: policy)

        let entry = ChangeRecord.requested(recovery, assessment: assessment, in: policy, at: now)

        XCTAssertTrue(entry.isPinRecovery)
        XCTAssertEqual(entry.delaySeconds, 72 * 3600)
    }

    func testAWaitingChangeIsRecordedWithWhatBecameOfIt() {
        let change = PendingChange(
            id: "p1",
            operation: .setStrictMode(false),
            targetKey: "strictMode",
            createdAt: now,
            effectiveAt: now.addingTimeInterval(3600),
            requiredElapsedSeconds: 3600,
            reasons: [.strictModeDisabled],
            summary: "Turn off strict mode"
        )

        let cancelled = ChangeRecord.resolved(change, as: .cancelled, at: now) { "c" }

        XCTAssertEqual(cancelled.event, .cancelled)
        XCTAssertEqual(cancelled.summary, "Turn off strict mode")
        XCTAssertEqual(cancelled.reasons, [.strictModeDisabled])
        XCTAssertEqual(cancelled.delaySeconds, 3600)
        XCTAssertEqual(cancelled.targetKey, "strictMode")
    }

    func testTheHistorySurvivesEncoding() throws {
        var history = ChangeHistory()
        history.append(record(1))
        var activation = record(2)
        activation.kind = nil
        activation.event = .activated
        activation.targetKey = nil
        history.append(activation)

        let data = try SVCoding.encoder().encode(history)
        XCTAssertEqual(try SVCoding.decoder().decode(ChangeHistory.self, from: data), history)
    }
}
