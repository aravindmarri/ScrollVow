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
import '../domain/lifesync_planner.dart';
import 'lifesync_controller.dart';

/// LifeSync: protection around events in the calendars the user chooses.
///
/// The calendar is read while this screen is open and nothing is changed
/// until the user chooses Protect or Update for a day. Each day's protection
/// is a Focus vow for that day, judged by the native engine like any other.
class LifeSyncScreen extends ConsumerWidget {
  const LifeSyncScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = ref.watch(calendarAccessProvider);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: () => context.go(Routes.schedule),
          icon: const Icon(SvIcons.back),
          tooltip: 'Back',
        ),
        title: const Text('Calendar'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(SvSpacing.md, SvSpacing.sm, SvSpacing.md, SvSpacing.xl),
        children: [
          const SvNotice(
            message:
                'LifeSync reads the calendars you choose, only while ScrollVow is open, and '
                'nothing leaves this iPhone. Nothing changes until you choose Protect. A change '
                'in your calendar never removes protection by itself: you see it here the next '
                'time you open this screen.',
          ),
          const SizedBox(height: SvSpacing.md),
          switch (access) {
            AsyncData(:final value) when value.canRead => const _LifeSyncBody(),
            AsyncData(:final value) => _AccessCard(access: value),
            AsyncError(:final error) => SvFailure(
              error: error,
              onRetry: () => ref.invalidate(calendarAccessProvider),
            ),
            _ => const SvLoading(label: 'Checking calendar access'),
          },
        ],
      ),
    );
  }
}

class _AccessCard extends ConsumerWidget {
  const _AccessCard({required this.access});

  final CalendarAccess access;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gateway = ref.read(gatewayProvider);
    return switch (access) {
      CalendarAccess.notDetermined => SvNotice(
        key: const Key('calendar-access'),
        title: 'Calendar access',
        message:
            'LifeSync needs to read your calendars. iOS asks once; you can turn it off at any '
            'time in Settings.',
        action: TextButton(
          onPressed: () async {
            await gateway.requestCalendarAccess();
            ref.invalidate(calendarAccessProvider);
          },
          child: const Text('Allow calendar access'),
        ),
      ),
      CalendarAccess.restricted => const SvNotice(
        key: Key('calendar-access'),
        tone: SvNoticeTone.caution,
        message:
            'Calendar access is restricted on this iPhone, for example by device management, '
            'so LifeSync cannot read events. Your other protection is not affected.',
      ),
      _ => SvNotice(
        key: const Key('calendar-access'),
        tone: SvNoticeTone.caution,
        message:
            'LifeSync cannot read your calendars. To use it, allow Full Access for ScrollVow '
            'under Privacy & Security, Calendars. Calendar protection you already set up stays '
            'in place.',
        action: TextButton(
          onPressed: () async {
            await gateway.openSystemSettings();
            ref.invalidate(calendarAccessProvider);
          },
          child: const Text('Open Settings'),
        ),
      ),
    };
  }
}

class _LifeSyncBody extends ConsumerWidget {
  const _LifeSyncBody();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(lifeSyncSettingsProvider).value;
    final calendars = ref.watch(deviceCalendarsProvider);
    final view = ref.watch(lifeSyncViewProvider);
    final policy = ref.watch(policyProvider).value;
    if (settings == null) return const SvLoading(label: 'Loading LifeSync');

