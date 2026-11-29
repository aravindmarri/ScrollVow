/// Format rules for the accountability PIN, mirrored from the native
/// `PinPolicy` so the entry screen can explain a problem as it is typed.
///
/// This is convenience only. The native vault validates again, derives the
/// stored verifier and enforces the attempt limits; the Flutter layer never
/// stores a PIN, never logs one and holds it only for the bridge call that
/// needs it.
abstract final class PinRules {
  static const int minimumLength = 4;
  static const int maximumLength = 8;

  /// A message describing what is wrong with [pin], or `null` when it is
  /// acceptable.
  static String? problemWith(String pin) {
    if (pin.length < minimumLength || pin.length > maximumLength) {
      return 'Use between $minimumLength and $maximumLength digits.';
    }
    if (!RegExp(r'^[0-9]+$').hasMatch(pin)) {
      return 'A PIN can only contain the digits 0 to 9.';
    }
    final digits = pin.codeUnits.map((unit) => unit - 0x30).toList();
    if (digits.toSet().length == 1) return _tooSimple;

    var ascending = true;
    var descending = true;
    for (var index = 1; index < digits.length; index++) {
      final step = digits[index] - digits[index - 1];
      if (step != 1) ascending = false;
      if (step != -1) descending = false;
    }
    if (ascending || descending) return _tooSimple;
    return null;
  }

  static const String _tooSimple =
      'That PIN is too easy to guess. Avoid repeated or sequential digits.';
}
