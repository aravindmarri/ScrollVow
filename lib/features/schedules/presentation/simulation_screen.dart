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
import '../domain/schedule_models.dart';
import '../domain/simulation_presentation.dart';

/// The policy simulator: what the rules say will happen over the next seven
/// days, hour by hour.
///
/// The numbers come from the engine, which works them out with the same code
/// that enforces. This screen only draws them and puts the notes into
/// sentences. It is a preview of the plan and is labelled as one: nothing on
/// it says what the iPhone is actually blocking.
class SimulationScreen extends ConsumerStatefulWidget {
  const SimulationScreen({super.key, this.draft});

  /// Schedules to preview in place of the ones in force, before they are
  /// saved. `null` previews the plan as it stands, pending changes included.
  final List<FocusSchedule>? draft;

  @override
  ConsumerState<SimulationScreen> createState() => _SimulationScreenState();
}

class _SimulationScreenState extends ConsumerState<SimulationScreen> {
  late Future<PolicySimulation> _simulation;

  @override
  void initState() {
    super.initState();
    _simulation = _load();
  }

  Future<PolicySimulation> _load() =>
      ref.read(gatewayProvider).simulatePolicy(draftSchedules: widget.draft);

  Future<void> _refresh() async {
    final next = _load();
    setState(() => _simulation = next);
    try {
      await next;
    } on Object {
      // Nothing to do here: the builder below shows the failure.
    }
  }

  void _back() {
    if (widget.draft == null) {
      context.go(Routes.schedule);
    } else {
      // A draft preview is pushed on top of the editor, which is still there.
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDraft = widget.draft != null;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(onPressed: _back, icon: const Icon(SvIcons.back), tooltip: 'Back'),
        title: Text(isDraft ? 'Preview of this change' : 'Next 7 days'),
      ),
      body: RefreshIndicator.adaptive(
        onRefresh: _refresh,
        child: FutureBuilder<PolicySimulation>(
          future: _simulation,
          builder: (context, snapshot) {
            final error = snapshot.error;
            if (error != null) {
              return ListView(
                padding: const EdgeInsets.all(SvSpacing.md),
                children: [SvFailure(error: error, onRetry: _refresh)],
              );
            }
            // While a refresh is under way the days already worked out stay up.
            final simulation = snapshot.data;
            if (simulation == null) return const SvLoading(label: 'Working out the next 7 days');
            return _SimulationBody(simulation: simulation, draft: widget.draft);
          },
        ),
      ),
    );
  }
}

class _SimulationBody extends ConsumerWidget {
  const _SimulationBody({required this.simulation, this.draft});

  final PolicySimulation simulation;
  final List<FocusSchedule>? draft;

