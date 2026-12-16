import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart';

import '../../../app/providers.dart';
import '../../../core/platform/protection_models.dart';
import '../../protection/presentation/protection_controllers.dart';
import '../../settings/presentation/preferences_controller.dart';
import '../domain/deterministic_insights.dart';
import '../domain/insights_data.dart';
import '../domain/statistics.dart';
import '../domain/vow_sense.dart';

/// Everything the Insights tab shows, assembled from the mirrored policy and
/// recorded history.
final insightsProvider = FutureProvider<InsightsData>((ref) async {
  final policy = await ref.watch(policyProvider.future);
  // Recompute after each reconciliation, which is when history is imported.
  ref.watch(protectionStatusProvider);
  final repository = ref.watch(repositoryProvider);
  final clock = ref.watch(clockProvider);

  final days = await repository.recentSummaries();
  return InsightsData(
    now: clock.now(),
    schedules: policy.schedules,
    isActivated: policy.isActivated,
    strictMode: policy.strictMode,
    cooldownMinutes: policy.cooldownMinutes,
    blockedItems: policy.selection,
    // A draft's schedules are planned for nothing.
    configuredMinutesPerWeekday: Statistics.configuredMinutesPerWeekday(policy.rules.liveSchedules),
    recentDays: days,
  );
});

/// VowSense: patterns in the last four weeks of what this phone recorded.
/// Plain counting; no model is involved and nothing leaves the device.
final vowSenseProvider = FutureProvider<VowSenseReport>((ref) async {
  final data = await ref.watch(insightsProvider.future);
  final policy = await ref.watch(policyProvider.future);
  final repository = ref.watch(repositoryProvider);
  final gateway = ref.watch(gatewayProvider);

  final since = DateTime(data.now.year, data.now.month, data.now.day - VowSense.windowDays);
  final taps = await repository.shieldDismissalsSince(since);
  final changes = await gateway.getChangeHistory();
  return VowSense.analyse(
    VowSenseInput(
      now: data.now,
      shieldDismissals: taps,
      changes: changes,
      recentDays: data.recentDays,
      liveSchedules: policy.rules.liveSchedules,
      strictMode: policy.strictMode,
      cooldownMinutes: policy.cooldownMinutes,
    ),
  );
});

/// A weekly summary: always the deterministic text, plus generated text when
/// the on-device model produced something that survived the grounding check.
@immutable
class WeeklySummary {
  const WeeklySummary({required this.deterministic, this.generated, this.generationNote});

  final String deterministic;

  /// Written by the on-device model from [InsightsData.facts] only.
  final String? generated;

  /// Why there is no generated text, when the user asked for one.
  final String? generationNote;
}

class WeeklySummaryController extends AsyncNotifier<WeeklySummary> {
  @override
  Future<WeeklySummary> build() async {
    final data = await ref.watch(insightsProvider.future);
    return WeeklySummary(deterministic: DeterministicInsights.weeklySummary(data));
  }

  /// Asks the on-device model for a summary. Never runs on its own: the user
  /// taps for it, so no inference happens in the background.
  Future<void> generate() async {
    final gateway = ref.read(gatewayProvider);
    final logger = ref.read(loggerProvider);
    final data = await ref.read(insightsProvider.future);
    final goal = ref.read(preferencesProvider).value?.goalText;
    final base = DeterministicInsights.weeklySummary(data);

    GeneratedText result;
    try {
      result = await gateway.generateLocalInsights(
        facts: data.facts,
        periodLabel: 'This week',
        goal: goal,
      );
    } on Object catch (error) {
      logger.failure('ai', 'weekly summary', error);
      result = const GeneratedText(
        success: false,
        message: 'The on-device model could not be reached.',
      );
    }
    if (!ref.mounted) return;
    state = AsyncData(
      WeeklySummary(
        deterministic: base,
        generated: result.success && result.text.isNotEmpty ? result.text : null,
        generationNote: result.success ? null : (result.message ?? 'No summary was generated.'),
      ),
    );
  }
}

final weeklySummaryProvider = AsyncNotifierProvider<WeeklySummaryController, WeeklySummary>(
  WeeklySummaryController.new,
);
