import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:scrollvow/features/protection/domain/integrity.dart';
import 'package:scrollvow/features/protection/domain/policy_simulator.dart';
import 'package:scrollvow/features/protection/domain/strict_policy.dart';
import 'package:scrollvow/features/schedules/domain/schedule_evaluator.dart';
import 'package:scrollvow/features/schedules/domain/schedule_models.dart';
import 'package:scrollvow/features/schedules/domain/schedule_validator.dart';
import 'package:scrollvow/features/schedules/domain/week_coverage.dart';
import 'package:scrollvow/features/vows/domain/vow_engine.dart';

// Replays the vectors in test_vectors/. The native Swift test suite replays
// exactly the same files (ios/Shared/Tests/ScrollVowCoreTests/
// SharedVectorTests.swift), which is what keeps the Dart and Swift
// implementations of the schedule, strict-mode, simulation and integrity
// rules identical.
//
// Regenerate the vectors with: python tool/vectors/generate_vectors.py

List<Map<String, Object?>> _load(String name) {
  final file = File('test_vectors/$name');
  final decoded = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
  return [for (final entry in decoded['cases']! as List<Object?>) (entry! as Map<String, Object?>)];
}

Map<String, Object?> _map(Object? value) =>
    (value! as Map<Object?, Object?>).cast<String, Object?>();

/// "Today" in the vectors: Monday 2 March 2026 as a day number.
const int _vectorToday = 20514;

void _expectEvaluation(WeekEvaluation result, Map<String, Object?> expected, String where) {
  expect(
    result.activeKinds.map((kind) => kind.name).toSet(),
    (expected['activeKinds']! as List<Object?>).toSet(),
    reason: where,
  );
  expect(result.activeScheduleNames, expected['activeScheduleNames'], reason: where);
  expect(result.minutesUntilRelease, expected['minutesUntilRelease'], reason: where);
  expect(result.isContinuous, expected['isContinuous'], reason: where);
  expect(result.minutesUntilNextStart, expected['minutesUntilNextStart'], reason: where);
  expect(result.nextScheduleName, expected['nextScheduleName'], reason: where);
  expect(result.nextKind?.name, expected['nextKind'], reason: where);
}

/// The vectors write an absent value as `null`; the Dart models leave it out.
Map<String, Object?> _withoutNulls(Map<String, Object?> map) => {
  for (final entry in map.entries)
    if (entry.value != null) entry.key: entry.value,
};

