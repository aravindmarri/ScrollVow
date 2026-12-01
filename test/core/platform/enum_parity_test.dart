import 'package:flutter_test/flutter_test.dart';
import 'package:scrollvow/core/platform/generated/protection_api.g.dart' as pg;
import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/features/schedules/domain/schedule_models.dart';

// PigeonProtectionGateway converts enums between the generated DTOs and the
// domain models by index. That is only correct while the two declarations
// list the same names in the same order, which is exactly what this checks.
// Add a value to one side and forget the other, and this fails.

void _expectSameNames(List<Enum> domain, List<Enum> dto) {
  expect(
    domain.map((value) => value.name).toList(),
    dto.map((value) => value.name).toList(),
    reason: '${domain.first.runtimeType} and ${dto.first.runtimeType} have drifted apart',
  );
}

void main() {
  test('domain enums match the Pigeon DTO enums, name for name and in order', () {
    _expectSameNames(AuthorizationState.values, pg.AuthorizationStateDto.values);
    _expectSameNames(SelectionOutcome.values, pg.SelectionOutcomeDto.values);
    _expectSameNames(ScheduleKind.values, pg.ScheduleKindDto.values);
    _expectSameNames(PolicyOperationKind.values, pg.PolicyOperationKindDto.values);
    _expectSameNames(ReductionReason.values, pg.ReductionReasonDto.values);
    _expectSameNames(PolicyChangeOutcome.values, pg.PolicyChangeOutcomeDto.values);
    _expectSameNames(ProtectionState.values, pg.ProtectionStateDto.values);
    _expectSameNames(PinResult.values, pg.PinResultDto.values);
    _expectSameNames(ProtectionEventType.values, pg.ProtectionEventTypeDto.values);
    _expectSameNames(AIAvailabilityState.values, pg.AIAvailabilityStateDto.values);
    _expectSameNames(DiagnosticLevel.values, pg.DiagnosticLevelDto.values);
    _expectSameNames(IntegrityState.values, pg.IntegrityStateDto.values);
    _expectSameNames(ObservedState.values, pg.ObservedStateDto.values);
    _expectSameNames(EvidenceLevel.values, pg.EvidenceLevelDto.values);
    _expectSameNames(FindingSeverity.values, pg.FindingSeverityDto.values);
    _expectSameNames(FindingAction.values, pg.FindingActionDto.values);
    _expectSameNames(VowMode.values, pg.VowModeDto.values);
    _expectSameNames(VowState.values, pg.VowStateDto.values);
    _expectSameNames(ChangeEvent.values, pg.ChangeEventDto.values);
  });
}
