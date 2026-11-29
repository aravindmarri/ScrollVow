import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:scrollvow/features/protection/domain/strict_policy.dart';
import 'package:scrollvow/features/schedules/domain/schedule_evaluator.dart';
import 'package:scrollvow/features/schedules/domain/schedule_models.dart';
import 'package:scrollvow/features/schedules/domain/schedule_validator.dart';
import 'package:scrollvow/features/schedules/domain/week_coverage.dart';

// Replays the vectors in test_vectors/. The native Swift test suite replays
// exactly the same files (ios/Shared/Tests/ScrollVowCoreTests/
// SharedVectorTests.swift), which is what keeps the Dart and Swift
// implementations of the schedule and strict-mode rules identical.
//
// Regenerate the vectors with: python tool/vectors/generate_vectors.py

List<Map<String, Object?>> _load(String name) {
  final file = File('test_vectors/$name');
  final decoded = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
  return [for (final entry in decoded['cases']! as List<Object?>) (entry! as Map<String, Object?>)];
}

Map<String, Object?> _map(Object? value) =>
    (value! as Map<Object?, Object?>).cast<String, Object?>();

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
        final result = ScheduleEvaluator.evaluate(
          policy.schedules,
          activated: policy.activated,
          minuteOfWeek: vector['minuteOfWeek']! as int,
        );

        expect(
          result.activeKinds.map((kind) => kind.name).toSet(),
          (expected['activeKinds']! as List<Object?>).toSet(),
        );
        expect(result.activeScheduleNames, expected['activeScheduleNames']);
        expect(result.minutesUntilRelease, expected['minutesUntilRelease']);
        expect(result.isContinuous, expected['isContinuous']);
        expect(result.minutesUntilNextStart, expected['minutesUntilNextStart']);
        expect(result.nextScheduleName, expected['nextScheduleName']);
        expect(result.nextKind?.name, expected['nextKind']);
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
            selectionReduces: vector['selectionReduces']! as bool,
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
        final policy = PolicyRules.fromJson(_map(vector['policy']));
        String? errorCode;
        try {
          ScheduleValidator.validatePolicy(
            policy.schedules,
            cooldownMinutes: policy.cooldownMinutes,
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
        expect(ActivityPlanner.plan(policy.schedules), vector['activityNames']);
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
    ]) {
      expect(_load(name), isNotEmpty, reason: name);
    }
  });
}