    Future<void> save(LifeSyncSettings next) =>
        ref.read(lifeSyncSettingsProvider.notifier).save(next);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SvSectionHeader('Calendars'),
        switch (calendars) {
          AsyncData(:final value) when value.isEmpty => const SvNotice(
            message: 'There are no calendars on this iPhone.',
          ),
          AsyncData(:final value) => SvCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (final calendar in value)
                  CheckboxListTile(
                    key: Key('calendar-${calendar.id}'),
                    value: settings.calendarIds.contains(calendar.id),
                    title: Text(calendar.title),
                    subtitle: calendar.source.isEmpty ? null : Text(calendar.source),
                    onChanged: (chosen) => save(
                      settings.copyWith(
                        calendarIds: chosen == true
                            ? [...settings.calendarIds, calendar.id]
                            : [
                                for (final id in settings.calendarIds)
                                  if (id != calendar.id) id,
                              ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          AsyncError(:final error) => SvFailure(
            error: error,
            onRetry: () => ref.invalidate(deviceCalendarsProvider),
          ),
          _ => const SvLoading(label: 'Loading calendars'),
        },
        const SvSectionHeader('Around each event'),
        SvCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              _BufferTile(
                key: const Key('buffer-before'),
                label: 'Start before',
                minutes: settings.minutesBefore,
                onChanged: (minutes) => save(settings.copyWith(minutesBefore: minutes)),
              ),
              const Divider(indent: SvSpacing.md),
              _BufferTile(
                key: const Key('buffer-after'),
                label: 'End after',
                minutes: settings.minutesAfter,
                onChanged: (minutes) => save(settings.copyWith(minutesAfter: minutes)),
              ),
              if (policy != null && policy.selectionLists.isNotEmpty) ...[
                const Divider(indent: SvSpacing.md),
                ListTile(
                  title: const Text('Block'),
                  trailing: DropdownButton<int>(
                    key: const Key('lifesync-list'),
                    value: policy.rules.hasList(settings.slot)
                        ? settings.slot
                        : SelectionList.mainSlot,
                    underline: const SizedBox.shrink(),
                    items: [
                      for (final slot in [
                        SelectionList.mainSlot,
                        for (final list in policy.selectionLists) list.slot,
                      ])
                        DropdownMenuItem(value: slot, child: Text(policy.listName(slot))),
                    ],
                    onChanged: (slot) => save(settings.copyWith(slot: slot)),
                  ),
                ),
              ],
              const Divider(indent: SvSpacing.md),
              SwitchListTile(
                key: const Key('lifesync-lock'),
                value: settings.locked,
                title: const Text('Removing it waits an hour'),
                subtitle: const Text(
                  'Without this, a day’s calendar protection can be removed at once.',
                ),
                onChanged: (locked) => save(settings.copyWith(locked: locked)),
              ),
            ],
          ),
        ),
        const SvSectionHeader('The next seven days'),
        switch (view) {
          AsyncData(:final value) => _Days(view: value, settings: settings),
          AsyncError(:final error) => SvFailure(
            error: error,
            onRetry: () => ref.invalidate(lifeSyncViewProvider),
          ),
          _ => const SvLoading(label: 'Reading your calendar'),
        },
      ],
    );
  }
}

class _BufferTile extends StatelessWidget {
  const _BufferTile({
    super.key,
    required this.label,
    required this.minutes,
    required this.onChanged,
  });

  final String label;
  final int minutes;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => ListTile(
    title: Text(label),
    trailing: DropdownButton<int>(
      value: minutes,
      underline: const SizedBox.shrink(),
      items: [
        for (final choice in LifeSyncPlanner.bufferChoices)
          DropdownMenuItem(value: choice, child: Text(choice == 0 ? 'No buffer' : '$choice min')),
      ],
      onChanged: (choice) {
        if (choice != null) onChanged(choice);
      },
    ),
  );
}

class _Days extends ConsumerWidget {
  const _Days({required this.view, required this.settings});

  final LifeSyncView view;
  final LifeSyncSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final policy = ref.watch(policyProvider).value;
    if (settings.calendarIds.isEmpty) {
      return const SvNotice(message: 'Choose at least one calendar above.');
    }
    final protectedDays = {
      for (final vow in policy?.vows ?? const <Vow>[])
        if (LifeSyncPlanner.dayOf(vow) case final day?) day: vow,
    };
    final days = [
      for (var day = view.today; day < view.today + LifeSyncPlanner.horizonDays; day++)
        if (view.plan.dayPlan(day) != null ||
            protectedDays.containsKey(day) ||
            _occurrencesOn(day).isNotEmpty)
          day,
    ];
    if (days.isEmpty) {
      return const SvNotice(message: 'No events in the chosen calendars in the next seven days.');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final day in days)
          Padding(
            padding: const EdgeInsets.only(bottom: SvSpacing.sm),
            child: _DayCard(
              day: day,
              label: _label(day),
              plan: view.plan.dayPlan(day),
              occurrences: _occurrencesOn(day),
              skipped: view.plan.skipped,
              vow: protectedDays[day],
              settings: settings,
            ),
          ),
        Text(
          'A day’s calendar protection is a Focus vow for that day, so it also appears under '
          'Vows and in the schedule preview.',
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }

