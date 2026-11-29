import XCTest
@testable import ScrollVowCore

final class PolicyStoreTests: XCTestCase {
    private var directory: StateDirectory!
    private var store: PolicyStore!

    override func setUpWithError() throws {
        directory = Fixtures.temporaryDirectory()
        try directory.prepare()
        store = PolicyStore(directory: directory)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory.root)
    }

    private func corrupt(_ url: URL) throws {
        try Data("{ this is not a policy".utf8).write(to: url)
    }

    func testNothingSavedYet() {
        XCTAssertEqual(store.load(), .missing)
    }

    func testRoundTrip() throws {
        let policy = Fixtures.policy([Fixtures.office, Fixtures.sleep])
        try store.save(policy)
        XCTAssertEqual(store.load(), .loaded(policy, recoveredFromBackup: false))
    }

    func testPendingChangesSurviveARoundTrip() throws {
        let base = Fixtures.policy([Fixtures.office])
        let submitted = try StrictModeEngine.submit(.deleteSchedule(id: "office"), to: base, now: Fixtures.referenceDate)
        try store.save(submitted.policy)
        XCTAssertEqual(store.load(), .loaded(submitted.policy, recoveredFromBackup: false))
    }

    func testThePreviousDocumentIsKeptAsABackup() throws {
        var first = Fixtures.policy([Fixtures.office])
        first.version = 1
        var second = Fixtures.policy([Fixtures.office, Fixtures.sleep])
        second.version = 2

        try store.save(first)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.policyBackupURL.path))
        try store.save(second)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.policyBackupURL.path))

        try corrupt(directory.policyURL)
        XCTAssertEqual(store.load(), .loaded(first, recoveredFromBackup: true))
    }

    func testADeletedPrimaryFallsBackToTheBackup() throws {
        var first = Fixtures.policy([Fixtures.office])
        first.version = 1
        var second = first
        second.version = 2
        try store.save(first)
        try store.save(second)

        try FileManager.default.removeItem(at: directory.policyURL)
        XCTAssertEqual(store.load(), .loaded(first, recoveredFromBackup: true))
    }

    func testCorruptionWithoutABackupIsReported() throws {
        try store.save(Fixtures.policy([Fixtures.office]))
        try corrupt(directory.policyURL)
        XCTAssertEqual(store.load(), .corrupt(reason: "malformed_envelope"))
    }

    func testATamperedPayloadFailsItsChecksum() throws {
        try store.save(Fixtures.policy([Fixtures.office]))

        // Swap the payload for a weaker policy but keep the old checksum.
        let original = try JSONSerialization.jsonObject(with: Data(contentsOf: directory.policyURL)) as? [String: Any]
        var envelope = try XCTUnwrap(original)
        let weaker = try SVCoding.encoder().encode(Fixtures.policy([], strictMode: false))
        envelope["payload"] = weaker.base64EncodedString()
        try JSONSerialization.data(withJSONObject: envelope).write(to: directory.policyURL)

        XCTAssertEqual(store.load(), .corrupt(reason: "checksum_mismatch"))
    }

    func testADocumentFromANewerAppVersionIsNotGuessedAt() throws {
        var future = Fixtures.policy([Fixtures.office])
        future.schemaVersion = PolicyDocument.currentSchemaVersion + 1
        try store.save(future)
        XCTAssertEqual(store.load(), .corrupt(reason: "unsupported_schema_version"))
    }

    func testChecksumIsStableHex() {
        XCTAssertEqual(
            PolicyStore.checksum(of: Data("abc".utf8)),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
    }
}

final class EventJournalTests: XCTestCase {
    private var directory: StateDirectory!

