import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;

import '../platform/protection_gateway.dart';
import '../platform/protection_models.dart';

/// Structured logging for the Flutter layer.
///
/// Entries are forwarded to the native diagnostics log, which is off by
/// default, bounded, rotated, kept on the device and only ever leaves it when
/// the user chooses to share it.
///
/// What may be logged: what happened, in the developer's own words, plus
/// counts, codes and states. What must never be passed in: a PIN, anything a
/// user typed, a schedule's name or times, or text exchanged with the
/// on-device model. There is no API here that takes a user-supplied string by
/// accident - [category] and [message] are written by the caller.
class AppLogger {
  AppLogger(this._gateway);

  final ProtectionGateway _gateway;

  void debug(String category, String message) => _log(DiagnosticLevel.debug, category, message);
  void info(String category, String message) => _log(DiagnosticLevel.info, category, message);
  void notice(String category, String message) => _log(DiagnosticLevel.notice, category, message);
  void warning(String category, String message) => _log(DiagnosticLevel.warning, category, message);
  void error(String category, String message) => _log(DiagnosticLevel.error, category, message);

  /// Records that [operation] failed, using only the error's type and, for
  /// bridge failures, its code - never its free-form message.
  void failure(String category, String operation, Object error) {
    final detail = error is BridgeFailure ? error.code : error.runtimeType.toString();
    _log(DiagnosticLevel.error, category, '$operation failed ($detail)');
  }

  void _log(DiagnosticLevel level, String category, String message) {
    if (kDebugMode) {
      debugPrint('[${level.name}] $category: $message');
    }
    // Logging must never break the app or delay the caller.
    unawaited(_gateway.logDiagnostic(level, category, message).catchError((Object _) {}));
  }
}
