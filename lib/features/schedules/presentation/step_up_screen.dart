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
import '../data/step_up_store.dart';
import '../domain/schedule_models.dart';
import '../domain/step_up.dart';

/// Schedule editor → Step up gradually: a schedule that grows a little each
/// week, for anyone who has tried going cold turkey and given up.
class StepUpScreen extends ConsumerStatefulWidget {
  const StepUpScreen({super.key, required this.scheduleId});

  final String scheduleId;

  @override
  ConsumerState<StepUpScreen> createState() => _StepUpScreenState();
}

class _StepUpScreenState extends ConsumerState<StepUpScreen> {
  int _step = 15;
  StepUpEdge _edge = StepUpEdge.earlier;
  int? _target;
  bool _saving = false;

  List<int> _targets(int current) => [
    for (final extra in const [60, 120, 180, 240])
      if (current + extra <= StepUpPlan.maxTargetMinutes) current + extra,
  ];

  Future<void> _start(FocusSchedule schedule, int target) async {
    setState(() => _saving = true);
    final today = LocalDay.of(ref.read(clockProvider).now());
    await ref
        .read(stepUpStoreProvider)
        .put(
          StepUpPlan(
            scheduleId: schedule.id,
            stepMinutes: _step,
            edge: _edge,
            targetMinutes: target,
            lastStepOn: today,
          ),
        );
    ref.invalidate(stepUpPlansProvider);
    if (!mounted) return;
    setState(() => _saving = false);
    showSvSnack(context, 'The first step comes in a week.');
  }

  Future<void> _stop(FocusSchedule schedule) async {
    await ref.read(stepUpStoreProvider).remove(schedule.id);
    ref.invalidate(stepUpPlansProvider);
    if (mounted) showSvSnack(context, 'Stepping up stopped. The schedule keeps its hours.');
  }

