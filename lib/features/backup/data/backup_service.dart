import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../reset/data/reset_store.dart';
import '../../settings/presentation/shield_messages_controller.dart';
import '../domain/backup_document.dart';

final backupServiceProvider = Provider<BackupService>(BackupService.new);

/// Gathers what a backup holds, and puts back the parts that are not the
/// policy. The policy itself is restored by activation, through the native
/// engine's usual checks.
class BackupService {
  BackupService(this._ref);

  final Ref _ref;

  /// The configuration as last mirrored from the native engine, or `null`
  /// before protection has been activated.
  Future<BackupDocument?> current() async {
    final activation = await _ref.read(repositoryProvider).mirroredActivation();
    if (activation == null) return null;
    final messages = await _ref.read(shieldMessagesProvider.future);
    final alternatives = await _ref.read(resetStoreProvider).alternatives();
    return BackupDocument(
      createdAt: _ref.read(clockProvider).now(),
      activation: activation,
      shieldMessages: messages,
      resetAlternatives: [for (final alternative in alternatives) alternative.label],
    );
  }

  /// Restores the shield messages and the alternatives to scrolling. Called
  /// once activation has succeeded; a message that is refused (too long, a
  /// duplicate) is skipped rather than failing the restore.
  Future<void> restoreExtras(BackupDocument document) async {
    final messages = _ref.read(shieldMessagesProvider.notifier);
    for (final message in document.shieldMessages) {
      await messages.approve(message.text, fromModel: false, vowId: message.vowId);
    }
    if (document.resetAlternatives.isNotEmpty) {
      await _ref.read(resetStoreProvider).replaceAlternatives(document.resetAlternatives);
    }
  }
}
