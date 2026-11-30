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
import '../../protection/presentation/protection_controllers.dart';
import '../domain/health_presentation.dart';
import 'health_controller.dart';

/// Protection health (VowGuard): what state protection is in, what that
/// judgement rests on, and what to do about anything that is wrong.
///
/// The screen keeps three things apart that are easy to blur: what the plan
/// intends, what ScrollVow can read back of its own settings, and whether iOS
/// has been seen to draw a shield. Only the third is evidence of blocking.
class HealthScreen extends ConsumerWidget {
  const HealthScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final report = ref.watch(healthReportProvider);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: () => context.go(Routes.home),
          icon: const Icon(SvIcons.back),
          tooltip: 'Back',
        ),
        title: const Text('Protection health'),
        actions: [
          IconButton(
            onPressed: () => ref.read(protectionStatusProvider.notifier).refresh(),
            icon: const Icon(SvIcons.refresh),
            tooltip: 'Check protection now',
          ),
        ],
      ),
      body: RefreshIndicator.adaptive(
        onRefresh: () => ref.read(protectionStatusProvider.notifier).refresh(),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            SvSpacing.md,
            SvSpacing.sm,
            SvSpacing.md,
            SvSpacing.xl,
          ),
          children: switch (report) {
            AsyncData(:final value) => _content(context, ref, value),
            AsyncError(:final error) => [
              // The engine could not be asked, so nothing is claimed.
              const SvNotice(
                tone: SvNoticeTone.problem,
                title: 'Unknown',
                message:
                    'ScrollVow could not check its protection engine, so it cannot say what state '
                    'protection is in.',
              ),
              const SizedBox(height: SvSpacing.md),
              SvFailure(
                error: error,
                onRetry: () => ref.read(protectionStatusProvider.notifier).refresh(),
              ),
            ],
            _ => const [SvLoading(label: 'Checking protection')],
          },
        ),
      ),
    );
  }

  List<Widget> _content(BuildContext context, WidgetRef ref, IntegrityReport report) {
    final theme = Theme.of(context);
    final colors = SvStatusColors.of(context);
    final now = ref.watch(clockProvider).now();
    final use24Hour = use24HourTime(context);
    final policy = ref.watch(policyProvider).value;
    final checkedAt = ref.watch(protectionStatusProvider).value?.evaluatedAt;
    final findings = report.orderedFindings;
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    final tone = switch (report.state) {
      IntegrityState.active => theme.colorScheme.primary,
      IntegrityState.scheduled ||
      IntegrityState.idle ||
      IntegrityState.notConfigured => colors.neutral,
      IntegrityState.degraded => colors.attention,
      IntegrityState.awaitingAuthorization ||
      IntegrityState.recoveryRequired ||
      IntegrityState.unavailable => colors.problem,
    };

    return [
      Semantics(
        container: true,
        liveRegion: true,
        label:
            '${HealthPresentation.stateTitle(report.state)}. '
            '${HealthPresentation.stateDetail(report.state)}',
        child: ExcludeSemantics(
          child: SvCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  HealthPresentation.stateTitle(report.state),
                  key: const Key('health-state'),
                  style: theme.textTheme.headlineSmall?.copyWith(color: tone),
                ),
                const SizedBox(height: SvSpacing.xs),
                Text(
                  HealthPresentation.stateDetail(report.state),
                  style: theme.textTheme.bodyLarge,
                ),
              ],
            ),
          ),
        ),
      ),
      const SvSectionHeader('What this rests on'),
      SvCard(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            _EvidenceRow(
              key: const Key('health-intended'),
              icon: SvIcons.schedule,
              label: 'The plan',
              text: HealthPresentation.intended(report),
            ),
            const Divider(indent: SvSpacing.md),
            _EvidenceRow(
              key: const Key('health-observed'),
              icon: SvIcons.verified,
              label: 'ScrollVow’s own records',
              text: HealthPresentation.observed(report.observed),
            ),
            const Divider(indent: SvSpacing.md),
            _EvidenceRow(
              key: const Key('health-evidence'),
              icon: SvIcons.shield,
              label: 'What iOS was seen to do',
              text: HealthPresentation.evidence(report, now: now, use24Hour: use24Hour),
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(SvSpacing.xs, SvSpacing.sm, SvSpacing.xs, 0),
        child: Text(HealthPresentation.evidenceCaption, style: muted),
      ),
      SvSectionHeader(findings.isEmpty ? 'Nothing needs attention' : 'Needs attention'),
      if (findings.isEmpty)
        const SvNotice(
          tone: SvNoticeTone.positive,
          message: 'Every check ScrollVow can make came back as expected.',
        )
      else
        for (final finding in findings)
          Padding(
            padding: const EdgeInsets.only(bottom: SvSpacing.sm),
            child: _FindingNotice(
              finding: finding,
              listName: policy == null ? null : policy.listName,
            ),
          ),
      const SvSectionHeader('Details'),
      SvCard(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            _DetailRow(
              label: 'Shields drawn by iOS',
              value: report.shieldsSeenCount == 0 ? 'None seen yet' : '${report.shieldsSeenCount}',
            ),
            const Divider(indent: SvSpacing.md),
            _DetailRow(
              label: 'Background check last ran',
              value: report.lastExtensionRunAt == null
                  ? 'Not seen yet'
                  : TimeFormat.moment(report.lastExtensionRunAt!, now, use24Hour: use24Hour),
            ),
            const Divider(indent: SvSpacing.md),
            _DetailRow(
              label: 'Schedule boundaries it missed in a row',
              value: '${report.missedBoundaries}',
            ),
            if (checkedAt != null) ...[
              const Divider(indent: SvSpacing.md),
              _DetailRow(
                label: 'Checked',
                value: TimeFormat.moment(checkedAt, now, use24Hour: use24Hour),
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: SvSpacing.md),
      FilledButton.icon(
        key: const Key('health-check-again'),
        onPressed: () => ref.read(protectionStatusProvider.notifier).refresh(),
        icon: const Icon(SvIcons.refresh),
        label: const Text('Check again'),
      ),
      const SizedBox(height: SvSpacing.sm),
      OutlinedButton.icon(
        onPressed: () => ref.read(gatewayProvider).exportDiagnostics(),
        icon: const Icon(SvIcons.share),
        label: const Text('Export diagnostics'),
      ),
      const SizedBox(height: SvSpacing.md),
      Text(
        'Everything on this screen is worked out on this iPhone. Nothing is sent anywhere unless '
        'you export the diagnostics file and share it yourself. See Settings for what to do in '
        'each stuck state.',
        style: muted,
        textAlign: TextAlign.center,
      ),
    ];
  }
}

