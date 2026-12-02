import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:khadem/support.dart';
import 'package:test/test.dart';

void main() {
  group('SecurityUtils', () {
    test('constantTimeEquals returns true for identical strings', () {
      expect(
        SecurityUtils.constantTimeEquals(
          'secret-token-123',
          'secret-token-123',
        ),
        isTrue,
      );
      expect(SecurityUtils.constantTimeEquals('', ''), isTrue);
    });

    test(
      'constantTimeEquals returns false for different strings or lengths',
      () {
        expect(
          SecurityUtils.constantTimeEquals(
            'secret-token-123',
            'secret-token-124',
          ),
          isFalse,
        );
        expect(
          SecurityUtils.constantTimeEquals('short', 'much-longer-string'),
          isFalse,
        );
        expect(SecurityUtils.constantTimeEquals('', 'non-empty'), isFalse);
      },
    );

    test('generateSecureToken produces unique URL-safe tokens', () {
      final token1 = SecurityUtils.generateSecureToken();
      final token2 = SecurityUtils.generateSecureToken();

      expect(token1, isNotEmpty);
      expect(token2, isNotEmpty);
      expect(token1, isNot(equals(token2)));
      expect(token1, isNot(contains('=')));
      expect(RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(token1), isTrue);
    });
  });

  group('HashHelper (PBKDF2-HMAC-SHA256)', () {
    test('hashes with random salt and verifies in constant time', () {
      const password = 'CorrectHorseBatteryStaple!99';
      final hash1 = HashHelper.hash(password, iterations: 10000);
      final hash2 = HashHelper.hash(password, iterations: 10000);

      expect(hash1, startsWith(r'$khadem$pbkdf2-sha256$10000$'));
      expect(hash1, isNot(equals(hash2)));
      expect(HashHelper.verify(password, hash1), isTrue);
      expect(HashHelper.verify(password, hash2), isTrue);
      expect(HashHelper.verify('wrong-password', hash1), isFalse);
    });

    test('rejects iterations below minimum threshold', () {
      expect(
        () => HashHelper.hash('password', iterations: 999),
        throwsArgumentError,
      );
    });

    test('verifies legacy SHA-256 hashes and flags them for rehash', () {
      const password = 'legacyPassword123';
      final legacyHash = sha256.convert(utf8.encode(password)).toString();

      expect(HashHelper.verify(password, legacyHash), isTrue);
      expect(HashHelper.verify('wrong', legacyHash), isFalse);
      expect(HashHelper.needsRehash(legacyHash), isTrue);
    });

    test(
      'needsRehash returns false for current default iterations and true for lower',
      () {
        final lowIterHash = HashHelper.hash('password', iterations: 10000);
        expect(HashHelper.needsRehash(lowIterHash, iterations: 10000), isFalse);
        expect(HashHelper.needsRehash(lowIterHash), isTrue);
      },
    );

    test('verify returns false for malformed PBKDF2 hashes', () {
      expect(
        HashHelper.verify('pw', r'$khadem$pbkdf2-sha256$bad$a$b'),
        isFalse,
      );
      expect(
        HashHelper.verify('pw', r'$khadem$pbkdf2-sha256$10000$!!!$b'),
        isFalse,
      );
      expect(HashHelper.verify('pw', ''), isFalse);
    });
  });
}
