import 'package:material_ui/material_ui.dart';

import '../../core/platform/protection_gateway.dart';
import '../../core/theme/app_theme.dart';
import '../../features/schedules/domain/schedule_models.dart';

/// Icons, named by meaning so the choice of glyph lives in one place.
abstract final class SvIcons {
  static const IconData home = Icons.home_rounded;
  static const IconData schedule = Icons.calendar_month_rounded;
  static const IconData insights = Icons.insights_rounded;
  static const IconData settings = Icons.settings_rounded;
  static const IconData lock = Icons.lock_rounded;
  static const IconData shield = Icons.shield_rounded;
  static const IconData verified = Icons.verified_user_rounded;
  static const IconData warning = Icons.warning_amber_rounded;
  static const IconData error = Icons.error_outline_rounded;
  static const IconData info = Icons.info_outline_rounded;
  static const IconData pending = Icons.hourglass_bottom_rounded;
  static const IconData apps = Icons.apps_rounded;
  static const IconData web = Icons.public_rounded;
  static const IconData sparkle = Icons.auto_awesome_rounded;
  static const IconData add = Icons.add_rounded;
  static const IconData delete = Icons.delete_outline_rounded;
  static const IconData chevron = Icons.chevron_right_rounded;
  static const IconData partner = Icons.group_rounded;
  static const IconData pin = Icons.password_rounded;
  static const IconData bell = Icons.notifications_rounded;
  static const IconData privacy = Icons.privacy_tip_rounded;
  static const IconData offline = Icons.cloud_off_rounded;
  static const IconData streak = Icons.local_fire_department_rounded;
  static const IconData clock = Icons.schedule_rounded;
  static const IconData share = Icons.ios_share_rounded;
  static const IconData bug = Icons.bug_report_outlined;
  static const IconData theme = Icons.dark_mode_rounded;
  static const IconData chat = Icons.chat_bubble_outline_rounded;
  static const IconData send = Icons.arrow_upward_rounded;
  static const IconData check = Icons.check_circle_rounded;
  static const IconData close = Icons.close_rounded;
  static const IconData refresh = Icons.refresh_rounded;
  static const IconData back = Icons.arrow_back_ios_new_rounded;
  static const IconData lists = Icons.list_alt_rounded;
  static const IconData preview = Icons.date_range_rounded;
  static const IconData vow = Icons.handshake_rounded;
  static const IconData focus = Icons.timer_rounded;
  static const IconData mindful = Icons.self_improvement_rounded;
  static const IconData edit = Icons.edit_rounded;
  static const IconData vowKey = Icons.nfc_rounded;
  static const IconData qrCode = Icons.qr_code_scanner_rounded;

  static IconData forKind(ScheduleKind kind) => switch (kind) {
    ScheduleKind.office => Icons.work_rounded,
    ScheduleKind.sleep => Icons.bedtime_rounded,
    ScheduleKind.study => Icons.menu_book_rounded,
    ScheduleKind.gym => Icons.fitness_center_rounded,
    ScheduleKind.custom => Icons.tune_rounded,
  };
}

/// The standard surface for grouped content.
class SvCard extends StatelessWidget {
  const SvCard({super.key, required this.child, this.padding = const EdgeInsets.all(SvSpacing.md)});

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(padding: padding, child: child),
  );
}

/// A small uppercase label above a group of content.
class SvSectionHeader extends StatelessWidget {
  const SvSectionHeader(this.title, {super.key, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(SvSpacing.xs, SvSpacing.lg, SvSpacing.xs, SvSpacing.sm),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title.toUpperCase(),
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  letterSpacing: 0.8,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// A compact coloured label such as "Strict" or "Pending".
class SvPill extends StatelessWidget {
  const SvPill({super.key, required this.label, required this.color, this.icon});

  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 14, color: color), const SizedBox(width: 5)],
          Flexible(
            child: Text(
              label,
              style: Theme.of(context).textTheme.labelMedium
                  ?.copyWith(color: color, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

/// An inline notice: information, a caution or a problem.
class SvNotice extends StatelessWidget {
  const SvNotice({
    super.key,
    required this.message,
    this.title,
    this.tone = SvNoticeTone.info,
    this.action,
  });

  final String? title;
  final String message;
  final SvNoticeTone tone;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = SvStatusColors.of(context);
    final (color, icon) = switch (tone) {
      SvNoticeTone.info => (theme.colorScheme.onSurfaceVariant, SvIcons.info),
      SvNoticeTone.caution => (status.attention, SvIcons.warning),
      SvNoticeTone.problem => (status.problem, SvIcons.error),
      SvNoticeTone.positive => (status.protected, SvIcons.check),
    };
    return Container(
      padding: const EdgeInsets.all(SvSpacing.md),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(SvSpacing.radiusSmall),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(child: Icon(icon, color: color, size: 20)),
          const SizedBox(width: SvSpacing.sm + 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(title!, style: theme.textTheme.titleSmall),
                  ),
                Text(message, style: theme.textTheme.bodyMedium),
                if (action != null) Padding(padding: const EdgeInsets.only(top: 6), child: action),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

enum SvNoticeTone { info, caution, problem, positive }

/// A bullet point with an icon, used on the explanatory onboarding screens.
class SvBullet extends StatelessWidget {
  const SvBullet({super.key, required this.icon, required this.text, this.title});

  final IconData icon;
  final String? title;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: SvSpacing.sm),
      child: MergeSemantics(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: theme.colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 19, color: theme.colorScheme.primary),
              ),
            ),
            const SizedBox(width: SvSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (title != null) Text(title!, style: theme.textTheme.titleSmall),
                  Text(
                    text,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: title == null
                          ? theme.colorScheme.onSurface
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Renders an [AsyncValue]-like triple without every screen repeating itself.
class SvLoading extends StatelessWidget {
  const SvLoading({super.key, this.label = 'Loading'});

  final String label;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(SvSpacing.xl),
      child: Semantics(label: label, child: const CircularProgressIndicator.adaptive()),
    ),
  );
}

/// Shown when a bridge call fails. It never pretends the app is fine.
class SvFailure extends StatelessWidget {
  const SvFailure({super.key, required this.error, this.onRetry});

  final Object error;
  final VoidCallback? onRetry;

  static String describe(Object error) => switch (error) {
    BridgeFailure(:final message) => message,
    _ => 'Something went wrong while talking to the protection engine.',
  };

  @override
  Widget build(BuildContext context) {
    return SvNotice(
      tone: SvNoticeTone.problem,
      title: 'ScrollVow could not check its protection engine',
      message: describe(error),
      action: onRetry == null
          ? null
          : TextButton(onPressed: onRetry, child: const Text('Try again')),
    );
  }
}

/// A permanent banner for builds that cannot block anything.
class SvPreviewBanner extends StatelessWidget {
  const SvPreviewBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final status = SvStatusColors.of(context);
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        color: status.attention,
        padding: const EdgeInsets.symmetric(horizontal: SvSpacing.md, vertical: 6),
        child: Text(
          'Preview build: the protection engine is simulated. Nothing is being blocked.',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.labelMedium
              ?.copyWith(color: SvPalette.obsidian, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}

/// Animation duration that honours the system's Reduce Motion setting.
Duration svMotion(BuildContext context, [Duration normal = const Duration(milliseconds: 220)]) =>
    MediaQuery.disableAnimationsOf(context) ? Duration.zero : normal;

void showSvSnack(BuildContext context, String message) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}
