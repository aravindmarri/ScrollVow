import XCTest
@testable import ScrollVowCore

/// Replays the vectors in `test_vectors/`. The Dart suite replays the same
/// files, which is what keeps the two implementations of the rules identical.
final class SharedVectorTests: XCTestCase {
    // MARK: Coverage

    private struct CoverageCase: Decodable {
        struct Probe: Decodable {
            var minuteOfWeek: Int
            var covered: Bool
        }

        var name: String
        var windows: [ScheduleWindow]
        var totalMinutes: Int
        var minutesPerWeekday: [Int]
        var probes: [Probe]
    }

    func testCoverageVectors() throws {
        let cases = try Vectors.load("coverage_cases.json", as: CoverageCase.self)
        XCTAssertFalse(cases.isEmpty)
        for vector in cases {
            let coverage = WeekCoverage(windows: vector.windows)
            XCTAssertEqual(coverage.totalMinutes, vector.totalMinutes, vector.name)
            XCTAssertEqual((0..<7).map { coverage.minutes(onWeekday: $0) }, vector.minutesPerWeekday, vector.name)
            for probe in vector.probes {
                XCTAssertEqual(
                    coverage.contains(minuteOfWeek: probe.minuteOfWeek),
                    probe.covered,
                    "\(vector.name) @ \(probe.minuteOfWeek)"
                )
            }
        }
    }

    // MARK: Evaluation

    private struct EvaluationCase: Decodable {
        struct Expectation: Decodable {
            var activeKinds: [ScheduleKind]
            var activeSlots: [Int]
            var activeScheduleNames: [String]
            var minutesUntilRelease: Int?
            var isContinuous: Bool
            var minutesUntilNextStart: Int?
            var nextScheduleName: String?
            var nextKind: ScheduleKind?
        }

        var name: String
        var policy: Vectors.PolicyFixture
        var minuteOfWeek: Int
        var expect: Expectation
    }

    func testEvaluationVectors() throws {
        let cases = try Vectors.load("evaluation_cases.json", as: EvaluationCase.self)
        XCTAssertFalse(cases.isEmpty)
        for vector in cases {
            let policy = vector.policy.document
            let result = ScheduleEvaluator.evaluate(policy, minuteOfWeek: vector.minuteOfWeek)
            XCTAssertEqual(result.activeKinds, Set(vector.expect.activeKinds), vector.name)
            XCTAssertEqual(result.activeScheduleNames, vector.expect.activeScheduleNames, vector.name)
            XCTAssertEqual(result.minutesUntilRelease, vector.expect.minutesUntilRelease, vector.name)
            XCTAssertEqual(result.isContinuous, vector.expect.isContinuous, vector.name)
            XCTAssertEqual(result.minutesUntilNextStart, vector.expect.minutesUntilNextStart, vector.name)
            XCTAssertEqual(result.nextScheduleName, vector.expect.nextScheduleName, vector.name)
            XCTAssertEqual(result.nextKind, vector.expect.nextKind, vector.name)
            let minute = WeekCoverage.normalize(vector.minuteOfWeek)
            XCTAssertEqual(
                ScheduleEvaluator.activeKinds(policy, minuteOfWeek: minute),
                Set(vector.expect.activeKinds),
                vector.name
            )
            XCTAssertEqual(
                ScheduleEvaluator.activeSlots(policy, minuteOfWeek: minute).sorted(),
                vector.expect.activeSlots,
                vector.name
            )
        }
    }

    // MARK: Strict mode

    private struct StrictCase: Decodable {
        struct Expectation: Decodable {
            var error: String?
            var reasons: [ReductionReason]
            var removedMinutesPerWeek: Int
            var delaySeconds: Double
        }

        var name: String
        var policy: Vectors.PolicyFixture
        var operation: PolicyOperation
        var selectionReduces: Bool
        var listSupersets: [[Int]]
        var expect: Expectation
    }

