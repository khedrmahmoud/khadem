import 'package:s3_storage/s3_storage.dart';
import 'package:s3_storage/src/utils/s3_xml_parser.dart';
import 'package:test/test.dart';

void main() {
  group('S3XmlParser & Model XML parsing', () {
    test('parses standard S3 Error XML into S3NotFoundException', () {
      const xml = '''<?xml version="1.0" encoding="UTF-8"?>
<Error>
  <Code>NoSuchKey</Code>
  <Message>The specified key does not exist.</Message>
  <Key>my-photo.jpg</Key>
  <RequestId>4443562342</RequestId>
  <HostId>Uuag1LuByRx9e6j5OnOfFKNdOGcf3CoEafCHBpUnPtWmPack8VEt5qNo4CQBRXnv</HostId>
</Error>''';

      final error = S3XmlParser.parseError(
        xmlString: xml,
        statusCode: 404,
        bucket: 'my-bucket',
        key: 'my-photo.jpg',
      );

      expect(error, isA<S3NotFoundException>());
      expect(error.code, equals('NoSuchKey'));
      expect(error.message, equals('The specified key does not exist.'));
      expect(error.requestId, equals('4443562342'));
      expect(error.statusCode, equals(404));
      expect(error.bucket, equals('my-bucket'));
      expect(error.key, equals('my-photo.jpg'));
    });

    test('parses S3 AccessDenied Error XML into S3AuthException', () {
      const xml = '''<?xml version="1.0" encoding="UTF-8"?>
<Error>
  <Code>AccessDenied</Code>
  <Message>Access Denied</Message>
  <RequestId>K392J8F83KD9</RequestId>
</Error>''';

      final error = S3XmlParser.parseError(
        xmlString: xml,
        statusCode: 403,
      );

      expect(error, isA<S3AuthException>());
      expect(error.code, equals('AccessDenied'));
      expect(error.statusCode, equals(403));
    });

    test('parses ListObjectsV2 XML response with pagination and prefixes', () {
      const xml = '''<?xml version="1.0" encoding="UTF-8"?>
<ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">
  <Name>photos-bucket</Name>
  <Prefix>2026/</Prefix>
  <KeyCount>2</KeyCount>
  <MaxKeys>1000</MaxKeys>
  <Delimiter>/</Delimiter>
  <IsTruncated>true</IsTruncated>
  <NextContinuationToken>token-xyz-123</NextContinuationToken>
  <Contents>
    <Key>2026/img1.jpg</Key>
    <LastModified>2026-01-15T12:00:00.000Z</LastModified>
    <ETag>&quot;b10a8db164e0754105b7a99be72e3fe5&quot;</ETag>
    <Size>1024</Size>
    <StorageClass>STANDARD</StorageClass>
  </Contents>
  <Contents>
    <Key>2026/img2.png</Key>
    <LastModified>2026-01-16T15:30:00.000Z</LastModified>
    <ETag>&quot;d41d8cd98f00b204e9800998ecf8427e&quot;</ETag>
    <Size>2048</Size>
    <StorageClass>STANDARD</StorageClass>
  </Contents>
  <CommonPrefixes>
    <Prefix>2026/vacation/</Prefix>
  </CommonPrefixes>
</ListBucketResult>''';

      final result = ListObjectsResult.fromXml(xml);

      expect(result.objects.length, equals(2));
      expect(result.objects[0].key, equals('2026/img1.jpg'));
      expect(result.objects[0].size, equals(1024));
      expect(
          result.objects[0].eTag, equals('b10a8db164e0754105b7a99be72e3fe5'));
      expect(result.objects[0].storageClass, equals('STANDARD'));

      expect(result.objects[1].key, equals('2026/img2.png'));
      expect(result.objects[1].size, equals(2048));

      expect(result.commonPrefixes, equals(['2026/vacation/']));
      expect(result.isTruncated, isTrue);
      expect(result.nextContinuationToken, equals('token-xyz-123'));
      expect(result.keyCount, equals(2));
    });

    test('builds CompleteMultipartUpload XML with parts sorted by partNumber',
        () {
      final parts = [
        (partNumber: 2, eTag: 'etag2'),
        (partNumber: 1, eTag: '"etag1"'),
      ];

      final xml = S3XmlParser.buildCompleteMultipartUploadXml(parts);

      expect(xml, contains('<PartNumber>1</PartNumber>'));
      expect(xml, contains('<ETag>"etag1"</ETag>'));
      expect(xml, contains('<PartNumber>2</PartNumber>'));
      expect(xml, contains('<ETag>"etag2"</ETag>'));

      // Ensure Part 1 appears before Part 2 in the XML
      final part1Index = xml.indexOf('<PartNumber>1</PartNumber>');
      final part2Index = xml.indexOf('<PartNumber>2</PartNumber>');
      expect(part1Index, lessThan(part2Index));
    });

    test('builds DeleteObjects XML properly', () {
      final xml = S3XmlParser.buildDeleteObjectsXml(['file1.pdf', 'file2.jpg']);
      expect(xml, contains('<Quiet>true</Quiet>'));
      expect(xml, contains('<Key>file1.pdf</Key>'));
      expect(xml, contains('<Key>file2.jpg</Key>'));
    });

    test('parses ListAllMyBucketsResult XML', () {
      const xml = '''<?xml version="1.0" encoding="UTF-8"?>
<ListAllMyBucketsResult>
  <Buckets>
    <Bucket>
      <Name>bucket-one</Name>
      <CreationDate>2026-01-01T00:00:00.000Z</CreationDate>
    </Bucket>
    <Bucket>
      <Name>bucket-two</Name>
      <CreationDate>2026-02-01T12:00:00.000Z</CreationDate>
    </Bucket>
  </Buckets>
</ListAllMyBucketsResult>''';

      final buckets = S3Bucket.listFromXml(xml);
      expect(buckets.length, equals(2));
      expect(buckets[0].name, equals('bucket-one'));
      expect(buckets[1].name, equals('bucket-two'));
    });
  });
}
