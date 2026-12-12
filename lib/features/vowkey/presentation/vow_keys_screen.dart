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
import 'vow_key_prompt.dart';

/// VowKey: an NFC tag or a printed QR code, kept somewhere inconvenient,
/// that must be scanned before protection can be weakened.
class VowKeysScreen extends ConsumerWidget {
  const VowKeysScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(vowKeyStatusProvider);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: () => context.go(Routes.settings),
          icon: const Icon(SvIcons.back),
          tooltip: 'Back',
        ),
        title: const Text('VowKeys'),
      ),
      body: switch (status) {
        AsyncData(:final value) => _VowKeysBody(status: value),
        AsyncError(:final error) => Padding(
          padding: const EdgeInsets.all(SvSpacing.md),
          child: SvFailure(error: error, onRetry: () => ref.invalidate(vowKeyStatusProvider)),
        ),
        _ => const SvLoading(label: 'Loading your VowKeys'),
      },
    );
  }
}

class _VowKeysBody extends ConsumerWidget {
  const _VowKeysBody({required this.status});

  final VowKeyStatus status;

  static const int maximumKeys = 3;

  Future<void> _report(
    BuildContext context,
    WidgetRef ref,
    VowKeyResult result,
    String done,
  ) async {
    ref.invalidate(vowKeyStatusProvider);
    if (!context.mounted) return;
    switch (result.outcome) {
      case VowKeyOutcome.done:
        showSvSnack(context, done);
      case VowKeyOutcome.cancelled:
        break;
      case VowKeyOutcome.unavailable:
      case VowKeyOutcome.notRecognised:
      case VowKeyOutcome.rejected:
        showSvSnack(context, result.message ?? 'Nothing was changed.');
    }
  }

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final choice = await showDialog<(String, VowKeyKind)>(
      context: context,
      builder: (dialogContext) => _AddKeyDialog(status: status),
    );
    if (choice == null || !context.mounted) return;
    final (name, kind) = choice;
    try {
      final result = await ref.read(gatewayProvider).registerVowKey(kind, name);
      if (context.mounted) await _report(context, ref, result, 'VowKey added.');
    } on Object catch (error) {
      if (context.mounted) showSvSnack(context, SvFailure.describe(error));
    }
  }

  Future<void> _remove(BuildContext context, WidgetRef ref, VowKey key) async {
    final shown = await showVowKeyPrompt(
      context,
      ref,
      reason: 'Removing a VowKey weakens your protection, so it needs one of your VowKeys.',
    );
    if (!shown || !context.mounted) return;
    try {
      final result = await ref.read(gatewayProvider).removeVowKey(key.id);
      if (context.mounted) await _report(context, ref, result, 'Removed “${key.name}”.');
    } on Object catch (error) {
      if (context.mounted) showSvSnack(context, SvFailure.describe(error));
    }
  }

  Future<void> _requestReset(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Lost your VowKeys?'),
        content: const Text(
          'Every VowKey will be forgotten in 72 hours. Until then they are still needed. '
          'You can withdraw the request at any time.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Keep them'),
          ),
          FilledButton(
            key: const Key('vowkey-reset-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Forget in 72 hours'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      final result = await ref.read(gatewayProvider).requestVowKeyReset();
      if (context.mounted) {
        await _report(context, ref, result, 'Your VowKeys will be forgotten in 72 hours.');
      }
    } on Object catch (error) {
      if (context.mounted) showSvSnack(context, SvFailure.describe(error));
    }
  }

  Future<void> _cancelReset(BuildContext context, WidgetRef ref) async {
    try {
      final result = await ref.read(gatewayProvider).cancelVowKeyReset();
      if (context.mounted) await _report(context, ref, result, 'Your VowKeys are kept.');
    } on Object catch (error) {
      if (context.mounted) showSvSnack(context, SvFailure.describe(error));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final now = ref.watch(clockProvider).now();
    final resetDue = status.resetDueAt;
    final canAdd =
        status.keys.length < maximumKeys && (status.nfcAvailable || status.cameraAvailable);

    return ListView(
      padding: const EdgeInsets.fromLTRB(SvSpacing.md, SvSpacing.sm, SvSpacing.md, SvSpacing.xl),
      children: [
        const SvNotice(
          message:
              'A VowKey is an NFC tag or a printed QR code you keep somewhere out of reach. Once '
              'you add one, every change that weakens your protection asks you to go and scan '
              'it. It is friction, not a password: a tag or code can be copied, and changes '
              'still wait for their delay.',
        ),
        if (resetDue != null) ...[
          const SizedBox(height: SvSpacing.sm),
          SvNotice(
            key: const Key('vowkey-reset-notice'),
            tone: SvNoticeTone.caution,
            message:
                'Every VowKey will be forgotten '
                '${TimeFormat.moment(resetDue, now, use24Hour: use24HourTime(context))}.',
            action: TextButton(
              key: const Key('vowkey-reset-cancel'),
              onPressed: () => _cancelReset(context, ref),
              child: const Text('Keep my VowKeys'),
            ),
          ),
        ],
        SvSectionHeader(
          'Your VowKeys',
          trailing: canAdd
              ? TextButton.icon(
                  key: const Key('vowkey-add'),
                  onPressed: () => _add(context, ref),
                  icon: const Icon(SvIcons.add),
                  label: const Text('Add'),
                )
              : null,
        ),
        if (status.keys.isEmpty)
          SvCard(
            key: const Key('vowkey-empty'),
            child: Text(
              'No VowKey yet. Nothing extra is asked for when you weaken your protection.',
              style: muted,
            ),
          ),
        for (final key in status.keys)
          Padding(
            padding: const EdgeInsets.only(bottom: SvSpacing.sm),
            child: SvCard(
              padding: EdgeInsets.zero,
              child: ListTile(
                key: Key('vowkey-${key.id}'),
                leading: ExcludeSemantics(
                  child: Icon(key.kind == VowKeyKind.nfc ? SvIcons.vowKey : SvIcons.qrCode),
                ),
                title: Text(key.name),
                subtitle: Text(
                  '${key.kind == VowKeyKind.nfc ? 'NFC tag' : 'QR code'} · added '
                  '${MaterialLocalizations.of(context).formatShortDate(key.addedAt)}',
                ),
                trailing: IconButton(
                  key: Key('vowkey-remove-${key.id}'),
                  onPressed: () => _remove(context, ref, key),
                  icon: const Icon(SvIcons.delete),
                  tooltip: 'Remove ${key.name}',
                ),
              ),
            ),
          ),
        if (!status.nfcAvailable && !status.cameraAvailable)
          Text('This device can read neither NFC tags nor QR codes.', style: muted),
        if (status.keys.isNotEmpty && resetDue == null) ...[
          const SizedBox(height: SvSpacing.md),
          TextButton(
            key: const Key('vowkey-reset'),
            onPressed: () => _requestReset(context, ref),
            child: const Text('I lost my VowKeys'),
          ),
        ],
        const SizedBox(height: SvSpacing.sm),
        Text(
          'An NFC tag must already hold some data (any NDEF record). Only a scrambled '
          'fingerprint of what a tag or code holds is kept, on this iPhone.',
          style: muted,
        ),
      ],
    );
  }
}

