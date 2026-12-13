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
import '../../schedules/domain/schedule_models.dart';
import '../../settings/presentation/shield_messages_controller.dart';
import '../domain/tomorrow_plan.dart';

/// Vows → Plan tomorrow: tomorrow's focus blocks, decided tonight.
class PlanTomorrowScreen extends ConsumerStatefulWidget {
  const PlanTomorrowScreen({super.key});

  @override
  ConsumerState<PlanTomorrowScreen> createState() => _PlanTomorrowScreenState();
}

class _PlanTomorrowScreenState extends ConsumerState<PlanTomorrowScreen> {
  List<PlannedBlock> _blocks = [...TomorrowPlanner.suggested];
  final _intention = TextEditingController();
  bool _locked = true;
  bool _saving = false;

  @override
  void dispose() {
    _intention.dispose();
    super.dispose();
  }

  void _replace(int index, PlannedBlock block) =>
      setState(() => _blocks = [..._blocks]..[index] = block);

  void _add() {
    final last = _blocks.isEmpty
        ? null
        : _blocks.reduce((a, b) => a.endMinute > b.endMinute ? a : b);
    final start = last == null ? 9 * 60 : (last.endMinute + 60).clamp(0, 22 * 60);
    final end = (start + 90).clamp(start + TomorrowPlanner.minBlockMinutes, 24 * 60);
    setState(() => _blocks = [..._blocks, PlannedBlock(start, end)]);
  }

  Future<void> _save(int day) async {
    final controller = ref.read(policyProvider.notifier);
    final messages = ref.read(shieldMessagesProvider.notifier);
    final logger = ref.read(loggerProvider);
    final policy = ref.read(policyProvider).value;
    final intention = _intention.text.trim();
    setState(() => _saving = true);

    // Finished plans are cleared first, as finished focus sessions are, so
    // they do not use up the vows a policy can hold.
    for (final vow in policy?.vows ?? const <Vow>[]) {
      if (TomorrowPlanner.isPlan(vow) && policy!.stateOf(vow).isFinished) {
        await controller.submit(PolicyChangeRequest.deleteVow(vow.id));
      }
    }

    final vow = TomorrowPlanner.vowFor(day, intention: intention, locked: _locked);
    String? failure;
    for (final request in [
      PolicyChangeRequest.upsertVow(vow),
      PolicyChangeRequest.upsertSchedule(TomorrowPlanner.scheduleFor(day, _blocks)),
      PolicyChangeRequest.commitVow(vow.id),
    ]) {
      try {
        final result = await controller.submit(request);
        if (result.outcome != PolicyChangeOutcome.applied) {
          failure = result.message ?? 'The protection engine refused it.';
          break;
        }
      } on Object catch (error) {
        logger.failure('plan', 'plan tomorrow', error);
        failure = SvFailure.describe(error);
        break;
      }
    }

    if (failure != null) {
      // A draft holds nothing; remove it so it does not linger.
      final current = ref.read(policyProvider).value;
      final draft = current?.vows.where((item) => item.id == vow.id).firstOrNull;
      if (draft != null && draft.committedOn == null) {
        await controller.submit(PolicyChangeRequest.deleteVow(vow.id));
      }
      if (mounted) {
        setState(() => _saving = false);
        showSvSnack(context, 'Tomorrow was not planned. $failure');
      }
      return;
    }

    if (intention.isNotEmpty) {
      try {
        await messages.approve(intention, fromModel: false, vowId: vow.id);
      } on Object catch (error) {
        logger.failure('plan', 'intention on the shield', error);
      }
    }
    logger.notice('plan', 'tomorrow planned');
    if (!mounted) return;
    setState(() => _saving = false);
    showSvSnack(context, 'Tomorrow is planned.');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = ref.watch(clockProvider).now();
    final day = LocalDay.of(now) + 1;
    final date = LocalDay.start(day);
    final dayLabel = '${Weekdays.longNames[date.weekday - 1]} ${TimeFormat.dayAndMonth(date)}';
    final policy = ref.watch(policyProvider).value;
    final existing = policy?.vows
        .where((vow) => vow.id == TomorrowPlanner.vowId(day) && vow.committedOn != null)
        .firstOrNull;

    return Scaffold(
      appBar: AppBar(title: const Text('Plan tomorrow')),
      body: ListView(
        padding: const EdgeInsets.all(SvSpacing.md),
        children: existing != null
            ? _planned(context, existing, policy!, dayLabel)
            : _editor(context, theme, day, dayLabel),
      ),
    );
  }

