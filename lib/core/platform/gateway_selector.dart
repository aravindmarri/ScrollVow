import 'package:flutter/foundation.dart';

import 'fake_protection_gateway.dart';
import 'pigeon_protection_gateway.dart';
import 'protection_gateway.dart';

/// Decides which gateway the app talks to.
///
/// * On iOS the answer is always the real native engine.
/// * In a release build the answer is always the real native engine, whatever
///   the platform and whatever flags were passed. A simulated bridge must
///   never be presentable as protection in a build a user could receive.
/// * In a debug or profile build on another platform (a developer previewing
///   the UI on Windows, for example) the in-memory gateway is used, and the UI
///   shows a permanent "nothing is being blocked" banner because
///   [ProtectionGateway.enforcesProtection] is false.
ProtectionGateway selectGateway({
  bool isReleaseMode = kReleaseMode,
  TargetPlatform? platform,
}) {
  final target = platform ?? defaultTargetPlatform;
  if (isReleaseMode || target == TargetPlatform.iOS) {
    return PigeonProtectionGateway();
  }
  return FakeProtectionGateway();
}

/// True when the app is running somewhere it can never protect anything:
/// a release build on a platform other than iOS.
bool isUnsupportedPlatform({bool isReleaseMode = kReleaseMode, TargetPlatform? platform}) =>
    isReleaseMode && (platform ?? defaultTargetPlatform) != TargetPlatform.iOS;
