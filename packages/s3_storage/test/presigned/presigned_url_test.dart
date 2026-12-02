import 'package:s3_storage/s3_storage.dart';
import 'package:test/test.dart';

void main() {
  group('Presigned URLs', () {
    final storage = S3Storage(
      endpoint: 'https://s3.us-east-1.amazonaws.com',
      region: 'us-east-1',
      accessKey: 'AKIAIOSFODNN7EXAMPLE',
      secretKey: 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY',
      bucket: 'my-bucket',
    );

    test('generates valid SigV4 presigned GET URL', () {
      final url = storage.presignedGetUrl(
        key: 'reports/financial-2026.pdf',
        expiresIn: const Duration(minutes: 30),
      );

      final uri = url;
      expect(uri.scheme, equals('https'));
      expect(uri.host, equals('my-bucket.s3.us-east-1.amazonaws.com'));
      expect(uri.path, equals('/reports/financial-2026.pdf'));

      final params = uri.queryParameters;
      expect(params['X-Amz-Algorithm'], equals('AWS4-HMAC-SHA256'));
      expect(
        params['X-Amz-Credential'],
        startsWith('AKIAIOSFODNN7EXAMPLE/'),
      );
      expect(
        params['X-Amz-Credential'],
        endsWith('/us-east-1/s3/aws4_request'),
      );
      expect(params['X-Amz-Expires'], equals('1800')); // 30 mins = 1800s
      expect(params['X-Amz-SignedHeaders'], equals('host'));
      expect(params.containsKey('X-Amz-Date'), isTrue);
      expect(params.containsKey('X-Amz-Signature'), isTrue);
      expect(
          params['X-Amz-Signature']!.length, equals(64)); // SHA-256 hex string
    });

    test('generates valid SigV4 presigned PUT URL with content-type', () {
      final url = storage.presignedPutUrl(
        key: 'uploads/avatar.png',
        contentType: 'image/png',
        expiresIn: const Duration(minutes: 10),
      );

      final uri = url;
      final params = uri.queryParameters;
      expect(params['X-Amz-Expires'], equals('600'));
      expect(params['X-Amz-SignedHeaders'], contains('content-type'));
      expect(params['X-Amz-SignedHeaders'], contains('host'));
      expect(params.containsKey('X-Amz-Signature'), isTrue);
    });

    test('rejects negative or excessive expiration durations', () {
      expect(
        () => storage.presignedGetUrl(
          key: 'file.txt',
          expiresIn: const Duration(),
        ),
        throwsA(isA<S3ConfigException>()),
      );

      expect(
        () => storage.presignedGetUrl(
          key: 'file.txt',
          expiresIn: const Duration(days: 8), // > 7 days max
        ),
        throwsA(isA<S3ConfigException>()),
      );
    });
  });
}