  static String _hours(int minutes) {
    final value = TimeFormat.hours(minutes);
    return '$value ${value == '1' ? 'hour' : 'hours'}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final use24Hour = use24HourTime(context);
    final policy = ref.watch(policyProvider).value;
    final muted = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    final names = <String, String>{
      for (final schedule in policy?.schedules ?? const <FocusSchedule>[])
        schedule.id: schedule.name,
      // A draft may rename a schedule, or add one the policy does not have.
      for (final schedule in draft ?? const <FocusSchedule>[]) schedule.id: schedule.name,
    };
    String scheduleName(String id) => names[id] ?? 'A schedule';
    String listName(int slot) => policy?.listName(slot) ?? 'List $slot';

    final notes = <String>[
      for (final note in simulation.notes)
        ?SimulationPresentation.note(
          simulation,
          note,
          scheduleName: scheduleName,
          listName: listName,
          use24Hour: use24Hour,
          vowName: (id) => policy?.vowWithId(id)?.name ?? 'vow',
        ),
    ];
    final percent = (simulation.coverage * 100).round();
    final dayCount = simulation.days.length;
    // Changes whose wait is already over, by identifier.
    final ready = <String>{
      for (final change in policy?.pendingChanges ?? const <PendingChange>[])
        if (change.isReady) change.id,
    };

    return ListView(
      padding: const EdgeInsets.fromLTRB(SvSpacing.md, SvSpacing.sm, SvSpacing.md, SvSpacing.xl),
      children: [
        const SvNotice(
          key: Key('simulation-disclaimer'),
          title: 'Expected, not observed',
          message: SimulationPresentation.disclaimer,
        ),
        if (draft != null)
          const Padding(
            padding: EdgeInsets.only(top: SvSpacing.sm),
            child: SvNotice(
              key: Key('simulation-draft-notice'),
              message:
                  'These days are drawn as if the change were already in force. If it removes '
                  'protected time it has to wait for the change delay first, and until then your '
                  'current schedule stays as it is.',
            ),
          ),
        const SizedBox(height: SvSpacing.md),
        SvCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${_hours(simulation.totalProtectedMinutes)} scheduled',
                key: const Key('simulation-total'),
                style: theme.textTheme.headlineSmall,
              ),
              const SizedBox(height: SvSpacing.xs),
              Text(
                'of ${_hours(simulation.totalMinutes)} in ${dayCount == 1 ? 'this day' : 'these $dayCount days'} '
                '($percent%).',
                style: muted,
              ),
              const SizedBox(height: SvSpacing.sm),
              Text(
                '${simulation.activitiesRequired} of the ${simulation.activityLimit} time windows iOS '
                'can watch for one app are in use.',
                style: muted,
              ),
            ],
          ),
        ),
        if (simulation.changes.isNotEmpty) ...[
          const SvSectionHeader('Changes that are waiting'),
          for (final marker in simulation.changes)
            Padding(
              padding: const EdgeInsets.only(bottom: SvSpacing.sm),
              child: SvNotice(
                tone: SvNoticeTone.caution,
                title: SimulationPresentation.markerTitle(marker),
                message: SimulationPresentation.markerDetail(
                  simulation,
                  marker,
                  ready: ready.contains(marker.changeId),
                  use24Hour: use24Hour,
                ),
              ),
            ),
        ],
        if (notes.isNotEmpty) ...[
          const SvSectionHeader('Worth knowing'),
          for (final note in notes)
            Padding(
              padding: const EdgeInsets.only(bottom: SvSpacing.sm),
              child: SvNotice(message: note),
            ),
        ],
        const SvSectionHeader('Day by day'),
        for (final (index, day) in simulation.days.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: SvSpacing.sm),
            child: _DayCard(
              key: Key('simulation-day-$index'),
              label: SimulationPresentation.dayLabel(simulation, index),
              day: day,
              lines: [
                for (final segment in day.segments)
                  SimulationPresentation.segment(
                    segment,
                    scheduleName: scheduleName,
                    listName: listName,
                    use24Hour: use24Hour,
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _DayCard extends StatelessWidget {
  const _DayCard({super.key, required this.label, required this.day, required this.lines});

  final String label;
  final SimulatedDay day;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final summary = day.protectedMinutes == 0
        ? 'Nothing scheduled'
        : '${TimeFormat.minutes(day.protectedMinutes)} scheduled';

    return MergeSemantics(
      child: SvCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Wraps onto two lines at large text sizes rather than overflowing.
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: SvSpacing.sm,
                children: [
                  Text(label, style: theme.textTheme.titleMedium),
                  Text(summary, style: theme.textTheme.bodyMedium?.copyWith(color: muted)),
                ],
              ),
            ),
            const SizedBox(height: SvSpacing.sm),
            // The bar is a picture of the lines below it, which say the same
            // thing in words.
            ExcludeSemantics(child: _DayBar(day: day)),
            const SizedBox(height: 2),
            ExcludeSemantics(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (final hour in const ['0', '6', '12', '18', '24'])
                    Text(hour, style: theme.textTheme.labelSmall?.copyWith(color: muted)),
                ],
              ),
            ),
            if (lines.isNotEmpty) const SizedBox(height: SvSpacing.sm),
            for (final line in lines) Text(line, style: theme.textTheme.bodyMedium),
          ],
        ),
      ),
    );
  }
}

/// One day as a 24-hour bar: filled where something is scheduled.
class _DayBar extends StatelessWidget {
  const _DayBar({required this.day});

  final SimulatedDay day;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final filled = theme.colorScheme.primary;
    final empty = theme.colorScheme.surfaceContainerHighest;

    final parts = <Widget>[];
    var cursor = 0;
    void add(int minutes, Color color) {
      if (minutes <= 0) return;
      parts.add(
        Expanded(
          flex: minutes,
          child: ColoredBox(color: color, child: const SizedBox.expand()),
        ),
      );
    }

    for (final segment in day.segments) {
      add(segment.startMinute - cursor, empty);
      add(segment.endMinute - segment.startMinute, filled);
      cursor = segment.endMinute;
    }
    add(ScheduleWindow.minutesPerDay - cursor, empty);

    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: SizedBox(height: 14, child: Row(children: parts)),
    );
  }
}
