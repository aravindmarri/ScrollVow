import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/platform/protection_models.dart';
import '../../../core/security/pin_rules.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/sv_widgets.dart';
import '../../protection/presentation/protection_controllers.dart';

/// An obscured numeric field for the accountability PIN.
///
/// Autocorrect, suggestions and autofill are off so the keyboard does not
/// learn or offer the value, and nothing typed here is logged or stored by the
/// Flutter layer.
class PinField extends StatelessWidget {
  const PinField({
    super.key,
    required this.controller,
    required this.label,
    this.errorText,
    this.autofocus = false,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String label;
  final String? errorText;
  final bool autofocus;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      autofocus: autofocus,
      obscureText: true,
      obscuringCharacter: '•',
      enableSuggestions: false,
      autocorrect: false,
      enableIMEPersonalizedLearning: false,
      autofillHints: const <String>[],
      keyboardType: TextInputType.number,
      textInputAction: TextInputAction.done,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(PinRules.maximumLength),
      ],
      style: Theme.of(context).textTheme.headlineSmall?.copyWith(letterSpacing: 6),
      decoration: InputDecoration(labelText: label, errorText: errorText, errorMaxLines: 3),
      onSubmitted: onSubmitted,
    );
  }
}

/// Asks for the accountability PIN and returns it, or `null` when cancelled.
///
/// The value is returned to the caller for a single bridge call. If the engine
/// rejects it, the caller shows this sheet again with [errorText].
///
/// With [partnerCodes] it asks instead for the six-digit code the partner's
/// authenticator app shows, which they can read out from anywhere.
Future<String?> showPinEntrySheet(
  BuildContext context, {
  required String reason,
  String? errorText,
  bool partnerCodes = false,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) =>
        _PinEntrySheet(reason: reason, errorText: errorText, partnerCodes: partnerCodes),
  );
}

class _PinEntrySheet extends StatefulWidget {
  const _PinEntrySheet({required this.reason, this.errorText, this.partnerCodes = false});

  final String reason;
  final String? errorText;
  final bool partnerCodes;

  @override
  State<_PinEntrySheet> createState() => _PinEntrySheetState();
}

class _PinEntrySheetState extends State<_PinEntrySheet> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final pin = _controller.text;
    if (pin.length < PinRules.minimumLength) return;
    Navigator.of(context).pop(pin);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(
        left: SvSpacing.md,
        right: SvSpacing.md,
        bottom: MediaQuery.viewInsetsOf(context).bottom + SvSpacing.md,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.partnerCodes ? 'Code from your partner' : 'Accountability PIN',
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: SvSpacing.xs),
          Text(
            widget.partnerCodes
                ? 'Ask your accountability partner for the six-digit ScrollVow code their '
                      'authenticator app shows now. They can read it to you from anywhere.'
                : widget.reason,
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: SvSpacing.md),
          PinField(
            controller: _controller,
            label: widget.partnerCodes ? 'Code' : 'PIN',
            errorText: widget.errorText,
            autofocus: true,
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: SvSpacing.md),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Cancel'),
                ),
              ),
              const SizedBox(width: SvSpacing.sm),
              Expanded(
                child: FilledButton(onPressed: _submit, child: const Text('Continue')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Lets a trusted person choose (or change) the accountability PIN. Returns
/// true when a PIN was saved.
Future<bool> showPinSetupSheet(BuildContext context, {required bool isChange}) async {
  final saved = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => _PinSetupSheet(isChange: isChange),
  );
  return saved ?? false;
}

class _PinSetupSheet extends ConsumerStatefulWidget {
  const _PinSetupSheet({required this.isChange});

  final bool isChange;

  @override
  ConsumerState<_PinSetupSheet> createState() => _PinSetupSheetState();
}

class _PinSetupSheetState extends ConsumerState<_PinSetupSheet> {
  final _current = TextEditingController();
  final _first = TextEditingController();
  final _second = TextEditingController();
  String? _currentError;
  String? _firstError;
  String? _secondError;
  bool _saving = false;

  @override
  void dispose() {
    _current.dispose();
    _first.dispose();
    _second.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final formatProblem = PinRules.problemWith(_first.text);
    setState(() {
      _currentError = null;
      _firstError = formatProblem;
      _secondError = formatProblem == null && _first.text != _second.text
          ? 'The two entries do not match.'
          : null;
    });
    if (_firstError != null || _secondError != null) return;

    setState(() => _saving = true);
    PinOperationResult result;
    try {
      result = await ref
          .read(accountabilityProvider.notifier)
          .setPin(_first.text, currentPin: widget.isChange ? _current.text : null);
    } on Object {
      result = const PinOperationResult(
        result: PinResult.failed,
        message: 'The PIN could not be saved.',
      );
    }
    if (!mounted) return;
    setState(() => _saving = false);

    if (result.isSuccess) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      switch (result.result) {
        case PinResult.invalidFormat:
          _firstError = result.message;
        case PinResult.incorrect:
        case PinResult.lockedOut:
        case PinResult.currentPinRequired:
          _currentError = result.lockoutSeconds > 0
              ? 'Too many incorrect attempts. Try again in '
                    '${(result.lockoutSeconds / 60).ceil()} min.'
              : result.message;
        case PinResult.success:
        case PinResult.notSet:
        case PinResult.failed:
        case PinResult.cancelled:
          _secondError = result.message ?? 'The PIN could not be saved.';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(
        left: SvSpacing.md,
        right: SvSpacing.md,
        bottom: MediaQuery.viewInsetsOf(context).bottom + SvSpacing.md,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.isChange ? 'Change the PIN' : 'Hand your phone to someone you trust',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: SvSpacing.xs),
            Text(
              'They choose a PIN and keep it to themselves. After that, any change that reduces '
              'your protection needs their PIN before it can even be requested - and it still '
              'waits out the change delay.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: SvSpacing.md),
            if (widget.isChange) ...[
              PinField(controller: _current, label: 'Current PIN', errorText: _currentError),
              const SizedBox(height: SvSpacing.sm),
            ],
            PinField(
              controller: _first,
              label: 'New PIN (${PinRules.minimumLength}-${PinRules.maximumLength} digits)',
              errorText: _firstError,
              autofocus: !widget.isChange,
            ),
            const SizedBox(height: SvSpacing.sm),
            PinField(
              controller: _second,
              label: 'Enter it again',
              errorText: _secondError,
              onSubmitted: (_) => _save(),
            ),
            const SizedBox(height: SvSpacing.md),
            const SvNotice(
              message:
                  'The PIN is never stored. Only a salted, one-way derivation of it is kept in '
                  'the iOS Keychain on this device. If it is forgotten, it can be reset from '
                  'Settings after a waiting period of at least 72 hours.',
            ),
            const SizedBox(height: SvSpacing.md),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? 'Saving…' : 'Save PIN'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
