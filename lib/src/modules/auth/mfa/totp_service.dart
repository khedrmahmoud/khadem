import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Hash algorithm supported for RFC 6238 TOTP generation.
enum TotpAlgorithm {
  /// HMAC-SHA1 (default for widest authenticator app compatibility).
  sha1,

  /// HMAC-SHA256.
  sha256,

  /// HMAC-SHA512.
  sha512,
}

/// RFC 4648 Base32 encoder and decoder for TOTP shared secrets.
class Base32Codec {
  Base32Codec._();

  static const String _alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

  /// Encodes raw [bytes] into an unpadded uppercase Base32 string.
  static String encode(List<int> bytes) {
    if (bytes.isEmpty) {
      return '';
    }

    final buffer = StringBuffer();
    var current = 0;
    var bits = 0;

    for (final byte in bytes) {
      current = (current << 8) | (byte & 0xff);
      bits += 8;
      while (bits >= 5) {
        bits -= 5;
        buffer.write(_alphabet[(current >> bits) & 0x1f]);
      }
    }

    if (bits > 0) {
      buffer.write(_alphabet[(current << (5 - bits)) & 0x1f]);
    }

    return buffer.toString();
  }

  /// Decodes a Base32 [input] string into raw bytes.
  ///
  /// Ignores whitespace, hyphens, and `=` padding, and accepts lowercase input.
  /// Throws [FormatException] if invalid characters are encountered.
  static Uint8List decode(String input) {
    final cleaned = input.toUpperCase().replaceAll(RegExp(r'[\s=-]'), '');
    if (cleaned.isEmpty) {
      return Uint8List(0);
    }

    final output = <int>[];
    var current = 0;
    var bits = 0;

    for (var i = 0; i < cleaned.length; i++) {
      final char = cleaned[i];
      final val = _alphabet.indexOf(char);
      if (val < 0) {
        throw FormatException('Invalid Base32 character: $char');
      }

      current = (current << 5) | val;
      bits += 5;

      if (bits >= 8) {
        bits -= 8;
        output.add((current >> bits) & 0xff);
      }
    }

    return Uint8List.fromList(output);
  }
}

/// RFC 6238 Time-based One-Time Password (TOTP) and single-use recovery code
/// service for Multi-Factor Authentication (MFA).
class TotpService {
  /// Number of digits in generated OTP codes (typically 6 or 8).
  final int digits;

  /// Time step period in seconds (typically 30).
  final int periodSeconds;

  /// HMAC hash algorithm used for TOTP derivation.
  final TotpAlgorithm algorithm;

  static final Random _secureRandom = Random.secure();
  static const String _recoveryAlphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

  /// Creates a [TotpService].
  const TotpService({
    this.digits = 6,
    this.periodSeconds = 30,
    this.algorithm = TotpAlgorithm.sha1,
  }) : assert(digits >= 6 && digits <= 8, 'TOTP digits must be 6..8'),
       assert(periodSeconds > 0, 'periodSeconds must be positive');

  /// Generates a cryptographically secure Base32-encoded shared secret.
  String generateSecret({int byteLength = 20}) {
    if (byteLength < 16) {
      throw ArgumentError.value(
        byteLength,
        'byteLength',
        'TOTP secret must be at least 16 bytes (128 bits).',
      );
    }

    final bytes = Uint8List(byteLength);
    for (var i = 0; i < byteLength; i++) {
      bytes[i] = _secureRandom.nextInt(256);
    }
    return Base32Codec.encode(bytes);
  }

  /// Generates the TOTP code for [base32Secret] at [timestamp] (defaults to
  /// UTC now).
  String generateCode(String base32Secret, {DateTime? timestamp}) {
    final secretBytes = Base32Codec.decode(base32Secret);
    if (secretBytes.isEmpty) {
      throw const FormatException('TOTP secret cannot be empty.');
    }

    final nowSeconds =
        (timestamp ?? DateTime.now().toUtc()).millisecondsSinceEpoch ~/ 1000;
    final counter = nowSeconds ~/ periodSeconds;
    return _generateHotp(secretBytes, counter);
  }

  /// Verifies a user-supplied [code] against [base32Secret] in constant time,
  /// allowing `[step - window, step + window]` clock-skew tolerance.
  bool verifyCode(
    String base32Secret,
    String code, {
    DateTime? timestamp,
    int window = 1,
  }) {
    final normalizedCode = code.trim();
    if (normalizedCode.length != digits ||
        !RegExp(r'^\d+$').hasMatch(normalizedCode)) {
      return false;
    }

    final Uint8List secretBytes;
    try {
      secretBytes = Base32Codec.decode(base32Secret);
    } on FormatException {
      return false;
    }

    if (secretBytes.isEmpty) {
      return false;
    }

    final nowSeconds =
        (timestamp ?? DateTime.now().toUtc()).millisecondsSinceEpoch ~/ 1000;
    final currentCounter = nowSeconds ~/ periodSeconds;

    var matched = false;
    for (var offset = -window; offset <= window; offset++) {
      final candidateCounter = currentCounter + offset;
      if (candidateCounter < 0) {
        continue;
      }
      final expected = _generateHotp(secretBytes, candidateCounter);
      if (_constantTimeEquals(expected, normalizedCode)) {
        matched = true;
      }
    }

    return matched;
  }

