import XCTest
@testable import ScrollVowCore

final class RoutineValidatorTests: XCTestCase {
    private func window(
        _ kind: String, _ label: String,
        _ startHour: Int, _ startMinute: Int,
        _ endHour: Int, _ endMinute: Int,
        _ days: [String]
    ) -> RoutineDraft.Window {
        RoutineDraft.Window(
            kind: kind, label: label,
            startHour: startHour, startMinute: startMinute,
            endHour: endHour, endMinute: endMinute,
            days: days
        )
    }

    private func validate(_ windows: [RoutineDraft.Window]) -> ValidatedRoutine {
        var counter = 0
        return RoutineValidator.validate(RoutineDraft(windows: windows)) {
            counter += 1
            return "id-\(counter)"
        }
    }

    func testATypicalRoutineBecomesTwoSchedules() {
        let result = validate([
            window("office", "Office hours", 9, 0, 17, 0, ["mon", "tue", "wed", "thu", "fri"]),
            window("sleep", "Sleep", 23, 0, 7, 0, ["daily"]),
        ])

        XCTAssertTrue(result.notes.isEmpty)
        XCTAssertEqual(result.schedules.count, 2)
        XCTAssertEqual(result.schedules[0], FocusSchedule(
            id: "id-1",
            name: "Office hours",
            kind: .office,
            isEnabled: true,
            windows: [ScheduleWindow(weekdayMask: 0b001_1111, startMinute: 540, endMinute: 1020)]
        ))
        XCTAssertEqual(result.schedules[1].kind, .sleep)
        XCTAssertEqual(result.schedules[1].windows, [
            ScheduleWindow(weekdayMask: 0b111_1111, startMinute: 1380, endMinute: 420),
        ])
        for schedule in result.schedules {
            XCTAssertNoThrow(try PolicyValidator.validate(schedule))
        }
    }

    func testWindowsOfTheSameKindAreGrouped() {
        let result = validate([
            window("sleep", "Sleep", 23, 0, 7, 0, ["weekdays"]),
            window("sleep", "Weekend sleep", 0, 30, 9, 0, ["weekend"]),
        ])
        XCTAssertEqual(result.schedules.count, 1)
        XCTAssertEqual(result.schedules[0].name, "Sleep")
        XCTAssertEqual(result.schedules[0].windows.count, 2)
    }

    func testOutOfRangeTimesAreDroppedNotClamped() {
        let result = validate([
            window("office", "Office", 25, 0, 17, 0, ["mon"]),
            window("office", "Office", 9, 75, 17, 0, ["mon"]),
            window("office", "Office", -1, 0, 17, 0, ["mon"]),
        ])
        XCTAssertTrue(result.schedules.isEmpty)
        XCTAssertEqual(result.notes.count, 3)
    }

    func testUnrecognisedDaysAreDropped() {
        let result = validate([window("office", "Office", 9, 0, 17, 0, ["someday", ""])])
        XCTAssertTrue(result.schedules.isEmpty)
        XCTAssertEqual(result.notes, ["Suggestion 1 had no recognisable days and was dropped."])
    }

    func testTooShortWindowsAreDropped() {
        let result = validate([window("gym", "Gym", 6, 0, 6, 10, ["mon"])])
        XCTAssertTrue(result.schedules.isEmpty)
        XCTAssertEqual(result.notes.count, 1)
    }

    func testUnknownKindsBecomeCustomAndLabelsAreCleaned() {
        let result = validate([window("Meditation", "  Morning\ncalm  ", 6, 0, 6, 30, ["Monday", "FRI"])])
        XCTAssertEqual(result.schedules.first?.kind, .custom)
        XCTAssertEqual(result.schedules.first?.name, "Morning calm")
        XCTAssertEqual(result.schedules.first?.windows.first?.weekdayMask, 0b001_0001)
    }

    func testAnEmptyLabelFallsBackToTheKindName() {
        let result = validate([window("study", "   ", 16, 0, 18, 0, ["tue"])])
        XCTAssertEqual(result.schedules.first?.name, "Study")
    }

