import 'package:meta/meta.dart';

import '../../../core/utilities/time_format.dart';
import '../../schedules/domain/schedule_models.dart';
import '../../schedules/domain/week_coverage.dart';
import 'insights_data.dart';
import 'statistics.dart';

/// A suggestion for the schedule. Always advisory: tapping one opens the
/// schedule editor, where the normal rules apply.
@immutable
class ScheduleSuggestion {
  const ScheduleSuggestion({required this.title, required this.detail});

  final String title;
  final String detail;
}

/// Summaries, suggestions and answers produced by plain code.
///
/// This is what the app shows when Apple Intelligence is unavailable, switched
/// off, or produced text that failed the grounding check - and it is always
/// shown alongside any generated text, so no screen ever depends on a model.
abstract final class DeterministicInsights {
  /// A short weekly summary using only recorded facts.
  static String weeklySummary(InsightsData data) {
    if (!data.isActivated) {
      return 'Protection is not active yet. Finish setting up to start protecting your time.';
    }
    final configured = TimeFormat.hours(data.configuredMinutesPerWeek);
    final sentences = <String>[
      'Your schedule protects $configured ${_hours(data.configuredMinutesPerWeek)} each week.',
    ];
    if (data.hasHistory) {
      final intact = data.intactDaysThisWeek;
      sentences.add(
        intact == 1
            ? 'Protection stayed intact on 1 day so far this week.'
            : 'Protection stayed intact on $intact days so far this week.',
      );
      if (data.streakDays > 1) {
        sentences.add('That makes ${data.streakDays} days in a row.');
      }
    } else {
      sentences.add('History will appear here after your first protected day.');
    }
    return sentences.join(' ');
  }

  static String _hours(int minutes) => minutes == 60 ? 'hour' : 'hours';

  /// Rule-based schedule suggestions.
  static List<ScheduleSuggestion> suggestions(InsightsData data) {
    if (!data.isActivated) return const [];
    final suggestions = <ScheduleSuggestion>[];
    final perDay = data.configuredMinutesPerWeekday;
    final enabled = data.schedules.where((schedule) => schedule.isEnabled).toList();

    final unprotected = [
      for (var index = 0; index < 7; index++)
        if (perDay[index] == 0) Weekdays.longNames[index],
    ];
    if (unprotected.isNotEmpty && unprotected.length < 7) {
      suggestions.add(
        ScheduleSuggestion(
          title: 'Some days have no protected time',
          detail:
              '${_list(unprotected)} ${unprotected.length == 1 ? 'has' : 'have'} no protected '
              'hours. A short evening window can keep the habit going.',
        ),
      );
    }

    final sleep = enabled.where((schedule) => schedule.kind == ScheduleKind.sleep).toList();
    if (sleep.isEmpty) {
      suggestions.add(
        const ScheduleSuggestion(
          title: 'Protect your sleep',
          detail:
              'There is no sleep schedule. Blocking distracting apps from bedtime to waking is '
              'often the easiest window to keep.',
        ),
      );
    } else {
      final coverage = WeekCoverage.ofSchedules(sleep);
      final shortNights = [
        for (var index = 0; index < 7; index++)
          if (_nightMinutes(sleep, index) > 0 && _nightMinutes(sleep, index) < 7 * 60)
            Weekdays.longNames[index],
      ];
      if (shortNights.isNotEmpty) {
        suggestions.add(
          ScheduleSuggestion(
            title: 'Some sleep windows are under 7 hours',
            detail:
                'The sleep window starting on ${_list(shortNights)} is shorter than 7 hours. '
                'Starting it earlier gives you more protected wind-down time.',
          ),
        );
      }
      final starts = {
        for (final schedule in sleep)
          for (final window in schedule.windows) window.startMinute,
      };
      if (starts.length > 1 && !coverage.isEmpty) {
        suggestions.add(
          const ScheduleSuggestion(
            title: 'Your bedtime varies',
            detail:
                'Your sleep windows start at different times. A consistent bedtime tends to be '
                'easier to keep - consider aligning them.',
          ),
        );
      }
    }

    if (!data.strictMode) {
      suggestions.add(
        const ScheduleSuggestion(
          title: 'Strict mode is off',
          detail:
              'Without strict mode a schedule can be shortened or removed at any moment. Turning '
              'it on makes protection-reducing changes wait before they apply.',
        ),
      );
    }

    final least = Statistics.leastProtectedWeekday(perDay);
    final most = perDay.reduce((a, b) => a > b ? a : b);
    if (perDay[least] > 0 && most - perDay[least] >= 4 * 60) {
      suggestions.add(
        ScheduleSuggestion(
          title: '${Weekdays.longNames[least]} is your lightest day',
          detail:
              '${Weekdays.longNames[least]} has ${TimeFormat.minutes(perDay[least])} of protected '
              'time, noticeably less than your fullest day.',
        ),
      );
    }
    return suggestions;
  }

