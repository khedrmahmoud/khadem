import 'package:s3_storage/src/auth/canonical_request.dart';
import 'package:test/test.dart';

void main() {
  group('CanonicalRequest & RFC 3986 Encoding', () {
    test('strictly preserves unreserved characters', () {
      const unreserved =
          'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.~';
      expect(CanonicalRequest.rfc3986Encode(unreserved), equals(unreserved));
    });

    test('percent-encodes reserved and special characters in uppercase hex',
        () {
      expect(CanonicalRequest.rfc3986Encode('hello world'),
          equals('hello%20world'));
      expect(CanonicalRequest.rfc3986Encode('*'), equals('%2A'));
      expect(CanonicalRequest.rfc3986Encode('!'), equals('%21'));
      expect(CanonicalRequest.rfc3986Encode('('), equals('%28'));
      expect(CanonicalRequest.rfc3986Encode(')'), equals('%29'));
      expect(CanonicalRequest.rfc3986Encode("'"), equals('%27'));
    });

    test('preserves forward slash in URI path when encodeSlash is false', () {
      expect(
        CanonicalRequest.rfc3986Encode('photos/2026/my photo.jpg',
            encodeSlash: false),
        equals('photos/2026/my%20photo.jpg'),
      );
    });

    test('encodes forward slash in query string when encodeSlash is true', () {
      expect(
        CanonicalRequest.rfc3986Encode('prefix/subfolder'),
        equals('prefix%2Fsubfolder'),
      );
    });

    test('sorts query parameters strictly by ASCII character code', () {
      final queryParams = {
        'versionId': 'null',
        'prefix': 'photos/',
        'delimiter': '/',
        'max-keys': '50',
      };

      final canonicalQuery =
          CanonicalRequest.buildCanonicalQueryString(queryParams);

      // ASCII order: delimiter, max-keys, prefix, versionId
      expect(
        canonicalQuery,
        equals('delimiter=%2F&max-keys=50&prefix=photos%2F&versionId=null'),
      );
    });

    test('handles empty query parameters correctly', () {
      expect(CanonicalRequest.buildCanonicalQueryString({}), equals(''));
      expect(
        CanonicalRequest.buildCanonicalQueryString({'acl': ''}),
        equals('acl='),
      );
    });

    test('normalizes and sorts canonical headers with trailing newline', () {
      final headers = {
        'Content-Type': 'application/json',
        'Host': 'example.com:443',
        'x-amz-date': '20260930T120000Z',
        'x-amz-meta-custom': '  value with   extra   spaces  ',
      };

      final result = CanonicalRequest.buildCanonicalHeaders(headers);

      expect(
        result.canonicalHeaders,
        equals(
          'content-type:application/json\n'
          'host:example.com:443\n'
          'x-amz-date:20260930T120000Z\n'
          'x-amz-meta-custom:value with extra spaces\n',
        ),
      );

      expect(
        result.signedHeaders,
        equals('content-type;host;x-amz-date;x-amz-meta-custom'),
      );
    });

    test('hashes payload correctly', () {
      expect(CanonicalRequest.hashPayload([]),
          equals(CanonicalRequest.emptyPayloadHash));
      expect(
        CanonicalRequest.hashPayload([104, 101, 108, 108, 111]), // 'hello'
        equals(
            '2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824'),
      );
    });

    test('buildCanonicalUriFromUriPath avoids double percent-encoding Uri.path',
        () {
      final uri = Uri(path: '/invoices/March 2026.pdf');
      expect(uri.path, equals('/invoices/March%202026.pdf'));
      expect(
        CanonicalRequest.buildCanonicalUriFromUriPath(uri.path),
        equals('/invoices/March%202026.pdf'),
      );
    });
  });
}