    func testOnlyTheFirstSixSuggestionsAreConsidered() {
        let many = (0..<9).map { index in
            window("custom", "Block \(index)", index, 0, index, 30, ["mon"])
        }
        let result = validate(many)
        XCTAssertEqual(result.schedules.first?.windows.count, 6)
        XCTAssertTrue(result.notes.contains("Only the first 6 suggested windows were considered."))
    }

    func testAnEmptyDraftExplainsItself() {
        let result = validate([])
        XCTAssertTrue(result.schedules.isEmpty)
        XCTAssertEqual(result.notes, ["No protected hours could be recognised in that description."])
    }

    func testWeekdayParsing() {
        XCTAssertEqual(RoutineValidator.weekdayMask(from: ["mon", "Tuesday", "WED"]), 0b000_0111)
        XCTAssertEqual(RoutineValidator.weekdayMask(from: ["weekdays"]), 0b001_1111)
        XCTAssertEqual(RoutineValidator.weekdayMask(from: ["weekends"]), 0b110_0000)
        XCTAssertEqual(RoutineValidator.weekdayMask(from: ["daily"]), 0b111_1111)
        XCTAssertEqual(RoutineValidator.weekdayMask(from: ["sat", "sun", "sat"]), 0b110_0000)
        XCTAssertEqual(RoutineValidator.weekdayMask(from: ["funday"]), 0)
    }
}

final class NumericGroundingTests: XCTestCase {
    private let facts = [
        "Protected workdays this week: 5",
        "Configured office hours this week: 40",
        "Configured sleep hours this week: 56",
        "Longest streak: 12 days",
        "Average per day: 13.7 hours",
        "Total protected minutes: 5,760",
    ]

    func testExtractsNumbers() {
        XCTAssertEqual(NumericGrounding.numbers(in: "You protected 5 days and 40 hours."), ["5", "40"])
        XCTAssertEqual(NumericGrounding.numbers(in: "About 13.70 hours, or 5,760 minutes."), ["13.7", "5760"])
        XCTAssertEqual(NumericGrounding.numbers(in: "No digits here."), [])
        XCTAssertEqual(NumericGrounding.numbers(in: "From 09:00 to 17:30."), ["9", "0", "17", "30"])
        XCTAssertEqual(NumericGrounding.numbers(in: "That is 007."), ["7"])
        XCTAssertEqual(NumericGrounding.numbers(in: "Ends with a number 3."), ["3"])
    }

    func testNormalisation() {
        XCTAssertEqual(NumericGrounding.normalize("040"), "40")
        XCTAssertEqual(NumericGrounding.normalize("0"), "0")
        XCTAssertEqual(NumericGrounding.normalize("13.70"), "13.7")
        XCTAssertEqual(NumericGrounding.normalize("5.0"), "5")
        XCTAssertEqual(NumericGrounding.normalize("0.50"), "0.5")
    }

    func testTextThatOnlyRepeatsSuppliedNumbersIsGrounded() {
        let text = "You completed 5 protected workdays this week. Your configured protection covered 40 office hours."
        XCTAssertTrue(NumericGrounding.isGrounded(text, facts: facts))
    }

    func testAnInventedStatisticIsCaught() {
        let text = "You completed 5 protected workdays and saved 14 hours of scrolling."
        XCTAssertEqual(NumericGrounding.ungroundedNumbers(in: text, facts: facts), ["14"])
        XCTAssertFalse(NumericGrounding.isGrounded(text, facts: facts))
    }

    func testFormattingDifferencesDoNotCauseFalseAlarms() {
        XCTAssertTrue(NumericGrounding.isGrounded("That is 5760 minutes, about 13.70 hours a day.", facts: facts))
    }

    func testTextWithoutNumbersIsAlwaysGrounded() {
        XCTAssertTrue(NumericGrounding.isGrounded("A steady week. Keep going.", facts: []))
    }
}
