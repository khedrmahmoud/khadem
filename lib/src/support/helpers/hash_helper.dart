import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../utils/security_utils.dart';

/// Cryptographic password hashing and verification utility.
///
/// Uses PBKDF2-HMAC-SHA256 with a per-password 16-byte random salt from
/// [Random.secure] and constant-time verification.
class HashHelper {
  /// Default PBKDF2 iteration count (OWASP 2023+ baseline for HMAC-SHA256
  /// balanced for Dart server throughput).
  static const int defaultIterations = 120000;

  /// Salt length in bytes.
  static const int saltLength = 16;

  /// Derived key length in bytes (256-bit).
  static const int keyLength = 32;

  static const String _prefix = r'$khadem$pbkdf2-sha256';
  static final RegExp _legacySha256Pattern = RegExp(r'^[a-fA-F0-9]{64}$');

  /// Hashes [password] using PBKDF2-HMAC-SHA256 with a unique random salt.
  ///
  /// Format: `$khadem$pbkdf2-sha256$<iterations>$<salt_b64>$<hash_b64>`
  static String hash(String password, {int iterations = defaultIterations}) {
    if (iterations < 10000) {
      throw ArgumentError.value(
        iterations,
        'iterations',
        'PBKDF2 iterations must be at least 10000.',
      );
    }

    final salt = SecurityUtils.generateRandomBytes(saltLength);
    final derived = _pbkdf2Sha256(
      utf8.encode(password),
      salt,
      iterations,
      keyLength,
    );

    final saltB64 = base64Encode(salt);
    final hashB64 = base64Encode(derived);
    return '$_prefix\$$iterations\$$saltB64\$$hashB64';
  }

  /// Verifies [raw] password against [hashed] in constant time.
  ///
  /// Supports both modern PBKDF2-HMAC-SHA256 hashes and legacy unsalted
  /// 64-character hex SHA-256 hashes for seamless migration.
  static bool verify(String raw, String hashed) {
    if (hashed.isEmpty) {
      return false;
    }

    if (hashed.startsWith('$_prefix\$')) {
      return _verifyPbkdf2(raw, hashed);
    }

    // Legacy unsalted SHA-256 fallback (constant-time)
    if (_legacySha256Pattern.hasMatch(hashed)) {
      final legacyDigest = sha256.convert(utf8.encode(raw)).toString();
      return SecurityUtils.constantTimeEquals(
        legacyDigest,
        hashed.toLowerCase(),
      );
    }

    return false;
  }

  /// Returns `true` if [hashed] is a legacy hash or uses fewer iterations
  /// than [iterations] and should be re-hashed on next successful login.
  static bool needsRehash(String hashed, {int iterations = defaultIterations}) {
    if (!hashed.startsWith('$_prefix\$')) {
      return true;
    }

    final parts = hashed.split(r'$');
    // Expected: ['', 'khadem', 'pbkdf2-sha256', '<iter>', '<salt>', '<hash>']
    if (parts.length != 6) {
      return true;
    }

    final parsedIterations = int.tryParse(parts[3]);
    if (parsedIterations == null || parsedIterations < iterations) {
      return true;
    }

    return false;
  }

  static bool _verifyPbkdf2(String raw, String hashed) {
    final parts = hashed.split(r'$');
    if (parts.length != 6) {
      return false;
    }

    final iterations = int.tryParse(parts[3]);
    if (iterations == null || iterations <= 0) {
      return false;
    }

    try {
      final salt = base64Decode(parts[4]);
      final expected = base64Decode(parts[5]);
      if (salt.isEmpty || expected.isEmpty) {
        return false;
      }

      final actual = _pbkdf2Sha256(
        utf8.encode(raw),
        salt,
        iterations,
        expected.length,
      );
      return SecurityUtils.constantTimeBytesEquals(actual, expected);
    } on FormatException {
      return false;
    }
  }

  static Uint8List _pbkdf2Sha256(
    List<int> passwordBytes,
    List<int> salt,
    int iterations,
    int length,
  ) {
    const hashLen = 32; // SHA-256 output size
    final numBlocks = (length + hashLen - 1) ~/ hashLen;
    final output = Uint8List(numBlocks * hashLen);
    final hmac = Hmac(sha256, passwordBytes);
    final blockInput = Uint8List(salt.length + 4)..setAll(0, salt);

    for (var block = 1; block <= numBlocks; block++) {
      blockInput[salt.length] = (block >> 24) & 0xff;
      blockInput[salt.length + 1] = (block >> 16) & 0xff;
      blockInput[salt.length + 2] = (block >> 8) & 0xff;
      blockInput[salt.length + 3] = block & 0xff;

      var u = Uint8List.fromList(hmac.convert(blockInput).bytes);
      final t = Uint8List.fromList(u);

      for (var i = 1; i < iterations; i++) {
        u = Uint8List.fromList(hmac.convert(u).bytes);
        for (var j = 0; j < hashLen; j++) {
          t[j] ^= u[j];
        }
      }

      output.setRange((block - 1) * hashLen, block * hashLen, t);
    }

    return Uint8List.sublistView(output, 0, length);
  }
}