class _AddKeyDialog extends StatefulWidget {
  const _AddKeyDialog({required this.status});

  final VowKeyStatus status;

  @override
  State<_AddKeyDialog> createState() => _AddKeyDialogState();
}

class _AddKeyDialogState extends State<_AddKeyDialog> {
  final _controller = TextEditingController();
  late VowKeyKind _kind = widget.status.nfcAvailable ? VowKeyKind.nfc : VowKeyKind.qr;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add a VowKey'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          key: const Key('vowkey-name'),
          controller: _controller,
          autofocus: true,
          maxLength: 40,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Name', hintText: 'Tag on the fridge'),
        ),
        SegmentedButton<VowKeyKind>(
          segments: [
            ButtonSegment(
              value: VowKeyKind.nfc,
              label: const Text('NFC tag'),
              enabled: widget.status.nfcAvailable,
            ),
            ButtonSegment(
              value: VowKeyKind.qr,
              label: const Text('QR code'),
              enabled: widget.status.cameraAvailable,
            ),
          ],
          selected: {_kind},
          onSelectionChanged: (selection) => setState(() => _kind = selection.first),
        ),
      ],
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
      FilledButton(
        key: const Key('vowkey-scan'),
        onPressed: () => Navigator.of(context).pop((_controller.text, _kind)),
        child: const Text('Scan it'),
      ),
    ],
  );
}