  @override
  Widget build(BuildContext context) {
    final policy = ref.watch(policyProvider).value;
    final plans = ref.watch(stepUpPlansProvider).value ?? const <StepUpPlan>[];
    final schedule = policy?.schedules.where((item) => item.id == widget.scheduleId).firstOrNull;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: () => context.go(Routes.schedule),
          icon: const Icon(SvIcons.back),
          tooltip: 'Back',
        ),
        title: const Text('Step up gradually'),
      ),
      body: schedule == null
          ? const Padding(
              padding: EdgeInsets.all(SvSpacing.md),
              child: SvNotice(message: 'This schedule no longer exists.'),
            )
          : ListView(
              padding: const EdgeInsets.all(SvSpacing.md),
              children: switch (planFor(plans, schedule)) {
                final plan? => _running(context, schedule, plan),
                null => _setup(context, schedule),
              },
            ),
    );
  }

  String _windows(BuildContext context, FocusSchedule schedule) {
    final use24Hour = use24HourTime(context);
    return [
      for (final window in schedule.windows)
        '${Weekdays.describe(window.weekdayMask)}, '
            '${TimeFormat.range(window.startMinute, window.endMinute, use24Hour: use24Hour)}',
    ].join('; ');
  }

  List<Widget> _running(BuildContext context, FocusSchedule schedule, StepUpPlan plan) {
    final next = StepUp.step(schedule, plan);
    final weeks = StepUp.weeksLeft(schedule, plan);
    final date = LocalDay.start(plan.nextStepOn);
    return [
      SvNotice(
        key: const Key('step-up-running'),
        message: next == null
            ? '“${schedule.name}” has reached ${TimeFormat.minutes(plan.targetMinutes)}. '
                  'Nothing more will be added.'
            : '“${schedule.name}” grows by ${plan.stepMinutes} minutes a week. '
                  '$weeks more ${weeks == 1 ? 'week' : 'weeks'} to go.',
      ),
      const SvSectionHeader('Now'),
      SvCard(child: Text(_windows(context, schedule))),
      if (next != null) ...[
        SvSectionHeader('From ${TimeFormat.dayAndMonth(date)}'),
        SvCard(child: Text(_windows(context, next), key: const Key('step-up-next'))),
        const SizedBox(height: SvSpacing.xs),
        Text(
          'Applied the first time you open ScrollVow on or after that day.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
      const SizedBox(height: SvSpacing.md),
      OutlinedButton(
        key: const Key('step-up-stop'),
        onPressed: () => _stop(schedule),
        child: const Text('Stop stepping up'),
      ),
      const SizedBox(height: SvSpacing.xs),
      Text(
        'Stopping keeps the hours reached so far. Taking them away is an ordinary change, '
        'and waits like one.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ];
  }

  List<Widget> _setup(BuildContext context, FocusSchedule schedule) {
    final theme = Theme.of(context);
    final current = schedule.windows.map(StepUp.lengthOf).fold(0, (a, b) => a > b ? a : b);
    final targets = _targets(current);
    if (targets.isEmpty) {
      return [
        SvNotice(
          message:
              '“${schedule.name}” is already ${TimeFormat.minutes(current)} long, the most '
              'a step-up plan grows to.',
        ),
      ];
    }
    final target = targets.contains(_target) ? _target! : targets.first;
    final plan = StepUpPlan(
      scheduleId: schedule.id,
      stepMinutes: _step,
      edge: _edge,
      targetMinutes: target,
      lastStepOn: 0,
    );
    final first = StepUp.step(schedule, plan);
    return [
      Text(
        'Going from nothing to hours of protection overnight is hard to keep. Instead, '
        '“${schedule.name}” can grow a little every week until it reaches the length you choose. '
        'Each step only adds protection, so it applies without any wait.',
        style: theme.textTheme.bodyLarge,
      ),
      const SvSectionHeader('Now'),
      SvCard(child: Text(_windows(context, schedule))),
      const SvSectionHeader('Each week'),
      Wrap(
        spacing: SvSpacing.sm,
        children: [
          for (final minutes in StepUpPlan.stepChoices)
            ChoiceChip(
              key: Key('step-up-step-$minutes'),
              label: Text('$minutes min'),
              selected: _step == minutes,
              onSelected: (_) => setState(() => _step = minutes),
            ),
        ],
      ),
      const SizedBox(height: SvSpacing.sm),
      Wrap(
        spacing: SvSpacing.sm,
        children: [
          ChoiceChip(
            key: const Key('step-up-earlier'),
            label: const Text('Start earlier'),
            selected: _edge == StepUpEdge.earlier,
            onSelected: (_) => setState(() => _edge = StepUpEdge.earlier),
          ),
          ChoiceChip(
            key: const Key('step-up-later'),
            label: const Text('End later'),
            selected: _edge == StepUpEdge.later,
            onSelected: (_) => setState(() => _edge = StepUpEdge.later),
          ),
        ],
      ),
      const SvSectionHeader('Until each window is'),
      Wrap(
        spacing: SvSpacing.sm,
        children: [
          for (final minutes in targets)
            ChoiceChip(
              key: Key('step-up-target-$minutes'),
              label: Text(TimeFormat.minutes(minutes)),
              selected: target == minutes,
              onSelected: (_) => setState(() => _target = minutes),
            ),
        ],
      ),
      const SizedBox(height: SvSpacing.md),
      if (first == null)
        const SvNotice(
          tone: SvNoticeTone.caution,
          message:
              'These windows cannot grow on that side without crossing midnight. '
              'Try “End later”.',
        )
      else ...[
        SvCard(
          child: Text(
            'In a week: ${_windows(context, first)}. '
            '${StepUp.weeksLeft(schedule, plan)} weeks to reach ${TimeFormat.minutes(target)}.',
            key: const Key('step-up-preview'),
          ),
        ),
        const SizedBox(height: SvSpacing.md),
        FilledButton(
          key: const Key('step-up-start'),
          onPressed: _saving ? null : () => _start(schedule, target),
          child: const Text('Start stepping up'),
        ),
      ],
    ];
  }
}