  List<CalendarOccurrence> _occurrencesOn(int day) => [
    for (final occurrence in view.occurrences)
      if (LocalDay.of(occurrence.start) == day &&
          occurrence.end.isAfter(LocalDay.start(view.today)))
        occurrence,
  ];

  String _label(int day) {
    if (day == view.today) return 'Today';
    if (day == view.today + 1) return 'Tomorrow';
    final date = LocalDay.start(day);
    return '${Weekdays.longNames[date.weekday - 1]} ${TimeFormat.dayAndMonth(date)}';
  }
}

class _DayCard extends ConsumerWidget {
  const _DayCard({
    required this.day,
    required this.label,
    required this.plan,
    required this.occurrences,
    required this.skipped,
    required this.vow,
    required this.settings,
  });

  final int day;
  final String label;
  final DayPlan? plan;
  final List<CalendarOccurrence> occurrences;
  final Map<String, SkipReason> skipped;
  final Vow? vow;
  final LifeSyncSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final status = SvStatusColors.of(context);
    final policy = ref.watch(policyProvider).value;
    final use24Hour = use24HourTime(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    // A day whose protection was ended early counts as unprotected: it can
    // be protected again.
    final inForce = vow != null && !(policy?.stateOf(vow!).isFinished ?? true);
    final endedEarly = vow?.endedEarlyOn != null;
    final current = inForce
        ? [
            for (final schedule in policy?.schedulesOf(vow!.id) ?? const <FocusSchedule>[])
              ...schedule.windows,
          ]
        : null;
    final planned = plan?.windows ?? const <ScheduleWindow>[];
    final sync = LifeSyncPlanner.compare(current, planned);
    final pending = inForce
        ? policy?.pendingFor('schedule:${LifeSyncPlanner.scheduleId(day)}') ??
              policy?.pendingFor('vow:${vow!.id}')
        : null;

    final (String state, Color color) = switch (sync) {
      DaySync.notProtected when endedEarly => ('Ended early', theme.colorScheme.onSurfaceVariant),
      DaySync.notProtected => ('Not protected', theme.colorScheme.onSurfaceVariant),
      DaySync.asPlanned => ('Set up as planned', theme.colorScheme.onSurfaceVariant),
      DaySync.more => ('Calendar has more', status.attention),
      DaySync.changed => ('Calendar changed', status.attention),
    };

    // "today", "tomorrow" or "Wednesday 4 Mar", for use inside a sentence.
    final inSentence = label == 'Today' || label == 'Tomorrow' ? label.toLowerCase() : label;
    final protectedTimes = [
      for (final block in plan?.blocks ?? const <PlannedBlock>[])
        TimeFormat.range(
          block.start.hour * 60 + block.start.minute,
          block.end.hour * 60 + block.end.minute,
          use24Hour: use24Hour,
        ),
    ];

    Future<void> act() async {
      final done = planned.isEmpty
          ? await LifeSyncActions.end(context, ref, day, dayLabel: inSentence)
          : await LifeSyncActions.protect(context, ref, plan!, settings, dayLabel: inSentence);
      if (done) ref.invalidate(lifeSyncViewProvider);
    }

    return SvCard(
      key: Key('lifesync-day-$day'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(label, style: theme.textTheme.titleMedium)),
              SvPill(label: state, color: color),
            ],
          ),
          const SizedBox(height: SvSpacing.sm),
          for (final occurrence in occurrences)
            _OccurrenceRow(
              occurrence: occurrence,
              skip: skipped[occurrence.key],
              block: _blockOf(occurrence),
              settings: settings,
              use24Hour: use24Hour,
            ),
          if (protectedTimes.isNotEmpty) ...[
            const SizedBox(height: SvSpacing.xs),
            Text(
              'Protection asked for: ${protectedTimes.join(', ')}',
              style: theme.textTheme.bodyMedium,
            ),
          ],
          if (sync == DaySync.changed)
            Padding(
              padding: const EdgeInsets.only(top: SvSpacing.xs),
              child: Text(
                planned.isEmpty
                    ? 'No events are left for this day. Its protection stays until you end it.'
                    : 'An event moved, got shorter or was deleted. The protection stays as it was '
                          'until you update it, and updating waits if it is locked.',
                style: muted,
              ),
            ),
          if (pending != null)
            Padding(
              padding: const EdgeInsets.only(top: SvSpacing.xs),
              child: SvPill(
                label: 'Change waiting',
                color: status.attention,
                icon: SvIcons.pending,
              ),
            ),
          if (pending == null && sync != DaySync.asPlanned && (plan != null || inForce))
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                key: Key('lifesync-act-$day'),
                onPressed: act,
                child: Text(switch (sync) {
                  DaySync.notProtected => 'Protect',
                  _ when planned.isEmpty => 'End',
                  _ => 'Update',
                }),
              ),
            ),
        ],
      ),
    );
  }

  PlannedBlock? _blockOf(CalendarOccurrence occurrence) {
    for (final block in plan?.blocks ?? const <PlannedBlock>[]) {
      if (block.occurrences.contains(occurrence)) return block;
    }
    return null;
  }
}

