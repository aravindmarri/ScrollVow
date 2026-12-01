import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// The bridge is the only way the Flutter layer (and anything running in it)
// can reach the protection engine. These tests read the Pigeon definition and
// pin down its shape: there is no call that lifts shields, and the calls that
// change policy are exactly the ones the native strict-mode engine validates.

/// Runs while the test file is being loaded, where `expect` is not allowed, so
/// a missing definition is reported by throwing.
List<String> _hostApiMethods() {
  final source = File('pigeons/protection_api.dart').readAsStringSync();
  final start = source.indexOf('abstract class ProtectionHostApi');
  if (start < 0) {
    throw StateError('ProtectionHostApi not found in the Pigeon definition');
  }
  final body = source.substring(start);
  final pattern = RegExp(r'^\s+[A-Za-z<>?, ]+\s+(\w+)\(', multiLine: true);
  return [for (final match in pattern.allMatches(body)) match.group(1)!];
}

void main() {
  final methods = _hostApiMethods();

  test('the definition was parsed', () {
    expect(methods, contains('requestPolicyChange'));
    expect(methods.length, greaterThan(20));
  });

  test('no call lifts, clears or bypasses protection', () {
    const forbidden = [
      'clear',
      'disable',
      'unlock',
      'bypass',
      'ignore',
      'snooze',
      'override',
      'removeshield',
      'stopmonitoring',
      'revoke',
      'setpolicy',
      'resetpolicy',
      'deletepolicy',
    ];
    for (final method in methods) {
      for (final word in forbidden) {
        expect(
          method.toLowerCase().contains(word),
          isFalse,
          reason: 'bridge method "$method" looks like a way around protection ("$word")',
        );
      }
    }
  });

  test('the calls that can change what is enforced are the validated ones', () {
    // Every other method either reads, or changes something that cannot
    // weaken enforcement (a preference, a PIN being set, a log line).
    const policyChanging = {
      'presentActivityPicker',
      'activateProtection',
      'requestPolicyChange',
      'cancelPendingChange',
    };
    expect(methods.toSet().containsAll(policyChanging), isTrue);

    final suspicious = methods.where(
      (method) =>
          !policyChanging.contains(method) &&
          RegExp(r'(Schedule|Policy|Selection|Shield|Strict)').hasMatch(method) &&
          !method.startsWith('get') &&
          !method.startsWith('preview') &&
          method != 'registerSchedules' &&
          method != 'setApprovedShieldMessages' &&
          // Works out what the rules say will happen. It reads the policy and
          // writes nothing; see `AppEngine.simulate`.
          method != 'simulatePolicy',
    );
    expect(suspicious, isEmpty, reason: 'unreviewed policy-related bridge methods: $suspicious');
  });

  test('blocked lists cross the bridge as a slot number, never as their contents', () {
    final source = File('pigeons/protection_api.dart').readAsStringSync();
    expect(source, contains('SelectionSummaryDto presentActivityPicker(int slot)'));
    expect(source, contains('SelectionSummaryDto getSelectionSummary(int slot)'));
    // A list is created, renamed and deleted through the validated call, so
    // there is no separate method for it that could skip the rules.
    expect(methods.where((method) => method.contains('List')), isEmpty);
  });

  test('tokens cannot cross the bridge', () {
    final source = File('pigeons/protection_api.dart').readAsStringSync();
    // Counts are the only selection data in any DTO.
    expect(source.contains('ApplicationToken'), isFalse);
    expect(source.contains('bundleIdentifier'), isFalse);
    expect(source.contains('Uint8List'), isFalse);
  });
}
