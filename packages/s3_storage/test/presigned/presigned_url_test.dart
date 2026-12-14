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

    test(
        'uses RFC 3986 percent encoding (%20, not +) in presigned query parameters',
        () {
      final fixedTime = DateTime.utc(2026, 3, 15, 10, 30);
      final url = storage.presignedGetUrl(
        key: 'invoices/March 2026.pdf',
        expiresIn: const Duration(minutes: 5),
        dateTime: fixedTime,
        queryParameters: {
          'response-content-disposition':
              'attachment; filename="March Report 2026.pdf"',
        },
      );

      final rawQuery = url.query;
      expect(rawQuery, isNot(contains('+')));
      expect(rawQuery, contains('March%20Report%202026.pdf'));
      expect(url.path, equals('/invoices/March%202026.pdf'));
      expect(url.toString(), isNot(contains('%2520')));
      expect(url.queryParameters['X-Amz-Date'], equals('20260315T103000Z'));
    });

    test('includes X-Amz-Security-Token when session token is configured', () {
      final tempStorage = S3Storage(
        endpoint: 'http://localhost:9000',
        region: 'us-east-1',
        accessKey: 'TEMPACCESSKEY',
        secretKey: 'TEMPSECRETKEY',
        sessionToken: 'FwoGZXIvYXdzEBYaDTokenValue',
        bucket: 'uploads',
        allowHttp: true,
      );

      final uri = tempStorage.presignedPutUrl(
        key: 'assets/photo.webp',
        contentType: 'image/webp',
        dateTime: DateTime.utc(2026, 1, 2, 3, 4, 5),
      );

      expect(uri.queryParameters['X-Amz-Security-Token'],
          equals('FwoGZXIvYXdzEBYaDTokenValue'));
      expect(uri.path, equals('/uploads/assets/photo.webp'));
    });
  });
}
