import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollvow/core/platform/fake_protection_gateway.dart';
import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/core/utilities/clock.dart';
import 'package:scrollvow/features/accountability/presentation/approval_history_screen.dart';
import 'package:scrollvow/features/protection/presentation/change_flow.dart';
import 'package:scrollvow/features/protection/presentation/protection_controllers.dart';

import '../../support/fixtures.dart';
import '../../support/test_app.dart';

// The codes themselves (RFC 6238, one step either side, never twice) are
// held by the Swift tests. These cover the simulated engine and the screens.

void main() {
  group('the simulated engine', () {
    late ManualClock clock;
    late FakeProtectionGateway gateway;
    const weaken = PolicyChangeRequest.deleteSchedule('office');

    setUp(() {
      clock = ManualClock(Fixtures.mondayMorning);
      gateway = FakeProtectionGateway(now: clock.now)
        ..seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
    });

    test('partner codes replace the PIN only with the PIN', () async {
      await gateway.setAccountabilityPin('482193');
      expect((await gateway.setUpPartnerCodes()).result, PinResult.currentPinRequired);
      expect((await gateway.setUpPartnerCodes(currentPin: '482193')).result, PinResult.success);
      final status = await gateway.getAccountabilityStatus();
      expect(status.isPinSet, isTrue);
      expect(status.usesPartnerCodes, isTrue);
      // The old PIN approves nothing now.
      expect(
        (await gateway.requestPolicyChange(weaken.withPin('482193'))).outcome,
        PolicyChangeOutcome.pinInvalid,
      );
    });

    test('a code approves one change, still with its delay, and never twice', () async {
      await gateway.setUpPartnerCodes();
      // The code used to confirm the setup does not count.
      expect(
        (await gateway.requestPolicyChange(weaken.withPin('135790'))).outcome,
        PolicyChangeOutcome.pinInvalid,
      );
      gateway.nextPartnerCode('246801');
      final approved = await gateway.requestPolicyChange(weaken.withPin('246801'));
      expect(approved.outcome, PolicyChangeOutcome.scheduled);
      final again = await gateway.requestPolicyChange(
        const PolicyChangeRequest.deleteSchedule('sleep').withPin('246801'),
      );
      expect(again.outcome, isNot(PolicyChangeOutcome.scheduled));
    });

    test('cancelling the setup changes nothing', () async {
      gateway.partnerAppCode = null;
      expect((await gateway.setUpPartnerCodes()).result, PinResult.cancelled);
      expect((await gateway.getAccountabilityStatus()).isPinSet, isFalse);
    });

    test('every check goes into the approval history', () async {
      await gateway.setUpPartnerCodes();
      gateway.nextPartnerCode('246801');
      await gateway.requestPolicyChange(weaken.withPin('000000'));
      await gateway.requestPolicyChange(weaken.withPin('246801'));
      final history = await gateway.getPartnerApprovals();
      expect(history.map((entry) => entry.result), [
        PartnerApprovalResult.approved,
        PartnerApprovalResult.refused,
      ]);
      expect(history.every((entry) => entry.byCode), isTrue);
    });
  });

  group('the screens', () {
    testWidgets('a weakening change asks for the partner\'s code', (tester) async {
      final harness = TestHarness();
      addTearDown(harness.dispose);
      harness.gateway.seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
      await harness.gateway.setUpPartnerCodes();
      harness.gateway.nextPartnerCode('246801');
      PolicyChangeResult? result;
      await harness.pumpWidget(
        tester,
        Consumer(
          builder: (context, ref, _) {
            // Read once so the change flow knows the partner uses codes.
            ref.watch(accountabilityProvider);
            return TextButton(
              onPressed: () async => result = await runPolicyChange(
                context,
                ref,
                const PolicyChangeRequest.deleteSchedule('office'),
                description: 'Delete office hours',
              ),
              child: const Text('Weaken'),
            );
          },
        ),
      );

      await tester.tap(find.text('Weaken'));
      await settle(tester);
      await tester.tap(find.text('Schedule the change'));
      await settle(tester);
      expect(find.text('Code from your partner'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '246801');
      await tester.tap(find.text('Continue'));
      await settle(tester);

      expect(result?.outcome, PolicyChangeOutcome.scheduled);
    });

    testWidgets('the approval history lists approvals and wrong attempts', (tester) async {
      final harness = TestHarness();
      addTearDown(harness.dispose);
      harness.gateway.seedActivePolicy(schedules: const [Fixtures.office, Fixtures.sleep]);
      await harness.gateway.setUpPartnerCodes();
      harness.gateway.nextPartnerCode('246801');
      await harness.gateway.requestPolicyChange(
        const PolicyChangeRequest.deleteSchedule('office').withPin('111111'),
      );
      await harness.pumpWidget(tester, const ApprovalHistoryScreen());

      expect(find.text('Wrong'), findsOneWidget);
      expect(find.textContaining('1 with a wrong PIN or code'), findsOneWidget);
    });
  });
}
