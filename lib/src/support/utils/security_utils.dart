import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

/// Security utilities for constant-time comparisons and cryptographically
/// secure token generation.
class SecurityUtils {
  SecurityUtils._();

  static final Random _secureRandom = Random.secure();

  /// Compares two byte lists in constant time to prevent timing side-channel
  /// attacks.
  ///
  /// Returns `true` if both lists have the exact same length and identical
  /// bytes, `false` otherwise.
  static bool constantTimeBytesEquals(List<int> a, List<int> b) {
    final maxLen = a.length > b.length ? a.length : b.length;
    var diff = a.length ^ b.length;

    for (var i = 0; i < maxLen; i++) {
      final byteA = i < a.length ? a[i] : 0;
      final byteB = i < b.length ? b[i] : 0;
      diff |= byteA ^ byteB;
    }

    return diff == 0;
  }

  /// Compares two UTF-8 strings in constant time to prevent timing attacks.
  static bool constantTimeEquals(String a, String b) {
    return constantTimeBytesEquals(utf8.encode(a), utf8.encode(b));
  }

  /// Generates [byteLength] cryptographically secure random bytes.
  static Uint8List generateRandomBytes([int byteLength = 32]) {
    if (byteLength <= 0) {
      throw ArgumentError.value(
        byteLength,
        'byteLength',
        'Must be a positive integer.',
      );
    }

    final bytes = Uint8List(byteLength);
    for (var i = 0; i < byteLength; i++) {
      bytes[i] = _secureRandom.nextInt(256);
    }
    return bytes;
  }

  /// Generates a URL-safe base64 token without padding using [Random.secure].
  static String generateSecureToken([int byteLength = 32]) {
    final bytes = generateRandomBytes(byteLength);
    return base64UrlEncode(bytes).replaceAll('=', '');
  }
}