void main() {
  group('coverage vectors', () {
    for (final vector in _load('coverage_cases.json')) {
      test(vector['name']! as String, () {
        final windows = [
          for (final window in vector['windows']! as List<Object?>)
            ScheduleWindow.fromJson(_map(window)),
        ];
        final coverage = WeekCoverage.ofWindows(windows);

        expect(coverage.totalMinutes, vector['totalMinutes']);
        expect([
          for (var day = 0; day < 7; day++) coverage.minutesOnWeekday(day),
        ], vector['minutesPerWeekday']);
        for (final probe in vector['probes']! as List<Object?>) {
          final entry = _map(probe);
          expect(
            coverage.contains(entry['minuteOfWeek']! as int),
            entry['covered'],
            reason: 'minute ${entry['minuteOfWeek']}',
          );
        }
      });
    }
  });

  group('evaluation vectors', () {
    for (final vector in _load('evaluation_cases.json')) {
      test(vector['name']! as String, () {
        final policy = PolicyRules.fromJson(_map(vector['policy']));
        final expected = _map(vector['expect']);
        final day = vector['day'] as int?;
        if (day != null) {
          // A calendar case, with vows: what enforces.
          final minuteOfDay = vector['minuteOfDay']! as int;
          _expectEvaluation(
            ScheduleEvaluator.evaluateOn(policy, day: day, minuteOfDay: minuteOfDay),
            expected,
            'on day $day',
          );
          expect(
            ScheduleEvaluator.activeSlotsOn(policy, day: day, minuteOfDay: minuteOfDay),
            expected['activeSlots'],
          );
          return;
        }
        final minuteOfWeek = vector['minuteOfWeek']! as int;
        _expectEvaluation(
          ScheduleEvaluator.evaluate(
            policy.schedules,
            activated: policy.activated,
            minuteOfWeek: minuteOfWeek,
          ),
          expected,
          'weekly',
        );
        // The calendar evaluation, which is what enforces, must give the
        // weekly answer for a policy without vows on any matching day.
        final normalized = WeekCoverage.normalize(minuteOfWeek);
        for (final week in const [0, 10]) {
          final calendarDay = _vectorToday + week * 7 + normalized ~/ WeekCoverage.minutesPerDay;
          final minuteOfDay = normalized % WeekCoverage.minutesPerDay;
          _expectEvaluation(
            ScheduleEvaluator.evaluateOn(policy, day: calendarDay, minuteOfDay: minuteOfDay),
            expected,
            'on day $calendarDay',
          );
          expect(
            ScheduleEvaluator.activeSlotsOn(policy, day: calendarDay, minuteOfDay: minuteOfDay),
            expected['activeSlots'],
          );
        }
        // Which blocked lists should be shielded at that minute.
        expect(
          ScheduleEvaluator.activeSlots(
            policy.schedules,
            activated: policy.activated,
            minuteOfWeek: minuteOfWeek,
          ),
          expected['activeSlots'],
        );
      });
    }
  });

  group('strict-mode vectors', () {
    for (final vector in _load('strict_cases.json')) {
      test(vector['name']! as String, () {
        final policy = PolicyRules.fromJson(_map(vector['policy']));
        final operation = StrictOperation.fromJson(_map(vector['operation']));
        final expected = _map(vector['expect']);
        final expectedError = expected['error'] as String?;

        ChangeAssessment? assessment;
        String? errorCode;
        try {
          assessment = StrictPolicy.assess(
            operation,
            policy,
            today: vector['today']! as int,
            selectionReduces: vector['selectionReduces']! as bool,
            listSupersets: [
              for (final pair in vector['listSupersets']! as List<Object?>)
                (pair! as List<Object?>).cast<int>(),
            ],
          );
        } on ScheduleValidationException catch (error) {
          errorCode = error.code;
        }

        expect(errorCode, expectedError);
        if (expectedError == null) {
          expect(assessment!.reasons.map((reason) => reason.name).toList(), expected['reasons']);
          expect(assessment.removedMinutesPerWeek, expected['removedMinutesPerWeek']);
          expect(assessment.delaySeconds, expected['delaySeconds']);
        }
      });
    }
  });

  group('validation vectors', () {
    for (final vector in _load('validation_cases.json')) {
      test(vector['name']! as String, () {
        String? errorCode;
        try {
          // Reading the policy is part of it: an unknown vow mode is refused
          // as the document is read, as the native decoder refuses it.
          final policy = PolicyRules.fromJson(_map(vector['policy']));
          ScheduleValidator.validatePolicy(
            policy.schedules,
            cooldownMinutes: policy.cooldownMinutes,
            lists: policy.selectionLists,
            vows: policy.vows,
            budgets: policy.budgets,
          );
        } on ScheduleValidationException catch (error) {
          errorCode = error.code;
        }
        expect(errorCode, vector['expectErrorCode']);
      });
    }
  });

  group('activity planner vectors', () {
    for (final vector in _load('planner_cases.json')) {
      test(vector['name']! as String, () {
        final policy = PolicyRules.fromJson(_map(vector['policy']));
        expect(
          ActivityPlanner.activityNames(
            policy.liveSchedules,
            hasBudgets: policy.budgets.isNotEmpty,
          ),
          vector['activityNames'],
        );
      });
    }
  });

  group('simulation vectors', () {
    for (final vector in _load('simulation_cases.json')) {
      test(vector['name']! as String, () {
        final policy = PolicyRules.fromJson(_map(vector['policy']));
        final days = [
          for (final day in vector['days']! as List<Object?>) SimulationDay.fromJson(_map(day)),
        ];
        final changes = [
          for (final change in vector['changes']! as List<Object?>)
            SimulationChange.fromJson(_map(change)),
        ];
        final expected = _map(vector['expect']);

        final result = PolicySimulator.simulate(policy, days, changes);

        expect([for (final day in result.days) day.toJson()], expected['days']);
        expect(result.totalProtectedMinutes, expected['totalProtectedMinutes']);
        expect(result.totalMinutes, expected['totalMinutes']);
        expect([for (final marker in result.changes) marker.toJson()], expected['changes']);
        expect(
          [for (final note in result.notes) note.toJson()],
          [for (final note in expected['notes']! as List<Object?>) _withoutNulls(_map(note))],
        );
        expect(result.activitiesRequired, expected['activitiesRequired']);
        expect(result.activityLimit, expected['activityLimit']);
      });
    }
  });

  group('vow vectors', () {
    for (final vector in _load('vow_cases.json')) {
      test(vector['name']! as String, () {
        final policy = PolicyRules.fromJson(_map(vector['policy']));
        final today = vector['today']! as int;
        final pending = [
          for (final entry in vector['pending']! as List<Object?>)
            (
              _map(entry)['targetKey']! as String,
              StrictOperationKind.fromName(_map(entry)['kind']! as String),
            ),
        ];
        final expected = _map(vector['expect']);

        expect({
          for (final vow in policy.vows)
            vow.id: VowEngine.state(vow, policy, today: today, pending: pending).name,
        }, expected['states']);

        final settled = VowEngine.settling(policy, today: today);
        final expectedSettled = expected['settled'];
        if (expectedSettled == null) {
          expect(settled, isNull, reason: 'nothing should settle');
        } else {
          final want = PolicyRules.fromJson(_map(expectedSettled));
          expect(settled, isNotNull);
          expect(settled!.schedules, want.schedules, reason: 'schedules left');
          expect(settled.vows, want.vows, reason: 'vows after settling');
        }
      });
    }
  });

  group('integrity vectors', () {
    for (final vector in _load('integrity_cases.json')) {
      test(vector['name']! as String, () {
        final expected = _map(vector['expect']);

        final report = IntegrityMonitor.assess(IntegrityFacts.fromJson(_map(vector['facts'])));

        expect(report.state.name, expected['state']);
        expect(report.intended, expected['intended']);
        expect(report.observed.name, expected['observed']);
        expect(report.evidence.name, expected['evidence']);
        expect(report.findings, [
          for (final finding in expected['findings']! as List<Object?>)
            IntegrityFinding.fromJson(_map(finding)),
        ]);
      });
    }
  });

  test('every vector file is present and non-empty', () {
    for (final name in const [
      'coverage_cases.json',
      'evaluation_cases.json',
      'strict_cases.json',
      'validation_cases.json',
      'planner_cases.json',
      'simulation_cases.json',
      'integrity_cases.json',
      'vow_cases.json',
    ]) {
      expect(_load(name), isNotEmpty, reason: name);
    }
  });
}
