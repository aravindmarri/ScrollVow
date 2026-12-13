import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../app/routes.dart';
import '../../../core/platform/protection_models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utilities/time_format.dart';
import '../../../shared/widgets/schedule_inputs.dart';
import '../../../shared/widgets/sv_widgets.dart';

/// Every time the partner's approval was asked for, newest first.
final partnerApprovalsProvider = FutureProvider.autoDispose<List<PartnerApproval>>(
  (ref) => ref.watch(gatewayProvider).getPartnerApprovals(),
);

/// What a change was, in words a partner would recognise.
String approvalSubject(PolicyOperationKind? kind) => switch (kind) {
  null => 'Checking the PIN or code',
  PolicyOperationKind.upsertSchedule => 'Changing a schedule',
  PolicyOperationKind.deleteSchedule => 'Deleting a schedule',
  PolicyOperationKind.setStrictMode => 'Turning strict mode off',
  PolicyOperationKind.setCooldownMinutes => 'Shortening the change delay',
  PolicyOperationKind.setDenyAppRemoval => 'Allowing app deletion',
  PolicyOperationKind.commitSelectionDraft => 'Taking items off a blocked list',
  PolicyOperationKind.removeAccountabilityPin => 'Removing the partner',
  PolicyOperationKind.resetAccountabilityPin => 'Resetting the partner',
  PolicyOperationKind.upsertSelectionList => 'Changing a blocked list',
  PolicyOperationKind.deleteSelectionList => 'Deleting a blocked list',
  PolicyOperationKind.upsertVow => 'Changing a vow',
  PolicyOperationKind.commitVow => 'Making a vow',
  PolicyOperationKind.endVow => 'Ending a vow early',
  PolicyOperationKind.deleteVow => 'Deleting a vow',
  PolicyOperationKind.upsertBudget => 'Raising a daily limit',
  PolicyOperationKind.deleteBudget => 'Removing a daily limit',
};

/// The partner's record: what they approved, and wrong attempts made
/// without them. Nothing here holds a PIN or a code.
class ApprovalHistoryScreen extends ConsumerWidget {
  const ApprovalHistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final approvals = ref.watch(partnerApprovalsProvider);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: () => context.go(Routes.settings),
          icon: const Icon(SvIcons.back),
          tooltip: 'Back',
        ),
        title: const Text('Approval history'),
      ),
      body: switch (approvals) {
        AsyncData(:final value) => _ApprovalList(approvals: value),
        AsyncError(:final error) => Padding(
          padding: const EdgeInsets.all(SvSpacing.md),
          child: SvFailure(error: error, onRetry: () => ref.invalidate(partnerApprovalsProvider)),
        ),
        _ => const SvLoading(label: 'Loading the approval history'),
      },
    );
  }
}

class _ApprovalList extends ConsumerWidget {
  const _ApprovalList({required this.approvals});

  final List<PartnerApproval> approvals;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final status = SvStatusColors.of(context);
    final now = ref.watch(clockProvider).now();
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final refused = approvals
        .where((entry) => entry.result != PartnerApprovalResult.approved)
        .length;

    return ListView(
      padding: const EdgeInsets.fromLTRB(SvSpacing.md, SvSpacing.sm, SvSpacing.md, SvSpacing.xl),
      children: [
        SvNotice(
          message: approvals.isEmpty
              ? 'Nothing yet. Each time your partner\'s PIN or code is asked for, it is recorded '
                    'here, on this iPhone only.'
              : '${approvals.length} ${approvals.length == 1 ? 'request' : 'requests'} recorded, '
                    '$refused with a wrong PIN or code. Show this to your partner whenever they ask: '
                    'it is how they can see what they agreed to.',
        ),
        const SizedBox(height: SvSpacing.sm),
        for (final entry in approvals)
          Padding(
            padding: const EdgeInsets.only(bottom: SvSpacing.sm),
            child: SvCard(
              padding: EdgeInsets.zero,
              child: ListTile(
                title: Text(approvalSubject(entry.kind)),
                subtitle: Text(
                  '${TimeFormat.moment(entry.at, now, use24Hour: use24HourTime(context))} · '
                  '${entry.byCode ? 'code' : 'PIN'}',
                  style: muted,
                ),
                trailing: SvPill(
                  label: switch (entry.result) {
                    PartnerApprovalResult.approved => 'Approved',
                    PartnerApprovalResult.refused => 'Wrong',
                    PartnerApprovalResult.lockedOut => 'Locked',
                  },
                  color: entry.result == PartnerApprovalResult.approved
                      ? theme.colorScheme.primary
                      : status.attention,
                ),
              ),
            ),
          ),
        Text(
          'An approval lets a change be requested; it still waits for its delay. The latest '
          '100 are kept.',
          style: muted,
        ),
      ],
    );
  }
}
