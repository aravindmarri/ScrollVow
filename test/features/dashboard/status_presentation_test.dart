import 'package:flutter_test/flutter_test.dart';
import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/features/dashboard/domain/status_presentation.dart';
import 'package:scrollvow/features/schedules/domain/schedule_models.dart';

final _now = DateTime(2026, 3, 2, 10);

ProtectionStatus _status(
  ProtectionState state, {
  List<String> issues = const [],
  List<String> names = const [],
  DateTime? releaseAt,
  DateTime? nextStartAt,
  String? nextName,
  bool continuous = false,
  bool hold = false,
  int blocked = 4,
}) => ProtectionStatus(
  state: state,
  evaluatedAt: _now,
  activeKinds: names.isEmpty ? const [] : const [ScheduleKind.office],
  activeScheduleNames: names,
  isContinuous: continuous,
  issues: issues,
  conservativeHold: hold,
  applicationCount: blocked,
  releaseAt: releaseAt,
  nextStartAt: nextStartAt,
  nextScheduleName: nextName,
);

StatusPresentation _present(ProtectionStatus status) =>
    StatusPresentation.of(status, now: _now, use24Hour: false);

void main() {
  group('the protected presentation is reserved for verified active protection', () {
    test('only the active state is ever shown as protected', () {
      for (final state in ProtectionState.values) {
        final tone = _present(_status(state)).tone;
        expect(
          tone == StatusTone.protected,
          state == ProtectionState.active,
          reason: '${state.name} was shown as ${tone.name}',
        );
      }
    });

    test('missing authorization is a problem, not a quiet state', () {
      final presentation = _present(_status(ProtectionState.authorizationRequired));
      expect(presentation.tone, StatusTone.problem);
      expect(presentation.title, 'Access needed');
      expect(presentation.detail, contains('nothing is being blocked'));
    });

    test('a degraded setup asks for attention', () {
      final presentation = _present(_status(ProtectionState.degraded));
      expect(presentation.tone, StatusTone.attention);
      expect(presentation.title, 'Needs attention');
    });

    test('a configuration error is a problem', () {
      final presentation = _present(_status(ProtectionState.configurationError));
      expect(presentation.tone, StatusTone.problem);
      expect(presentation.detail, contains('left in place'));
    });

    test('scheduled and inactive are neutral', () {
      expect(_present(_status(ProtectionState.scheduled)).tone, StatusTone.neutral);
      expect(_present(_status(ProtectionState.inactive)).tone, StatusTone.neutral);
    });
  });

  group('wording', () {
    test('active with a release time', () {
      final presentation = _present(
        _status(
          ProtectionState.active,
          names: ['Office hours'],
          releaseAt: DateTime(2026, 3, 2, 17),
        ),
      );
      expect(presentation.title, 'Protected');
      expect(presentation.detail, 'Office hours until 5:00 PM.');
      expect(presentation.footnote, contains('4 items are blocked'));
      expect(presentation.footnote, contains('no override'));
    });

    test('active with two schedules', () {
      final presentation = _present(
        _status(
          ProtectionState.active,
          names: ['Night shift', 'Sleep'],
          releaseAt: DateTime(2026, 3, 3, 7),
        ),
      );
      expect(presentation.detail, 'Night shift and Sleep until Tue 7:00 AM.');
    });

    test('active around the clock', () {
      final presentation = _present(
        _status(ProtectionState.active, names: ['Always'], continuous: true),
      );
      expect(presentation.detail, 'Always, around the clock.');
    });

    test('active only because of clock caution makes no time claim', () {
      final presentation = _present(_status(ProtectionState.active, names: [], hold: true));
      expect(presentation.detail, contains('clock or time zone'));
    });

    test('a single blocked item is singular', () {
      final presentation = _present(
        _status(
          ProtectionState.active,
          names: ['Sleep'],
          releaseAt: DateTime(2026, 3, 2, 12),
          blocked: 1,
        ),
      );
      expect(presentation.footnote, contains('1 item is blocked'));
    });

    test('scheduled names the next window', () {
      final presentation = _present(
        _status(
          ProtectionState.scheduled,
          nextStartAt: DateTime(2026, 3, 2, 23),
          nextName: 'Sleep',
        ),
      );
      expect(presentation.detail, 'Sleep starts 11:00 PM (in 13 h).');
      expect(presentation.footnote, 'Nothing is blocked right now.');
    });
  });

  group('issues', () {
    test('blocking issues come first and carry the right action', () {
      final issues = StatusPresentation.issues(
        _status(
          ProtectionState.degraded,
          issues: ['time_zone_grace', 'selection_empty', 'monitoring_failed'],
        ),
      );
      expect(issues.map((issue) => issue.code), [
        'selection_empty',
        'monitoring_failed',
        'time_zone_grace',
      ]);
      expect(issues[0].action, IssueAction.chooseApps);
      expect(issues[1].action, IssueAction.reregister);
      expect(issues[2].blocking, isFalse);
    });

    test('authorization and recovery actions', () {
      final authorization = StatusPresentation.issues(
        _status(ProtectionState.authorizationRequired, issues: ['authorization_required']),
      );
      expect(authorization.single.action, IssueAction.authorize);

      final corrupt = StatusPresentation.issues(
        _status(ProtectionState.configurationError, issues: ['policy_corrupt']),
      );
      expect(corrupt.single.action, IssueAction.recover);
    });

    test('a voided selection asks the user to choose again', () {
      final issue = StatusPresentation.issues(
        _status(ProtectionState.degraded, issues: ['selection_voided']),
      ).single;
      expect(issue.action, IssueAction.chooseApps);
      expect(issue.message, contains('Choose what to block again'));
    });

    test('duplicates and unknown codes are dropped', () {
      final issues = StatusPresentation.issues(
        _status(
          ProtectionState.degraded,
          issues: ['monitoring_failed', 'monitoring_not_registered', 'something_new'],
        ),
      );
      expect(issues, hasLength(1));
    });

    test('clock caution is informational', () {
      final issue = StatusPresentation.issues(
        _status(ProtectionState.active, issues: ['clock_suspicious']),
      ).single;
      expect(issue.blocking, isFalse);
      expect(issue.action, IssueAction.none);
    });
  });
}
