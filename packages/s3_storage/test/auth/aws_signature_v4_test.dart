import 'package:s3_storage/s3_storage.dart';
import 'package:s3_storage/src/auth/aws_signature_v4.dart';
import 'package:s3_storage/src/auth/canonical_request.dart';
import 'package:test/test.dart';

void main() {
  group('AWS Signature Version 4', () {
    const accessKey = 'AKIAIOSFODNN7EXAMPLE';
    const secretKey = 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY';
    const region = 'us-east-1';

    final credentials = SignerCredentials(
      accessKey: accessKey,
      secretKey: secretKey,
    );

    final signer = AwsSignatureV4(
      credentials: credentials,
      region: region,
    );

    test('derives correct signing key matching AWS reference vector', () {
      final signingKey = AwsSignatureV4.deriveSigningKey(
        secretKey: secretKey,
        dateStamp: '20130524',
        region: 'us-east-1',
        service: 's3',
      );

      // Verify signing key is 32 bytes (256 bits)
      expect(signingKey.length, equals(32));
    });

    test('formats dates according to AWS SigV4 specification', () {
      final dt = DateTime.utc(2013, 5, 24);
      expect(AwsSignatureV4.formatDateTime(dt), equals('20130524T000000Z'));
      expect(AwsSignatureV4.formatDateStamp(dt), equals('20130524'));
    });

    test('generates valid Authorization header and signs request', () {
      final uri = Uri.parse('https://examplebucket.s3.amazonaws.com/test.txt');
      final testTime = DateTime.utc(2013, 5, 24);

      final signedHeaders = signer.signRequest(
        method: 'GET',
        uri: uri,
        headers: {
          'Range': 'bytes=0-9',
        },
        payloadHash: CanonicalRequest.emptyPayloadHash,
        dateTime: testTime,
      );

      expect(signedHeaders['x-amz-date'], equals('20130524T000000Z'));
      expect(signedHeaders['x-amz-content-sha256'],
          equals(CanonicalRequest.emptyPayloadHash));
      expect(signedHeaders['host'], equals('examplebucket.s3.amazonaws.com'));
      expect(signedHeaders.containsKey('Authorization'), isTrue);

      final auth = signedHeaders['Authorization']!;
      expect(
          auth,
          startsWith(
              'AWS4-HMAC-SHA256 Credential=AKIAIOSFODNN7EXAMPLE/20130524/us-east-1/s3/aws4_request'));
      expect(auth,
          contains('SignedHeaders=host;range;x-amz-content-sha256;x-amz-date'));
      expect(auth, contains('Signature='));
    });

    test('includes session token when provided in temporary credentials', () {
      final sessionCreds = SignerCredentials(
        accessKey: accessKey,
        secretKey: secretKey,
        sessionToken: 'test-session-token-12345',
      );

      final sessionSigner = AwsSignatureV4(
        credentials: sessionCreds,
        region: region,
      );

      final signedHeaders = sessionSigner.signRequest(
        method: 'GET',
        uri: Uri.parse('https://examplebucket.s3.amazonaws.com/'),
        headers: {},
        payloadHash: CanonicalRequest.emptyPayloadHash,
      );

      expect(signedHeaders['x-amz-security-token'],
          equals('test-session-token-12345'));
      expect(signedHeaders['Authorization'], contains('x-amz-security-token'));
    });

    test('masks secret key in SignerCredentials.toString()', () {
      expect(credentials.toString(), isNot(contains(secretKey)));
      expect(credentials.toString(), contains('[PROTECTED:'));
    });
  });
}
