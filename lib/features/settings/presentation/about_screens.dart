import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/sv_widgets.dart';

class _Article extends StatelessWidget {
  const _Article({required this.title, required this.sections});

  final String title;
  final List<(String, String)> sections;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: () => context.go(Routes.settings),
          icon: const Icon(SvIcons.back),
          tooltip: 'Back',
        ),
        title: Text(title),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(SvSpacing.lg, SvSpacing.sm, SvSpacing.lg, SvSpacing.xl),
        children: [
          for (final (heading, body) in sections) ...[
            const SizedBox(height: SvSpacing.md),
            Semantics(header: true, child: Text(heading, style: theme.textTheme.titleMedium)),
            const SizedBox(height: SvSpacing.xs),
            Text(
              body,
              style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }
}

/// The limits of blocking on iOS, stated plainly. The same content, with
/// sources, is in docs/known-limitations.md.
class LimitationsScreen extends StatelessWidget {
  const LimitationsScreen({super.key});

  @override
  Widget build(BuildContext context) => const _Article(
    title: 'What ScrollVow cannot do',
    sections: [
      (
        'You can always switch it off in Settings',
        'ScrollVow is authorised for you as an individual. iOS lets the owner of an iPhone turn '
            'off an app’s Screen Time access at any time, in the Settings app under Screen Time. '
            'Doing so removes every shield immediately. No app is allowed to prevent this.',
      ),
      (
        'You can always delete the app',
        'Deleting ScrollVow removes its shields and schedules. The optional "refuse app deletion" '
            'setting asks iOS to block removing apps during protected hours, but iOS may not '
            'honour it for individual accounts and it has not been verified on every iOS version.',
      ),
      (
        'A stronger setup needs another person',
        'If you want a barrier you cannot remove yourself, ask someone you trust to set a Screen '
            'Time passcode on your iPhone in the Settings app, and to hold the ScrollVow partner PIN.',
      ),
      (
        'ScrollVow cannot see whether something is blocked',
        'iOS does the blocking and does not report it. ScrollVow knows what it asked for, and it '
            'knows when iOS last asked it to draw a shield. So Home says "Active" when your plan '
            'calls for a shield and ScrollVow’s own settings agree, and turns green only once a '
            'shield has been drawn. Protection health shows what each statement rests on.',
      ),
      (
        'Schedules follow the device clock',
        'iOS starts and ends protected windows by the device’s clock and time zone. ScrollVow '
            'keeps shields up when the clock or time zone changes unexpectedly, and measures the '
            'change delay with a clock that cannot be set by hand. After the iPhone is restarted '
            'it can no longer tell a clock that was moved forward from time spent switched off.',
      ),
      (
        'Shields appear when you next use the phone',
        'iOS delivers the start and end of a window when the device is next used, not at the '
            'exact second. A shield may appear or lift a few moments after the scheduled time.',
      ),
      (
        'Websites',
        'iOS blocks the domains you select in Safari and in apps that use the system web view. '
            'Other domains that show the same content are not covered, and some in-app browsers '
            'may not be either. iOS cannot block one section of an app or site, such as Shorts or '
            'Reels, while leaving the rest available.',
      ),
      (
        'How much can be blocked',
        'A blocked list can hold at most 50 apps, 50 categories and 50 websites, and iOS can watch '
            'at most 20 distinct daily time windows. Choosing whole categories keeps you well '
            'inside those limits. There is room for eight lists besides the main one.',
      ),
      (
        'Statistics',
        'ScrollVow knows when its own shield was applied and when its button was tapped. It '
            'cannot see how long you used any app, and it never estimates "time saved". Real '
            'Screen Time figures are drawn by iOS in a separate panel that ScrollVow cannot read.',
      ),
      (
        'Emergencies',
        'Emergency calls always work. ScrollVow only shields what you selected, so leave out any '
            'app you would need to reach someone urgently.',
      ),
    ],
  );
}

class PrivacyScreen extends StatelessWidget {
  const PrivacyScreen({super.key});

  @override
  Widget build(BuildContext context) => const _Article(
    title: 'Privacy',
    sections: [
      (
        'Nothing leaves your iPhone',
        'ScrollVow has no server and makes no network requests. There is no account, no '
            'analytics, no advertising, no crash reporting service and no cloud sync.',
      ),
      (
        'What is stored on the device',
        'Your schedules and settings, a record of when shields were applied, any shield messages '
            'you approved, and - if you set one - a one-way derivation of the partner PIN in the '
            'iOS Keychain. If your partner uses codes instead, the shared secret their '
            'authenticator app needs is kept in the Keychain; it is shown once, on this screen '
            'only, and never sent anywhere. VowKeys are kept as salted digests, never as the '
            'tag or code itself. The app’s database is excluded from iCloud and computer backups.',
      ),
      (
        'What ScrollVow cannot see',
        'Which apps or websites you chose to block. iOS hands ScrollVow opaque tokens, not names. '
            'It also cannot see your usage of any app: with a daily limit, iOS tells it only that '
            'the limit was reached, never how long anything was used.',
      ),
      (
        'Your calendar',
        'Read only if you allow it and choose calendars under Schedule, Calendar, and only while '
            'that screen is open. Event titles are shown there and never stored: ScrollVow keeps '
            'only which calendars you chose and which events you left out. It never changes your '
            'calendar, and protection it sets up names no event.',
      ),
      (
        'Apple Intelligence',
        'Off unless you turn it on. When on, requests are handled by Apple’s on-device model. '
            'ScrollVow does not use Private Cloud Compute or any other remote model, and what you '
            'type is not stored or logged.',
      ),
      (
        'Apple services this relies on',
        'Screen Time (Family Controls) authorises and enforces blocking. Granting access for the '
            'first time, and downloading Apple Intelligence models, are done by iOS and may need a '
            'connection. After that, everything works in aeroplane mode.',
      ),
      (
        'Diagnostics',
        'Off unless you turn them on. The log stays on the device, is limited in size, and is '
            'only shared if you choose Share diagnostics and pick where it goes.',
      ),
    ],
  );
}

class ShortcutsScreen extends StatelessWidget {
  const ShortcutsScreen({super.key});

  @override
  Widget build(BuildContext context) => const _Article(
    title: 'Shortcuts and Siri',
    sections: [
      (
        'Start a focus session',
        'Blocks your main list from now, for 5 to 240 minutes, like Vows, Focus session. Say '
            '"Start a focus session in ScrollVow", or add it to a shortcut from the Shortcuts app.',
      ),
      (
        'Check protection',
        'Says whether a ScrollVow schedule is protecting you this minute, and gives the answer to '
            'a shortcut as yes or no. It reads the rules; it cannot see what iOS is showing.',
      ),
      (
        'Let your day start it',
        'In the Shortcuts app, Automation, a shortcut can run by itself: when you arrive at the '
            'library or the office, at a time of day, when a Focus such as Work or Sleep turns on, '
            'or when you open an app you want to use less. Point it at Start a focus session.',
      ),
      (
        'Widgets',
        'Add the ScrollVow widget to the Home Screen or the Lock Screen to see whether you are '
            'protected and until when, or what comes next. It names only the kind of protection, '
            'such as Sleep, never a schedule or vow by its own name, because a Lock Screen can be '
            'seen by anyone nearby.',
      ),
      (
        'Why there is no shortcut to stop',
        'A shortcut can only add protection. Ending a session, removing a schedule and anything '
            'else that weakens protection stay in ScrollVow, behind the delay, your partner and '
            'your VowKeys, so an automation can never be used as a way round them.',
      ),
    ],
  );
}

class RecoveryScreen extends StatelessWidget {
  const RecoveryScreen({super.key});

  @override
  Widget build(BuildContext context) => const _Article(
    title: 'Recovery and help',
    sections: [
      (
        'I need to stop all blocking right now',
        'Open the Settings app, go to Screen Time, find ScrollVow under the apps with Screen Time '
            'access and turn it off. Every shield lifts immediately. This is always available to '
            'the owner of the iPhone.',
      ),
      (
        'A change I requested has not taken effect',
        'Changes that reduce protection wait for the change delay, and are applied the next time '
            'ScrollVow is opened after the wait. The Schedule tab lists everything that is waiting.',
      ),
      (
        'The PIN has been forgotten',
        'In Settings, choose Forgotten PIN. The reset needs no PIN but takes at least 72 hours, '
            'during which the existing PIN stays in force.',
      ),
      (
        'Home says "Access needed"',
        'Screen Time access was turned off. Tap Allow Screen Time access. iOS discards the list '
            'of blocked apps when access is removed, so you will be asked to choose them again.',
      ),
      (
        'Home says "Configuration problem"',
        'ScrollVow could not read its saved configuration. Use Restore configuration to rebuild '
            'it from the copy kept on this device. Shields that were already up stay up meanwhile.',
      ),
      (
        'A shield did not appear on time',
        'Open ScrollVow once: it re-checks the schedule and applies anything that is due. If it '
            'keeps happening, turn on Developer diagnostics in Settings and share the log with the '
            'project.',
      ),
      (
        'I want to know what state protection is in',
        'On Home, open Protection health. It shows what your plan calls for, whether ScrollVow’s '
            'own settings match it, and whether iOS has been seen to draw a shield. A problem that '
            'can be put right from the app has a button for it.',
      ),
      (
        'I am not sure what a schedule will do',
        'On the Schedule tab, Preview the next 7 days lists the coming days hour by hour, with '
            'the changes that are waiting. It shows what your rules say will happen, not what the '
            'iPhone is doing.',
      ),
    ],
  );
}