  /// Builds a standard `otpauth://totp/...` provisioning URI for QR code
  /// enrollment in authenticator apps.
  String buildProvisioningUri({
    required String secret,
    required String accountName,
    required String issuer,
  }) {
    final encodedIssuer = Uri.encodeComponent(issuer);
    final encodedAccount = Uri.encodeComponent(accountName);
    final label = '$encodedIssuer:$encodedAccount';

    final uri = Uri(
      scheme: 'otpauth',
      host: 'totp',
      path: '/$label',
      queryParameters: {
        'secret': secret.toUpperCase().replaceAll('=', ''),
        'issuer': issuer,
        'algorithm': algorithm.name.toUpperCase(),
        'digits': digits.toString(),
        'period': periodSeconds.toString(),
      },
    );

    return uri.toString();
  }

  /// Generates [count] human-readable single-use recovery codes (`XXXX-XXXX`).
  List<String> generateRecoveryCodes({int count = 8}) {
    if (count <= 0) {
      throw ArgumentError.value(count, 'count', 'Must be positive.');
    }

    final codes = <String>[];
    for (var i = 0; i < count; i++) {
      final part1 = _randomRecoverySegment(4);
      final part2 = _randomRecoverySegment(4);
      codes.add('$part1-$part2');
    }
    return codes;
  }

  /// Hashes a recovery code (normalized uppercase without hyphens) for
  /// persistent storage.
  String hashRecoveryCode(String code) {
    final normalized = code.toUpperCase().replaceAll(RegExp(r'[\s-]'), '');
    return sha256.convert(utf8.encode(normalized)).toString();
  }

  /// Verifies [candidate] against [hashedCodes] in constant time.
  ///
  /// Returns the zero-based index of the matching hashed code so the caller
  /// can revoke it after use, or `-1` if no code matched.
  int verifyRecoveryCode(String candidate, List<String> hashedCodes) {
    final normalized = candidate.toUpperCase().replaceAll(RegExp(r'[\s-]'), '');
    if (normalized.isEmpty) {
      return -1;
    }

    final candidateHash = sha256.convert(utf8.encode(normalized)).toString();
    var matchedIndex = -1;

    for (var i = 0; i < hashedCodes.length; i++) {
      if (_constantTimeEquals(candidateHash, hashedCodes[i].toLowerCase())) {
        matchedIndex = i;
      }
    }

    return matchedIndex;
  }

  String _generateHotp(Uint8List secretBytes, int counter) {
    final counterBytes = Uint8List(8);
    var value = counter;
    for (var i = 7; i >= 0; i--) {
      counterBytes[i] = value & 0xff;
      value >>= 8;
    }

    final hash = switch (algorithm) {
      TotpAlgorithm.sha1 => sha1,
      TotpAlgorithm.sha256 => sha256,
      TotpAlgorithm.sha512 => sha512,
    };

    final digest = Hmac(hash, secretBytes).convert(counterBytes).bytes;
    final offset = digest.last & 0x0f;
    final binary =
        ((digest[offset] & 0x7f) << 24) |
        ((digest[offset + 1] & 0xff) << 16) |
        ((digest[offset + 2] & 0xff) << 8) |
        (digest[offset + 3] & 0xff);

    final modulo = _pow10(digits);
    final otp = binary % modulo;
    return otp.toString().padLeft(digits, '0');
  }

  int _pow10(int exponent) {
    var result = 1;
    for (var i = 0; i < exponent; i++) {
      result *= 10;
    }
    return result;
  }

  String _randomRecoverySegment(int length) {
    final buffer = StringBuffer();
    for (var i = 0; i < length; i++) {
      buffer.write(
        _recoveryAlphabet[_secureRandom.nextInt(_recoveryAlphabet.length)],
      );
    }
    return buffer.toString();
  }

  static bool _constantTimeEquals(String a, String b) {
    final bytesA = utf8.encode(a);
    final bytesB = utf8.encode(b);
    final maxLen = bytesA.length > bytesB.length
        ? bytesA.length
        : bytesB.length;
    var diff = bytesA.length ^ bytesB.length;

    for (var i = 0; i < maxLen; i++) {
      final ba = i < bytesA.length ? bytesA[i] : 0;
      final bb = i < bytesB.length ? bytesB[i] : 0;
      diff |= ba ^ bb;
    }

    return diff == 0;
  }
}
