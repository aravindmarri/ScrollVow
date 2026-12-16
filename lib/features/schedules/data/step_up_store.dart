import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/database/app_database.dart';
import '../../../core/platform/protection_models.dart';
import '../../protection/presentation/protection_controllers.dart';
import '../domain/schedule_models.dart';
import '../domain/step_up.dart';

/// Step-up plans, kept on this phone with the other preferences.
class StepUpStore {
  StepUpStore(this.database);

  final AppDatabase database;
  static const String _key = 'step-up-plans';

  Future<List<StepUpPlan>> plans() async => StepUp.decode(await database.readConfiguration(_key));

  Future<void> save(List<StepUpPlan> plans) =>
      database.writeConfiguration(_key, StepUp.encode(plans));

  Future<void> put(StepUpPlan plan) async {
    final others = [
      for (final existing in await plans())
        if (existing.scheduleId != plan.scheduleId) existing,
    ];
    await save([...others, plan]);
  }

  Future<void> remove(String scheduleId) async => save([
    for (final existing in await plans())
      if (existing.scheduleId != scheduleId) existing,
  ]);
}

final stepUpStoreProvider = Provider<StepUpStore>(
  (ref) => StepUpStore(ref.watch(databaseProvider)),
);

final stepUpPlansProvider = FutureProvider.autoDispose<List<StepUpPlan>>(
  (ref) => ref.watch(stepUpStoreProvider).plans(),
);

/// Applies the steps that are due. Run at start-up and on every return to
/// the foreground. Each step is an ordinary change through the engine, so it
/// is recorded in the change history like any other.
Future<int> applyDueStepUps(WidgetRef ref) async {
  final store = ref.read(stepUpStoreProvider);
  final plans = await store.plans();
  if (plans.isEmpty) return 0;
  final policy = await ref.read(policyProvider.future);
  final today = LocalDay.of(ref.read(clockProvider).now());
  final controller = ref.read(policyProvider.notifier);
  var applied = 0;
  final kept = <StepUpPlan>[];
  for (final plan in plans) {
    final schedule = policy.schedules.where((item) => item.id == plan.scheduleId).firstOrNull;
    // The schedule was deleted: so is its plan.
    if (schedule == null) continue;
    final outcome = StepUp.catchUp(schedule, plan, today);
    if (outcome.steps == 0) {
      kept.add(plan);
      continue;
    }
    final grown = outcome.schedule;
    if (grown == null) {
      kept.add(plan.afterSteps(outcome.steps));
      continue;
    }
    try {
      final result = await controller.submit(PolicyChangeRequest.upsertSchedule(grown));
      if (result.outcome == PolicyChangeOutcome.applied) {
        kept.add(plan.afterSteps(outcome.steps));
        applied++;
      } else {
        kept.add(plan);
      }
    } on Object catch (error) {
      ref.read(loggerProvider).failure('step-up', 'weekly step', error);
      kept.add(plan);
    }
  }
  await store.save(kept);
  ref.invalidate(stepUpPlansProvider);
  return applied;
}

/// The plan for [schedule], if it has one.
StepUpPlan? planFor(List<StepUpPlan> plans, FocusSchedule schedule) =>
    plans.where((plan) => plan.scheduleId == schedule.id).firstOrNull;