class _OccurrenceRow extends ConsumerWidget {
  const _OccurrenceRow({
    required this.occurrence,
    required this.skip,
    required this.block,
    required this.settings,
    required this.use24Hour,
  });

  final CalendarOccurrence occurrence;
  final SkipReason? skip;
  final PlannedBlock? block;
  final LifeSyncSettings settings;
  final bool use24Hour;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final excluded = settings.excludedKeys.contains(occurrence.key);
    final time = occurrence.isAllDay
        ? 'All day'
        : TimeFormat.range(
            occurrence.start.hour * 60 + occurrence.start.minute,
            occurrence.end.hour * 60 + occurrence.end.minute,
            use24Hour: use24Hour,
          );
    final notes = [
      if (occurrence.isRecurring) 'repeats',
      if (block?.overlapping ?? false) 'overlaps another event',
      if (block?.lengthened ?? false) 'lengthened to 15 minutes, the shortest iOS can watch',
      switch (skip) {
        SkipReason.finished => 'over',
        SkipReason.allDay => 'all-day events are not protected',
        SkipReason.excluded => 'left out',
        SkipReason.tooLong => 'too long for one window',
        SkipReason.tooManyWindows => 'this day already has the most windows a schedule can hold',
        null => null,
      },
    ].nonNulls.toList();

    return Padding(
      padding: const EdgeInsets.only(bottom: SvSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  occurrence.title.isEmpty ? 'Untitled event' : occurrence.title,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    decoration: excluded ? TextDecoration.lineThrough : null,
                  ),
                ),
                Text(notes.isEmpty ? time : '$time · ${notes.join(' · ')}', style: muted),
              ],
            ),
          ),
          if (!occurrence.isAllDay && skip != SkipReason.finished)
            TextButton(
              key: Key('exclude-${occurrence.key}'),
              onPressed: () => ref
                  .read(lifeSyncSettingsProvider.notifier)
                  .save(
                    settings.copyWith(
                      excludedKeys: excluded
                          ? ({...settings.excludedKeys}..remove(occurrence.key))
                          : {...settings.excludedKeys, occurrence.key},
                    ),
                  ),
              child: Text(excluded ? 'Include' : 'Leave out'),
            ),
        ],
      ),
    );
  }
}
