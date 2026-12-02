import 'package:s3_storage/s3_storage.dart';
import 'package:s3_storage/src/utils/s3_uri_builder.dart';
import 'package:s3_storage/src/utils/safe_key_validator.dart';
import 'package:test/test.dart';

void main() {
  group('Configuration & Key Validation', () {
    final validCredentials = SignerCredentials(
      accessKey: 'AKIAIOSFODNN7EXAMPLE',
      secretKey: 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY',
    );

    test('accepts valid configuration and parses endpoint', () {
      final config = S3ClientConfig(
        endpoint: 'https://s3.amazonaws.com',
        credentials: validCredentials,
        region: 'us-east-1',
        defaultBucket: 'my-bucket',
      );

      expect(config.endpoint.scheme, equals('https'));
      expect(config.endpoint.host, equals('s3.amazonaws.com'));
      expect(config.region, equals('us-east-1'));
      expect(config.defaultBucket, equals('my-bucket'));
    });

    test('rejects empty accessKey or secretKey', () {
      expect(
        () => SignerCredentials(accessKey: '', secretKey: 'secret'),
        throwsA(isA<S3ConfigException>()),
      );
      expect(
        () => SignerCredentials(accessKey: 'key', secretKey: '   '),
        throwsA(isA<S3ConfigException>()),
      );
    });

    test(
        'rejects insecure HTTP endpoint for remote hosts unless allowHttp is true',
        () {
      expect(
        () => S3ClientConfig(
          endpoint: 'http://my-remote-s3.com',
          credentials: validCredentials,
        ),
        throwsA(isA<S3ConfigException>()),
      );

      // Should succeed if allowHttp is explicitly set to true
      final config = S3ClientConfig(
        endpoint: 'http://my-remote-s3.com',
        credentials: validCredentials,
        allowHttp: true,
      );
      expect(config.allowHttp, isTrue);

      // Localhost is allowed without allowHttp: true
      final localConfig = S3ClientConfig(
        endpoint: 'http://localhost:9000',
        credentials: validCredentials,
      );
      expect(localConfig.endpoint.host, equals('localhost'));
    });

    test('SafeKeyValidator normalizes keys and forbids directory traversal',
        () {
      expect(SafeKeyValidator.normalizeKey('photos/cat.png'),
          equals('photos/cat.png'));
      expect(SafeKeyValidator.normalizeKey('/photos/cat.png'),
          equals('photos/cat.png'));
      expect(SafeKeyValidator.normalizeKey('///photos/cat.png'),
          equals('photos/cat.png'));

      expect(
        () => SafeKeyValidator.normalizeKey(''),
        throwsA(isA<S3ConfigException>()),
      );
      expect(
        () => SafeKeyValidator.normalizeKey('   '),
        throwsA(isA<S3ConfigException>()),
      );
      expect(
        () => SafeKeyValidator.normalizeKey('cat\u0000.png'),
        throwsA(isA<S3ConfigException>()),
      );
      expect(
        () => SafeKeyValidator.normalizeKey('../secret.txt'),
        throwsA(isA<S3ConfigException>()),
      );
      expect(
        () => SafeKeyValidator.normalizeKey('photos/../../secret.txt'),
        throwsA(isA<S3ConfigException>()),
      );
    });

    test('SafeKeyValidator validates bucket naming rules', () {
      expect(SafeKeyValidator.validateBucketName('valid-bucket-123'),
          equals('valid-bucket-123'));
      expect(
        () => SafeKeyValidator.validateBucketName('ab'), // Too short (< 3)
        throwsA(isA<S3ConfigException>()),
      );
      expect(
        () => SafeKeyValidator.validateBucketName('-invalid-start'),
        throwsA(isA<S3ConfigException>()),
      );
      expect(
        () => SafeKeyValidator.validateBucketName('Invalid_Uppercase'),
        throwsA(isA<S3ConfigException>()),
      );
      expect(
        () => SafeKeyValidator.validateBucketName('consecutive..dots'),
        throwsA(isA<S3ConfigException>()),
      );
    });

    test(
        'S3UriBuilder auto-detects path style for localhost, IP, and non-standard ports',
        () {
      final localBuilder =
          S3UriBuilder(endpoint: Uri.parse('http://localhost:9000'));
      expect(localBuilder.usePathStyle, isTrue);

      final ipBuilder =
          S3UriBuilder(endpoint: Uri.parse('http://192.168.1.100'));
      expect(ipBuilder.usePathStyle, isTrue);

      final cloudBuilder =
          S3UriBuilder(endpoint: Uri.parse('https://s3.amazonaws.com'));
      expect(cloudBuilder.usePathStyle, isFalse);

      final customDomainBuilder = S3UriBuilder(
        endpoint: Uri.parse('https://s3.amazonaws.com'),
        usePathStyle: true,
      );
      expect(customDomainBuilder.usePathStyle, isTrue);
    });

    test(
        'S3UriBuilder builds correct URIs for Path-Style and Virtual-Hosted Style',
        () {
      // Path style
      final pathBuilder = S3UriBuilder(
        endpoint: Uri.parse('http://localhost:9000'),
        usePathStyle: true,
      );
      final pathUri =
          pathBuilder.buildUri(bucket: 'my-bucket', key: 'photos/cat.png');
      expect(pathUri.toString(),
          equals('http://localhost:9000/my-bucket/photos/cat.png'));

      // Virtual-hosted style
      final vhBuilder = S3UriBuilder(
        endpoint: Uri.parse('https://s3.us-east-1.amazonaws.com'),
        usePathStyle: false,
      );
      final vhUri =
          vhBuilder.buildUri(bucket: 'my-bucket', key: 'photos/cat.png');
      expect(
          vhUri.toString(),
          equals(
              'https://my-bucket.s3.us-east-1.amazonaws.com/photos/cat.png'));

      // Bucket with dots forces path style for HTTPS wildcard safety
      final dotUri =
          vhBuilder.buildUri(bucket: 'my.dotted.bucket', key: 'file.txt');
      expect(
          dotUri.toString(),
          equals(
              'https://s3.us-east-1.amazonaws.com/my.dotted.bucket/file.txt'));
    });
  });
}
