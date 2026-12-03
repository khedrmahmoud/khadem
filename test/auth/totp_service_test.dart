import 'dart:convert';

import 'package:khadem/auth.dart';
import 'package:test/test.dart';

void main() {
  group('Base32Codec', () {
    test('encodes and decodes RFC 4648 test vectors accurately', () {
      expect(Base32Codec.encode(utf8.encode('foobar')), equals('MZXW6YTBOI'));
      expect(
        utf8.decode(Base32Codec.decode('MZXW6YTBOI======')),
        equals('foobar'),
      );
      expect(utf8.decode(Base32Codec.decode('mzxw-6ytb oi')), equals('foobar'));
    });

    test('throws FormatException on invalid Base32 character', () {
      expect(() => Base32Codec.decode('INVALID!1'), throwsFormatException);
    });
  });

  group('TotpService (RFC 6238)', () {
    // Official RFC 6238 Appendix B test secret: "12345678901234567890"
    final rfcSecret = Base32Codec.encode(utf8.encode('12345678901234567890'));

    test('matches official RFC 6238 SHA-1 test vectors', () {
      const totp = TotpService(digits: 8);

      expect(
        totp.generateCode(
          rfcSecret,
          timestamp: DateTime.fromMillisecondsSinceEpoch(
            59 * 1000,
            isUtc: true,
          ),
        ),
        equals('94287082'),
      );
      expect(
        totp.generateCode(
          rfcSecret,
          timestamp: DateTime.fromMillisecondsSinceEpoch(
            1111111109 * 1000,
            isUtc: true,
          ),
        ),
        equals('07081804'),
      );
    });

    test('generates unique high-entropy Base32 secrets', () {
      const totp = TotpService();
      final s1 = totp.generateSecret();
      final s2 = totp.generateSecret();

      expect(s1, isNot(equals(s2)));
      expect(Base32Codec.decode(s1).length, equals(20));
      expect(() => totp.generateSecret(byteLength: 8), throwsArgumentError);
    });

    test('verifies codes within clock-skew window and rejects outside', () {
      const totp = TotpService();
      final secret = totp.generateSecret();
      final t0 = DateTime.utc(2026, 6, 1, 12);
      final codeAtT0 = totp.generateCode(secret, timestamp: t0);

      // Exact step and +30s (within window: 1)
      expect(totp.verifyCode(secret, codeAtT0, timestamp: t0), isTrue);
      expect(
        totp.verifyCode(
          secret,
          codeAtT0,
          timestamp: t0.add(const Duration(seconds: 30)),
        ),
        isTrue,
      );

      // +90s (outside window: 1)
      expect(
        totp.verifyCode(
          secret,
          codeAtT0,
          timestamp: t0.add(const Duration(seconds: 90)),
        ),
        isFalse,
      );

      // Malformed inputs
      expect(totp.verifyCode(secret, '12345', timestamp: t0), isFalse);
      expect(totp.verifyCode(secret, 'abcdef', timestamp: t0), isFalse);
    });

    test('builds valid otpauth provisioning URI', () {
      const totp = TotpService();
      final uriString = totp.buildProvisioningUri(
        secret: 'JBSWY3DPEHPK3PXP',
        accountName: 'user@khadem.dev',
        issuer: 'Khadem App',
      );
      final parsed = Uri.parse(uriString);

      expect(parsed.scheme, equals('otpauth'));
      expect(parsed.host, equals('totp'));
      expect(parsed.queryParameters['secret'], equals('JBSWY3DPEHPK3PXP'));
      expect(parsed.queryParameters['issuer'], equals('Khadem App'));
      expect(parsed.queryParameters['digits'], equals('6'));
      expect(parsed.queryParameters['period'], equals('30'));
    });

    test('generates, hashes, and verifies single-use recovery codes', () {
      const totp = TotpService();
      final codes = totp.generateRecoveryCodes(count: 6);
      final hashes = codes.map(totp.hashRecoveryCode).toList();

      expect(codes, hasLength(6));
      expect(codes.toSet().length, equals(6));
      expect(totp.verifyRecoveryCode(codes[2], hashes), equals(2));
      expect(
        totp.verifyRecoveryCode(
          codes[4].toLowerCase().replaceAll('-', ' '),
          hashes,
        ),
        equals(4),
      );
      expect(totp.verifyRecoveryCode('WRONG-CODE', hashes), equals(-1));
    });
  });
}
