import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../app/routes.dart';
import '../../../core/platform/protection_models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/sv_widgets.dart';
import '../../protection/presentation/change_flow.dart';
import '../../protection/presentation/protection_controllers.dart';
import '../data/backup_service.dart';
import '../domain/backup_document.dart';
import 'backup_screen.dart';

/// Onboarding → Restore from a backup.
///
/// Only reachable before protection is active, so a restore can never be
/// used to replace a stricter configuration with a weaker one: it is a first
/// activation, with every check a first activation has.
class RestoreScreen extends ConsumerStatefulWidget {
  const RestoreScreen({super.key});

  @override
  ConsumerState<RestoreScreen> createState() => _RestoreScreenState();
}

class _RestoreScreenState extends ConsumerState<RestoreScreen> {
  final _passphrase = TextEditingController();
  bool _picked = false;
  bool _working = false;
  bool _confirmed = false;
  String? _problem;
  BackupDocument? _document;

  @override
  void dispose() {
    _passphrase.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    setState(() {
      _working = true;
      _problem = null;
    });
    try {
      final picked = await ref.read(gatewayProvider).pickBackup();
      if (!mounted) return;
      setState(() {
        _picked = picked;
        _document = null;
        if (!picked) _problem = 'No file was chosen.';
      });
    } on Object catch (error) {
      if (mounted) setState(() => _problem = SvFailure.describe(error));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _open() async {
    setState(() {
      _working = true;
      _problem = null;
    });
    try {
      final result = await ref.read(gatewayProvider).openBackup(_passphrase.text);
      if (!mounted) return;
      switch (result.outcome) {
        case BackupOpenOutcome.opened:
          final document = BackupDocument.decode(result.contents ?? '');
          setState(() {
            _document = document;
            _problem = document == null
                ? 'The file opened, but this version of ScrollVow cannot read it.'
                : null;
            if (document != null) _passphrase.clear();
          });
        case BackupOpenOutcome.cannotOpen:
          setState(() => _problem = 'That passphrase does not open this backup.');
        case BackupOpenOutcome.notABackup:
          setState(() {
            _picked = false;
            _problem = 'That file is not a ScrollVow backup.';
          });
        case BackupOpenOutcome.noFile:
          setState(() {
            _picked = false;
            _problem = 'Choose the backup file first.';
          });
      }
    } on Object catch (error) {
      if (mounted) setState(() => _problem = SvFailure.describe(error));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _restore(BackupDocument document) async {
    final controller = ref.read(policyProvider.notifier);
    final service = ref.read(backupServiceProvider);
    final logger = ref.read(loggerProvider);
    setState(() {
      _working = true;
      _problem = null;
    });
    try {
      final result = await controller.activate(document.activation);
      if (result.outcome != PolicyChangeOutcome.applied) {
        if (mounted) {
          setState(() => _problem = result.message ?? 'The backup could not be restored.');
        }
        return;
      }
      logger.notice('backup', 'restored');
      try {
        await service.restoreExtras(document);
      } on Object catch (error) {
        // Protection is active; only messages or alternatives are missing.
        logger.failure('backup', 'restore extras', error);
      }
      // The router leaves onboarding once the policy reads as activated.
    } on Object catch (error) {
      logger.failure('backup', 'restore', error);
      if (mounted) setState(() => _problem = SvFailure.describe(error));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final document = _document;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Restore a backup'),
        leading: BackButton(onPressed: () => context.go(Routes.onboarding)),
      ),
      body: ListView(
        padding: const EdgeInsets.all(SvSpacing.md),
        children: [
          Text(
            'Bring back a configuration saved with Settings, Back up, on this phone or another.',
            style: theme.textTheme.bodyLarge,
          ),
          const SizedBox(height: SvSpacing.md),
          const SvNotice(message: backupLeavesOut),
          if (_problem != null) ...[
            const SizedBox(height: SvSpacing.md),
            SvNotice(tone: SvNoticeTone.problem, message: _problem!),
          ],
          const SvSectionHeader('1. The file'),
          SvCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FilledButton.tonalIcon(
                  key: const Key('restore-pick'),
                  onPressed: _working ? null : _pick,
                  icon: const Icon(SvIcons.web),
                  label: Text(
                    _picked || document != null ? 'Choose another file' : 'Choose the backup file',
                  ),
                ),
                if (_picked && document == null) ...[
                  const SizedBox(height: SvSpacing.md),
                  TextField(
                    key: const Key('restore-passphrase'),
                    controller: _passphrase,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(labelText: 'Passphrase'),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: SvSpacing.sm),
                  FilledButton(
                    key: const Key('restore-open'),
                    onPressed: _working || _passphrase.text.length < minimumPassphraseLength
                        ? null
                        : _open,
                    child: const Text('Open'),
                  ),
                ],
              ],
            ),
          ),
          if (document != null) ..._confirmation(context, document),
        ],
      ),
    );
  }

  List<Widget> _confirmation(BuildContext context, BackupDocument document) {
    final theme = Theme.of(context);
    final authorization = ref.watch(authorizationProvider).value;
    final selection = ref.watch(selectionProvider).value;
    final needsMainList = document.activation.schedules.any(
      (schedule) => schedule.listSlot == SelectionList.mainSlot,
    );
    final authorized = authorization?.isApproved ?? false;
    final chosen = !needsMainList || (selection != null && !selection.isEmpty);
    final ready = authorized && chosen && _confirmed && !_working;

    return [
      const SvSectionHeader('2. What it holds'),
      SvCard(
        key: const Key('restore-summary'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Saved ${document.createdAt.day}/${document.createdAt.month}/${document.createdAt.year}',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: SvSpacing.xs),
            for (final line in document.describe()) Text('• $line'),
          ],
        ),
      ),
      const SvSectionHeader('3. On this phone'),
      SvCard(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            ListTile(
              key: const Key('restore-authorize'),
              leading: Icon(authorized ? SvIcons.check : SvIcons.shield),
              title: const Text('Screen Time access'),
              subtitle: Text(authorized ? 'Allowed' : 'Needed before anything can be blocked'),
              onTap: authorized ? null : () => ref.read(authorizationProvider.notifier).request(),
            ),
            if (needsMainList) ...[
              const Divider(indent: SvSpacing.md),
              ListTile(
                key: const Key('restore-choose-apps'),
                leading: Icon(chosen ? SvIcons.check : SvIcons.apps),
                title: const Text('What to block'),
                subtitle: Text(
                  chosen ? selection!.description : 'Choose the apps and websites again',
                ),
                onTap: authorized ? () => runSelectionChange(context, ref, announce: false) : null,
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: SvSpacing.md),
      CheckboxListTile.adaptive(
        key: const Key('restore-confirm'),
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        value: _confirmed,
        onChanged: (value) => setState(() => _confirmed = value ?? false),
        title: Text(
          document.activation.strictMode
              ? 'I understand that this protection starts now, and that weakening it waits like '
                    'any other change.'
              : 'I understand that this protection starts now.',
        ),
      ),
      const SizedBox(height: SvSpacing.sm),
      FilledButton(
        key: const Key('restore-activate'),
        onPressed: ready ? () => _restore(document) : null,
        child: Text(_working ? 'Restoring…' : 'Restore and activate'),
      ),
    ];
  }
}
