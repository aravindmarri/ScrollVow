import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/platform/protection_models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/sv_widgets.dart';

/// The VowKeys registered on this iPhone, as the native side reports them.
final vowKeyStatusProvider = FutureProvider.autoDispose<VowKeyStatus>(
  (ref) => ref.watch(gatewayProvider).getVowKeyStatus(),
);

/// Asks the user to scan one of their VowKeys. Returns true when a
/// registered key was shown; it then counts for the next weakening change.
///
/// A VowKey is friction, not a password: the change still waits for its
/// delay afterwards.
Future<bool> showVowKeyPrompt(BuildContext context, WidgetRef ref, {required String reason}) async {
  final gateway = ref.read(gatewayProvider);
  final VowKeyStatus status;
  try {
    status = await gateway.getVowKeyStatus();
  } on Object catch (error) {
    if (context.mounted) showSvSnack(context, SvFailure.describe(error));
    return false;
  }
  if (!context.mounted) return false;
  final kinds = {for (final key in status.keys) key.kind};

  final kind = await showModalBottomSheet<VowKeyKind>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(SvSpacing.md, 0, SvSpacing.md, SvSpacing.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Show your VowKey', style: Theme.of(sheetContext).textTheme.titleMedium),
            const SizedBox(height: SvSpacing.xs),
            Text(reason),
            const SizedBox(height: SvSpacing.md),
            if (kinds.contains(VowKeyKind.nfc))
              FilledButton.icon(
                key: const Key('vowkey-scan-nfc'),
                onPressed: status.nfcAvailable
                    ? () => Navigator.of(sheetContext).pop(VowKeyKind.nfc)
                    : null,
                icon: const Icon(SvIcons.vowKey),
                label: const Text('Scan an NFC tag'),
              ),
            if (kinds.contains(VowKeyKind.qr)) ...[
              const SizedBox(height: SvSpacing.sm),
              FilledButton.tonalIcon(
                key: const Key('vowkey-scan-qr'),
                onPressed: status.cameraAvailable
                    ? () => Navigator.of(sheetContext).pop(VowKeyKind.qr)
                    : null,
                icon: const Icon(SvIcons.qrCode),
                label: const Text('Scan a QR code'),
              ),
            ],
            const SizedBox(height: SvSpacing.sm),
            TextButton(
              onPressed: () => Navigator.of(sheetContext).pop(),
              child: const Text('Cancel'),
            ),
          ],
        ),
      ),
    ),
  );
  if (kind == null || !context.mounted) return false;

  final VowKeyResult result;
  try {
    result = await gateway.presentVowKey(kind);
  } on Object catch (error) {
    if (context.mounted) showSvSnack(context, SvFailure.describe(error));
    return false;
  }
  ref.invalidate(vowKeyStatusProvider);
  if (!context.mounted) return false;
  switch (result.outcome) {
    case VowKeyOutcome.done:
      return true;
    case VowKeyOutcome.cancelled:
      return false;
    case VowKeyOutcome.unavailable:
    case VowKeyOutcome.notRecognised:
    case VowKeyOutcome.rejected:
      showSvSnack(context, result.message ?? 'That VowKey could not be read.');
      return false;
  }
}