    func testStrictModeVectors() throws {
        let cases = try Vectors.load("strict_cases.json", as: StrictCase.self)
        XCTAssertFalse(cases.isEmpty)
        for vector in cases {
            let policy = vector.policy.document
            do {
                let assessment = try StrictModeEngine.assess(
                    vector.operation,
                    in: policy,
                    selectionReduces: vector.selectionReduces,
                    relations: ListRelations(vector.listSupersets)
                )
                XCTAssertNil(vector.expect.error, "\(vector.name): expected error \(vector.expect.error ?? "")")
                XCTAssertEqual(assessment.reasons, vector.expect.reasons, vector.name)
                XCTAssertEqual(assessment.removedMinutesPerWeek, vector.expect.removedMinutesPerWeek, vector.name)
                XCTAssertEqual(assessment.delaySeconds, vector.expect.delaySeconds, vector.name)
            } catch let error as PolicyValidationError {
                XCTAssertEqual(error.code, vector.expect.error, vector.name)
            }
        }
    }

    // MARK: Validation

    private struct ValidationCase: Decodable {
        var name: String
        var policy: Vectors.PolicyFixture
        var expectErrorCode: String?
    }

    func testValidationVectors() throws {
        let cases = try Vectors.load("validation_cases.json", as: ValidationCase.self)
        XCTAssertFalse(cases.isEmpty)
        for vector in cases {
            do {
                try PolicyValidator.validate(vector.policy.document)
                XCTAssertNil(vector.expectErrorCode, "\(vector.name): expected \(vector.expectErrorCode ?? "")")
            } catch let error as PolicyValidationError {
                XCTAssertEqual(error.code, vector.expectErrorCode, vector.name)
            }
        }
    }

    // MARK: Activity planning

    private struct PlannerCase: Decodable {
        var name: String
        var policy: Vectors.PolicyFixture
        var activityNames: [String]
    }

    func testPlannerVectors() throws {
        let cases = try Vectors.load("planner_cases.json", as: PlannerCase.self)
        XCTAssertFalse(cases.isEmpty)
        for vector in cases {
            let names = ActivityPlanner.plan(for: vector.policy.document).map(\.activityName)
            XCTAssertEqual(names, vector.activityNames, vector.name)
        }
    }

    // MARK: Policy simulator

    private struct SimulationCase: Decodable {
        var name: String
        var policy: Vectors.PolicyFixture
        var days: [SimulationDay]
        var changes: [SimulationChange]
        var expect: Simulation
    }

    func testSimulationVectors() throws {
        let cases = try Vectors.load("simulation_cases.json", as: SimulationCase.self)
        XCTAssertFalse(cases.isEmpty)
        for vector in cases {
            let result = PolicySimulator.simulate(vector.policy.document, days: vector.days, changes: vector.changes)
            // Compared piece by piece so that a failure says which part differs.
            XCTAssertEqual(result.days, vector.expect.days, "\(vector.name): days")
            XCTAssertEqual(result.totalProtectedMinutes, vector.expect.totalProtectedMinutes, vector.name)
            XCTAssertEqual(result.totalMinutes, vector.expect.totalMinutes, vector.name)
            XCTAssertEqual(result.changes, vector.expect.changes, "\(vector.name): changes")
            XCTAssertEqual(result.notes, vector.expect.notes, "\(vector.name): notes")
            XCTAssertEqual(result.activitiesRequired, vector.expect.activitiesRequired, vector.name)
            XCTAssertEqual(result.activityLimit, vector.expect.activityLimit, vector.name)
        }
    }

    // MARK: Protection integrity

    private struct IntegrityCase: Decodable {
        var name: String
        var facts: IntegrityFacts
        var expect: IntegrityReport
    }

    func testIntegrityVectors() throws {
        let cases = try Vectors.load("integrity_cases.json", as: IntegrityCase.self)
        XCTAssertFalse(cases.isEmpty)
        for vector in cases {
            let report = IntegrityMonitor.assess(vector.facts)
            XCTAssertEqual(report.state, vector.expect.state, "\(vector.name): state")
            XCTAssertEqual(report.intended, vector.expect.intended, "\(vector.name): intended")
            XCTAssertEqual(report.observed, vector.expect.observed, "\(vector.name): observed")
            XCTAssertEqual(report.evidence, vector.expect.evidence, "\(vector.name): evidence")
            XCTAssertEqual(report.findings, vector.expect.findings, "\(vector.name): findings")
        }
    }
}