class _EvidenceRow extends StatelessWidget {
  const _EvidenceRow({super.key, required this.icon, required this.label, required this.text});

  final IconData icon;
  final String label;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.all(SvSpacing.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(
              child: Icon(icon, size: 22, color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(width: SvSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(text, style: theme.textTheme.bodyMedium),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: SvSpacing.md, vertical: 12),
        child: Row(
          children: [
            Expanded(child: Text(label, style: theme.textTheme.bodyMedium)),
            const SizedBox(width: SvSpacing.md),
            Text(
              value,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One finding, with the button that deals with it.
class _FindingNotice extends ConsumerWidget {
  const _FindingNotice({required this.finding, this.listName});

  final IntegrityFinding finding;
  final String Function(int slot)? listName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final wording = HealthPresentation.finding(finding, listName: listName);
    final label = wording.actionLabel;
    return SvNotice(
      tone: switch (finding.severity) {
        FindingSeverity.critical => SvNoticeTone.problem,
        FindingSeverity.warning => SvNoticeTone.caution,
        FindingSeverity.info => SvNoticeTone.info,
      },
      message: wording.message,
      action: label == null || finding.action == FindingAction.noAction
          ? null
          : TextButton(
              onPressed: () => runFindingAction(context, ref, finding),
              child: Text(label),
            ),
    );
  }
}
