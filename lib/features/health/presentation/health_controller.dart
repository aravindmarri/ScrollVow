import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/platform/protection_models.dart';
import '../../../shared/widgets/sv_widgets.dart';
import '../../protection/presentation/change_flow.dart';
import '../../protection/presentation/protection_controllers.dart';
import '../../protection/presentation/recovery.dart';

/// Protection health: the engine's integrity report, plus the two things only
/// the Flutter layer can know, which are about its own database.
///
/// Nothing here judges protection. The engine's report is passed through and
/// at most two findings are appended to it.
final healthReportProvider = Provider<AsyncValue<IntegrityReport>>((ref) {
  final status = ref.watch(protectionStatusProvider);
  final historyRebuilt = ref.watch(databaseRecoveredProvider);
  final mirroredVersion = ref.watch(policyProvider).value?.version;

  return status.whenData((value) {
    final extra = <IntegrityFinding>[
      if (historyRebuilt)
        const IntegrityFinding(code: IntegrityCode.historyRebuilt, severity: FindingSeverity.info),
      // The copy of the plan kept for recovery lags behind the engine.
      if (mirroredVersion != null && mirroredVersion != value.policyVersion)
        const IntegrityFinding(
          code: IntegrityCode.mirrorBehind,
          severity: FindingSeverity.warning,
          action: FindingAction.reconcile,
        ),
    ];
    if (extra.isEmpty) return value.integrity;
    return value.integrity.copyWith(findings: [...value.integrity.findings, ...extra]);
  });
});

/// Does what a finding offers to do. Every branch asks the engine; none of
/// them changes protection on its own.
Future<void> runFindingAction(BuildContext context, WidgetRef ref, IntegrityFinding finding) async {
  final gateway = ref.read(gatewayProvider);
  final logger = ref.read(loggerProvider);
  final status = ref.read(protectionStatusProvider.notifier);

  try {
    switch (finding.action) {
      case FindingAction.noAction:
        return;
      case FindingAction.authorize:
        await ref.read(authorizationProvider.notifier).request();
      case FindingAction.chooseApps:
        await runSelectionChange(context, ref, slot: finding.slot ?? SelectionList.mainSlot);
      case FindingAction.reregister:
        await gateway.registerSchedules();
        await status.refresh();
      case FindingAction.restore:
        await runConfigurationRecovery(context, ref);
      case FindingAction.reconcile:
        await status.refresh();
      case FindingAction.openSettings:
        final opened = await gateway.openSystemSettings();
        if (!opened && context.mounted) {
          showSvSnack(context, 'Settings could not be opened. Open the Settings app yourself.');
        }
      case FindingAction.exportDiagnostics:
        await gateway.exportDiagnostics();
    }
  } on Object catch (error) {
    logger.failure('health', 'action ${finding.action.name}', error);
    if (context.mounted) showSvSnack(context, SvFailure.describe(error));
  }
}