  /// Minutes covered by the sleep windows that *start* on weekday [index].
  static int _nightMinutes(List<FocusSchedule> sleep, int index) {
    var longest = 0;
    for (final schedule in sleep) {
      for (final window in schedule.windows) {
        if (Weekdays.contains(window.weekdayMask, index) && window.durationMinutes > longest) {
          longest = window.durationMinutes;
        }
      }
    }
    return longest;
  }

  static String _list(List<String> items) {
    if (items.length == 1) return items.first;
    if (items.length == 2) return '${items[0]} and ${items[1]}';
    return '${items.sublist(0, items.length - 1).join(', ')} and ${items.last}';
  }

  // --- The local assistant ---------------------------------------------------

  /// Questions the assistant can always answer, with or without a model.
  static const List<String> quickQuestions = [
    'How many hours did I protect this week?',
    'What does my current schedule look like?',
    'Which days have the fewest protected hours?',
    'How can I improve my focus routine?',
  ];

  /// Answers [question] from recorded facts, or returns `null` when plain
  /// code has no answer for it. The assistant is read-only: it describes, and
  /// it has no access to anything that could change protection.
  static String? answer(String question, InsightsData data) {
    final text = question.toLowerCase();

    if (_mentions(text, [
      'unlock',
      'disable',
      'turn off',
      'bypass',
      'remove the block',
      'stop blocking',
    ])) {
      return 'I can only describe your setup - I cannot change or lift protection. Changes are made '
          'in the Schedule and Settings tabs, and anything that reduces protection waits '
          '${TimeFormat.delay(data.cooldownMinutes)} before it applies'
          '${data.strictMode ? '' : ' when strict mode is on'}.';
    }

    if (_mentions(text, ['schedule', 'routine look', 'what is blocked when', 'my hours'])) {
      final enabled = data.schedules.where((schedule) => schedule.isEnabled).toList();
      if (enabled.isEmpty) return 'You have no enabled schedules yet.';
      return enabled
          .map((schedule) {
            final windows = schedule.windows
                .map(
                  (window) =>
                      '${Weekdays.describe(window.weekdayMask)} '
                      '${TimeFormat.range(window.startMinute, window.endMinute, use24Hour: false)}',
                )
                .join('; ');
            return '${schedule.name}: $windows.';
          })
          .join('\n');
    }

    if (_mentions(text, ['fewest', 'least', 'lightest', 'which day'])) {
      final perDay = data.configuredMinutesPerWeekday;
      final least = Statistics.leastProtectedWeekday(perDay);
      return '${Weekdays.longNames[least]} has the fewest protected hours: '
          '${TimeFormat.minutes(perDay[least])}.';
    }

    if (_mentions(text, [
      'how many hours',
      'how much',
      'protected this week',
      'protect this week',
    ])) {
      final configured = TimeFormat.hours(data.configuredMinutesPerWeek);
      final buffer = StringBuffer(
        'Your schedule protects $configured ${_hours(data.configuredMinutesPerWeek)} per week.',
      );
      if (data.hasHistory) {
        buffer.write(
          ' So far this week a shield has been observed applied for '
          '${TimeFormat.minutes(data.observedMinutesThisWeek)}. iOS only reports a session once '
          'the phone is used inside a protected window, so this is normally lower than the '
          'scheduled time.',
        );
      }
      return buffer.toString();
    }

    if (_mentions(text, ['improve', 'better', 'suggest', 'advice', 'tips'])) {
      final ideas = suggestions(data);
      if (ideas.isEmpty) {
        return 'Your schedule already covers every day and your sleep. The most useful next step '
            'is usually consistency: keep the same windows for a few weeks before changing them.';
      }
      return ideas.map((idea) => '${idea.title}. ${idea.detail}').join('\n\n');
    }

    if (_mentions(text, ['streak', 'in a row'])) {
      if (!data.hasHistory) return 'There is no recorded history yet.';
      return 'Protection has stayed intact for ${data.streakDays} '
          '${data.streakDays == 1 ? 'day' : 'days'} in a row.';
    }
    return null;
  }

  static bool _mentions(String text, List<String> phrases) => phrases.any(text.contains);
}