    override func setUpWithError() throws {
        directory = Fixtures.temporaryDirectory()
        try directory.prepare()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory.root)
    }

    func testAppendReadAndAcknowledge() {
        let journal = EventJournal(url: directory.journalURL)
        XCTAssertTrue(journal.readAll().isEmpty)

        let started = ProtectionEvent(type: .sessionStarted, at: Fixtures.referenceDate, kind: .office, id: "1")
        let dismissed = ProtectionEvent(type: .shieldDismissed, at: Fixtures.referenceDate.addingTimeInterval(60), id: "2")
        let ended = ProtectionEvent(type: .sessionEnded, at: Fixtures.referenceDate.addingTimeInterval(120), kind: .office, id: "3")
        journal.append(started)
        journal.append(dismissed)
        journal.append(ended)

        XCTAssertEqual(journal.readAll(), [started, dismissed, ended])

        journal.remove(ids: ["1", "2"])
        XCTAssertEqual(journal.readAll(), [ended])

        journal.remove(ids: [])
        XCTAssertEqual(journal.readAll(), [ended])
    }

    func testTwoJournalsOnTheSameFileSeeEachOther() {
        // The app and an extension each create their own instance.
        let app = EventJournal(url: directory.journalURL)
        let ext = EventJournal(url: directory.journalURL)
        app.append(ProtectionEvent(type: .policyChanged, at: Fixtures.referenceDate, id: "a"))
        ext.append(ProtectionEvent(type: .shieldDismissed, at: Fixtures.referenceDate, id: "b"))
        XCTAssertEqual(app.readAll().map(\.id), ["a", "b"])
    }

    func testMalformedLinesAreSkipped() throws {
        let journal = EventJournal(url: directory.journalURL)
        journal.append(ProtectionEvent(type: .policyChanged, at: Fixtures.referenceDate, id: "a"))
        let handle = try FileHandle(forWritingTo: directory.journalURL)
        _ = try handle.seekToEnd()
        try handle.write(contentsOf: Data("not json\n".utf8))
        try handle.close()
        journal.append(ProtectionEvent(type: .policyChanged, at: Fixtures.referenceDate, id: "b"))

        XCTAssertEqual(journal.readAll().map(\.id), ["a", "b"])
    }
}

final class DiagnosticsLogTests: XCTestCase {
    private var directory: StateDirectory!

    override func setUpWithError() throws {
        directory = Fixtures.temporaryDirectory()
        try directory.prepare()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory.root)
    }

    func testNothingIsWrittenWhileDisabled() {
        let log = DiagnosticsLog(directory: directory, process: "test")
        XCTAssertFalse(log.isEnabled)
        log.log(.error, "reconcile", "something happened")
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.diagnosticsURL.path))
        XCTAssertEqual(log.exportText(), "")
    }

    func testEntriesAreWrittenOnceEnabledAndRemovedWhenDisabled() {
        let log = DiagnosticsLog(directory: directory, process: "test")
        log.setEnabled(true)
        XCTAssertTrue(log.isEnabled)

        log.log(.notice, "reconcile", "first")
        log.log(.warning, "clock", "second")

        let text = log.exportText()
        XCTAssertTrue(text.contains("[notice] test/reconcile: first"))
        XCTAssertTrue(text.contains("[warning] test/clock: second"))
        XCTAssertEqual(text.split(separator: "\n").count, 2)

        log.setEnabled(false)
        XCTAssertFalse(log.isEnabled)
        XCTAssertEqual(log.exportText(), "")
    }

    func testTheEnabledFlagIsSharedAcrossProcesses() {
        let app = DiagnosticsLog(directory: directory, process: "app")
        let monitor = DiagnosticsLog(directory: directory, process: "monitor")
        app.setEnabled(true)
        XCTAssertTrue(monitor.isEnabled)
        monitor.log(.info, "interval", "started")
        XCTAssertTrue(app.exportText().contains("monitor/interval: started"))
    }

    func testTheLogIsBoundedByRotation() throws {
        let log = DiagnosticsLog(directory: directory, process: "test")
        log.setEnabled(true)
        let message = String(repeating: "x", count: 250)
        for _ in 0..<2_500 {
            log.log(.debug, "bulk", message)
        }

        let fileManager = FileManager.default
        let current = try fileManager.attributesOfItem(atPath: directory.diagnosticsURL.path)[.size] as? NSNumber
        let rotated = try fileManager.attributesOfItem(atPath: directory.diagnosticsRotatedURL.path)[.size] as? NSNumber
        XCTAssertLessThanOrEqual(current?.intValue ?? .max, DiagnosticsLog.maxFileBytes)
        XCTAssertLessThanOrEqual(rotated?.intValue ?? .max, DiagnosticsLog.maxFileBytes)
    }

    func testMessagesAreSingleLineAndBounded() {
        XCTAssertEqual(DiagnosticsLog.sanitize("line one\nline two\r"), "line one line two ")
        let long = String(repeating: "a", count: 1_000)
        XCTAssertEqual(DiagnosticsLog.sanitize(long).count, DiagnosticsLog.maxMessageLength + 3)
    }

    func testALogWithoutADirectoryIsInert() {
        let log = DiagnosticsLog(directory: nil, process: "test")
        log.setEnabled(true)
        XCTAssertFalse(log.isEnabled)
        log.log(.error, "x", "y")
        XCTAssertEqual(log.exportText(), "")
    }
}
