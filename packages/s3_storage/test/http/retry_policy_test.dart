import 'dart:io';
import 'dart:math';
import 'package:s3_storage/s3_storage.dart';
import 'package:test/test.dart';

void main() {
  group('RetryPolicy', () {
    const policy = RetryPolicy(
      baseDelay: Duration(milliseconds: 100),
      maxDelay: Duration(seconds: 2),
    );

    test('identifies retryable status codes correctly', () {
      expect(policy.shouldRetryStatusCode(429),
          isTrue); // Too Many Requests / SlowDown
      expect(
          policy.shouldRetryStatusCode(500), isTrue); // Internal Server Error
      expect(policy.shouldRetryStatusCode(502), isTrue); // Bad Gateway
      expect(policy.shouldRetryStatusCode(503), isTrue); // Service Unavailable
      expect(policy.shouldRetryStatusCode(504), isTrue); // Gateway Timeout

      // Non-retryable
      expect(policy.shouldRetryStatusCode(200), isFalse);
      expect(policy.shouldRetryStatusCode(400), isFalse);
      expect(policy.shouldRetryStatusCode(401), isFalse);
      expect(policy.shouldRetryStatusCode(403), isFalse);
      expect(policy.shouldRetryStatusCode(404), isFalse);
      expect(policy.shouldRetryStatusCode(409), isFalse);
    });

    test('identifies retryable network errors', () {
      expect(policy.shouldRetryError(const SocketException('Connection reset')),
          isTrue);
      expect(policy.shouldRetryError(const HttpException('Connection dropped')),
          isTrue);
      expect(
        policy.shouldRetryError(
            const S3ConnectionException(message: 'Connection failed')),
        isTrue,
      );
      expect(
        policy.shouldRetryError(const S3TimeoutException(
            message: 'Timeout', timeout: Duration(seconds: 5))),
        isTrue,
      );

      // Non-retryable S3 auth/not found errors
      expect(policy.shouldRetryError(const S3AuthException(message: 'Denied')),
          isFalse);
      expect(
          policy.shouldRetryError(
              const S3NotFoundException(message: 'Not found')),
          isFalse);
      expect(
          policy.shouldRetryError(const FormatException('Bad JSON')), isFalse);
    });

    test('calculates backoff delay within exponential jitter bounds', () {
      final rand = Random(42);

      for (int attempt = 0; attempt < 5; attempt++) {
        final delay = policy.calculateDelay(attempt, rand);
        expect(delay.inMilliseconds, greaterThanOrEqualTo(0));
        expect(delay.inMilliseconds,
            lessThanOrEqualTo(policy.maxDelay.inMilliseconds));
      }
    });
  });
}