  List<Widget> _planned(BuildContext context, Vow vow, PolicySnapshot policy, String dayLabel) {
    final schedule = policy.schedules
        .where((schedule) => schedule.id == TomorrowPlanner.scheduleId(vow.startDay))
        .firstOrNull;
    final use24Hour = use24HourTime(context);
    final blocks = schedule == null ? const <PlannedBlock>[] : TomorrowPlanner.blocksOf(schedule);
    return [
      SvNotice(
        key: const Key('plan-done'),
        message:
            '$dayLabel is planned: ${TimeFormat.minutes(TomorrowPlanner.totalMinutes(blocks))} of '
            'focus. Adding time applies at once; taking it away waits like any other change.',
      ),
      const SvSectionHeader('Blocks'),
      SvCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final block in blocks)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: SvSpacing.xs),
                child: Text(
                  TimeFormat.range(block.startMinute, block.endMinute % 1440, use24Hour: use24Hour),
                ),
              ),
            if (vow.motivation.isNotEmpty) ...[const Divider(), Text('“${vow.motivation}”')],
          ],
        ),
      ),
      const SizedBox(height: SvSpacing.md),
      OutlinedButton(
        key: const Key('plan-open-vow'),
        onPressed: () => context.go(Routes.vow(vow.id)),
        child: const Text('Open the plan'),
      ),
    ];
  }

  List<Widget> _editor(BuildContext context, ThemeData theme, int day, String dayLabel) {
    final problem = TomorrowPlanner.problem(_blocks);
    final total = TomorrowPlanner.totalMinutes(_blocks);
    return [
      Text(
        'Decide tonight when tomorrow is for focus. $dayLabel\'s blocks are protected on your '
        'main list, and what you write below is shown on the blocked-app screen during them.',
        style: theme.textTheme.bodyLarge,
      ),
      const SvSectionHeader('Focus blocks'),
      for (final (index, block) in _blocks.indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: SvSpacing.sm),
          child: SvCard(
            child: Row(
              children: [
                Expanded(
                  child: TimeField(
                    key: Key('plan-start-$index'),
                    label: 'From',
                    minute: block.startMinute,
                    onChanged: (minute) => _replace(index, PlannedBlock(minute, block.endMinute)),
                  ),
                ),
                const SizedBox(width: SvSpacing.sm),
                Expanded(
                  child: TimeField(
                    key: Key('plan-end-$index'),
                    label: 'To',
                    minute: block.endMinute % 1440,
                    onChanged: (minute) => _replace(
                      index,
                      PlannedBlock(block.startMinute, minute == 0 ? 1440 : minute),
                    ),
                  ),
                ),
                IconButton(
                  key: Key('plan-remove-$index'),
                  tooltip: 'Remove this block',
                  onPressed: () => setState(() => _blocks = [..._blocks]..removeAt(index)),
                  icon: const Icon(SvIcons.close),
                ),
              ],
            ),
          ),
        ),
      if (_blocks.length < TomorrowPlanner.maxBlocks)
        TextButton.icon(
          key: const Key('plan-add'),
          onPressed: _add,
          icon: const Icon(SvIcons.add),
          label: const Text('Add a block'),
        ),
      const SvSectionHeader('What it is for'),
      SvCard(
        child: TextField(
          key: const Key('plan-intention'),
          controller: _intention,
          maxLength: TomorrowPlanner.maxIntentionLength,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Tomorrow I will',
            hintText: 'Finish the chapter draft',
          ),
        ),
      ),
      const SizedBox(height: SvSpacing.sm),
      SwitchListTile.adaptive(
        key: const Key('plan-lock'),
        contentPadding: EdgeInsets.zero,
        value: _locked,
        onChanged: (value) => setState(() => _locked = value),
        title: const Text('Hold me to it'),
        subtitle: Text(
          'Taking time away from the plan waits ${TimeFormat.delay(TomorrowPlanner.lockMinutes)}.',
        ),
      ),
      if (problem != null && _blocks.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: SvSpacing.sm),
          child: SvNotice(tone: SvNoticeTone.caution, message: problem),
        ),
      const SizedBox(height: SvSpacing.md),
      FilledButton(
        key: const Key('plan-save'),
        onPressed: problem == null && !_saving ? () => _save(day) : null,
        child: Text(_saving ? 'Planning…' : 'Protect ${TimeFormat.minutes(total)} tomorrow'),
      ),
    ];
  }
}
