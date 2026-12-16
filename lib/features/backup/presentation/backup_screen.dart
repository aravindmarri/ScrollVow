import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/sv_widgets.dart';
import '../data/backup_service.dart';

/// The shortest passphrase a backup accepts. The native side checks again.
const int minimumPassphraseLength = 8;

/// What a backup keeps and what it leaves out, said the same way on both
/// screens.
const String backupKeeps =
    'Kept: your schedules, vows, blocked list names, daily limits, strict mode, shield '
    'messages and alternatives to scrolling.';
const String backupLeavesOut =
    'Not kept: which apps are blocked (iOS ties that to this install), your partner PIN or '
    'codes, VowKeys and your history. After a restore you choose the apps again, and your '
    'partner sets up again with you.';

/// Settings → Back up: a sealed file the user keeps wherever they like.
class BackupScreen extends ConsumerStatefulWidget {
  const BackupScreen({super.key});

  @override
  ConsumerState<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends ConsumerState<BackupScreen> {
  final _passphrase = TextEditingController();
  final _repeat = TextEditingController();
  bool _working = false;

  @override
  void dispose() {
    _passphrase.dispose();
    _repeat.dispose();
    super.dispose();
  }

  String? get _problem {
    if (_passphrase.text.length < minimumPassphraseLength) {
      return 'Use at least $minimumPassphraseLength characters.';
    }
    if (_passphrase.text != _repeat.text) return 'The two passphrases differ.';
    return null;
  }

  Future<void> _save() async {
    final passphrase = _passphrase.text;
    setState(() => _working = true);
    try {
      final document = await ref.read(backupServiceProvider).current();
      if (!mounted) return;
      if (document == null) {
        showSvSnack(context, 'There is nothing to back up until protection is active.');
        return;
      }
      final kept = await ref.read(gatewayProvider).exportBackup(document.encode(), passphrase);
      if (!mounted) return;
      showSvSnack(context, kept ? 'Backup saved.' : 'The backup was not saved.');
      if (kept) {
        _passphrase.clear();
        _repeat.clear();
      }
    } on Object catch (error) {
      ref.read(loggerProvider).failure('backup', 'export', error);
      if (mounted) showSvSnack(context, SvFailure.describe(error));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final problem = _problem;
    return Scaffold(
      appBar: AppBar(title: const Text('Back up')),
      body: ListView(
        padding: const EdgeInsets.all(SvSpacing.md),
        children: [
          Text(
            'A backup is a file sealed with a passphrase you choose. ScrollVow never sends it '
            'anywhere: you decide where to keep it, such as Files or iCloud Drive. Without the '
            'passphrase nobody can open it, including you.',
            style: theme.textTheme.bodyLarge,
          ),
          const SizedBox(height: SvSpacing.md),
          const SvNotice(message: backupKeeps),
          const SizedBox(height: SvSpacing.sm),
          const SvNotice(message: backupLeavesOut),
          const SvSectionHeader('Passphrase'),
          SvCard(
            child: Column(
              children: [
                TextField(
                  key: const Key('backup-passphrase'),
                  controller: _passphrase,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(labelText: 'Passphrase'),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: SvSpacing.sm),
                TextField(
                  key: const Key('backup-passphrase-repeat'),
                  controller: _repeat,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: 'The same passphrase again',
                    errorText: _repeat.text.isEmpty ? null : problem,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ],
            ),
          ),
          const SizedBox(height: SvSpacing.md),
          FilledButton.icon(
            key: const Key('backup-save'),
            onPressed: problem == null && !_working ? _save : null,
            icon: const Icon(SvIcons.lock),
            label: Text(_working ? 'Sealing…' : 'Save an encrypted backup'),
          ),
        ],
      ),
    );
  }
}
