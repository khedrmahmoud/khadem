import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:s3_storage/s3_storage.dart';
import 'package:test/test.dart';

void main() {
  group('S3Storage Client Operations', () {
    const defaultEndpoint = 'https://s3.us-east-1.amazonaws.com';
    const accessKey = 'AKIAIOSFODNN7EXAMPLE';
    const secretKey = 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY';

    final config = S3ClientConfig(
      endpoint: defaultEndpoint,
      region: 'us-east-1',
      credentials: S3Credentials(accessKey: accessKey, secretKey: secretKey),
      maxRetries: 0,
    );

    test('putObject sends correct headers and body bytes', () async {
      late http.Request recordedRequest;

      final mockClient = MockClient((request) async {
        recordedRequest = request;
        return http.Response('', 200, headers: {'etag': '"test-etag"'});
      });

      final client = S3Storage(config: config, httpClient: mockClient);

      await client.putObject(
        bucket: 'mybucket',
        key: 'docs/test.txt',
        body: Stream.value(utf8.encode('Hello World')),
        contentLength: 11,
        options: const PutObjectOptions(
          contentType: 'text/plain',
          acl: 'public-read',
          metadata: {'author': 'Khadem'},
        ),
      );

      expect(recordedRequest.method, equals('PUT'));
      expect(recordedRequest.url.host,
          equals('mybucket.s3.us-east-1.amazonaws.com'));
      expect(recordedRequest.url.path, equals('/docs/test.txt'));
      expect(recordedRequest.headers['content-type'], equals('text/plain'));
      expect(recordedRequest.headers['content-length'], equals('11'));
      expect(recordedRequest.headers['x-amz-acl'], equals('public-read'));
      expect(recordedRequest.headers['x-amz-meta-author'], equals('Khadem'));
      expect(recordedRequest.body, equals('Hello World'));
    });

    test('putObjectBytes convenience method works with MIME auto-detection',
        () async {
      late http.Request recordedRequest;

      final mockClient = MockClient((request) async {
        recordedRequest = request;
        return http.Response('', 200, headers: {'etag': '"etag-123"'});
      });

      final client = S3Storage(config: config, httpClient: mockClient);

      await client.putObjectBytes(
        bucket: 'mybucket',
        key: 'images/photo.png',
        bytes: [1, 2, 3, 4],
      );

      expect(recordedRequest.method, equals('PUT'));
      expect(recordedRequest.headers['content-length'], equals('4'));
      expect(recordedRequest.headers['content-type'], equals('image/png'));
    });

    test(
        'getObject streams response body and supports readAsBytes / readAsString',
        () async {
      final mockClient = MockClient((request) async {
        expect(request.method, equals('GET'));
        expect(request.headers['range'], equals('bytes=0-10'));
        return http.Response(
          'Sample Data',
          200,
          headers: {
            'content-type': 'text/plain',
            'content-length': '11',
            'etag': '"etag-get"',
            'last-modified': 'Wed, 21 Oct 2015 07:28:00 GMT',
          },
        );
      });

      final client = S3Storage(config: config, httpClient: mockClient);

      final s3Obj = await client.getObject(
        bucket: 'mybucket',
        key: 'sample.txt',
        range: 'bytes=0-10',
      );

      expect(s3Obj.metadata.contentLength, equals(11));
      expect(s3Obj.metadata.contentType, equals('text/plain'));
      expect(s3Obj.metadata.etag, equals('etag-get'));
      expect(s3Obj.metadata.lastModified?.year, equals(2015));

      final str = await s3Obj.readAsString();
      expect(str, equals('Sample Data'));
    });

    test('headObject parses headers into S3ObjectMeta correctly', () async {
      final mockClient = MockClient((request) async {
        expect(request.method, equals('HEAD'));
        return http.Response(
          '',
          200,
          headers: {
            'content-type': 'application/json',
            'content-length': '42',
            'etag': '"etag-head"',
            'last-modified': 'Thu, 01 Jan 2026 00:00:00 GMT',
            'x-amz-meta-custom': 'custom-val',
          },
        );
      });

      final client = S3Storage(config: config, httpClient: mockClient);

      final meta =
          await client.headObject(bucket: 'mybucket', key: 'data.json');
      expect(meta.contentLength, equals(42));
      expect(meta.contentType, equals('application/json'));
      expect(meta.etag, equals('etag-head'));
      expect(meta.customMetadata['custom'], equals('custom-val'));
    });

    test('exists returns true on 200, false on 404, throws on 403', () async {
      var callCount = 0;
      final mockClient = MockClient((request) async {
        callCount++;
        if (callCount == 1) {
          return http.Response('', 200);
        } else if (callCount == 2) {
          return http.Response('', 404);
        } else {
          return http.Response(
            '<Error><Code>AccessDenied</Code><Message>Forbidden</Message></Error>',
            403,
          );
        }
      });

      final client = S3Storage(config: config, httpClient: mockClient);

      expect(await client.exists(bucket: 'mybucket', key: 'found.txt'), isTrue);
      expect(
          await client.exists(bucket: 'mybucket', key: 'missing.txt'), isFalse);
      expect(
        () => client.exists(bucket: 'mybucket', key: 'forbidden.txt'),
        throwsA(isA<S3AuthException>()),
      );
    });

    test('deleteObject sends DELETE method to target key', () async {
      late http.Request recordedRequest;

      final mockClient = MockClient((request) async {
        recordedRequest = request;
        return http.Response('', 204);
      });

      final client = S3Storage(config: config, httpClient: mockClient);

      await client.deleteObject(bucket: 'mybucket', key: 'deleted.txt');
      expect(recordedRequest.method, equals('DELETE'));
      expect(recordedRequest.url.path, equals('/deleted.txt'));
    });

    test('deleteObjects sends batch delete XML payload', () async {
      late http.Request recordedRequest;

      final mockClient = MockClient((request) async {
        recordedRequest = request;
        return http.Response(
          '<DeleteResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/"/>',
          200,
        );
      });

      final client = S3Storage(config: config, httpClient: mockClient);

      await client.deleteObjects(
        bucket: 'mybucket',
        keys: ['file1.txt', 'file2.txt'],
      );

      expect(recordedRequest.method, equals('POST'));
      expect(recordedRequest.url.queryParameters.containsKey('delete'), isTrue);
      expect(recordedRequest.body, contains('<Quiet>true</Quiet>'));
      expect(recordedRequest.body, contains('<Key>file1.txt</Key>'));
      expect(recordedRequest.body, contains('<Key>file2.txt</Key>'));
    });

    test('copyObject sets x-amz-copy-source header', () async {
      late http.Request recordedRequest;

      final mockClient = MockClient((request) async {
        recordedRequest = request;
        return http.Response(
          '<CopyObjectResult><ETag>"copy-etag"</ETag><LastModified>2026-01-01T00:00:00.000Z</LastModified></CopyObjectResult>',
          200,
        );
      });

      final client = S3Storage(config: config, httpClient: mockClient);

      await client.copyObject(
        sourceBucket: 'source-bucket',
        sourceKey: 'source/pic.png',
        destinationBucket: 'dest-bucket',
        destinationKey: 'backup/pic.png',
      );

      expect(recordedRequest.method, equals('PUT'));
      expect(recordedRequest.headers['x-amz-copy-source'],
          equals('/source-bucket/source/pic.png'));
    });

    test('listObjectsV2 passes query parameters and returns parsed result',
        () async {
      const xmlResponse = '''<?xml version="1.0" encoding="UTF-8"?>
<ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">
    <Name>mybucket</Name>
    <Prefix>photos/</Prefix>
    <KeyCount>1</KeyCount>
    <MaxKeys>10</MaxKeys>
    <IsTruncated>false</IsTruncated>
    <Contents>
        <Key>photos/beach.jpg</Key>
        <LastModified>2026-01-01T12:00:00.000Z</LastModified>
        <ETag>&quot;etag1&quot;</ETag>
        <Size>12345</Size>
        <StorageClass>STANDARD</StorageClass>
    </Contents>
</ListBucketResult>''';

      late http.Request recordedRequest;
      final mockClient = MockClient((request) async {
        recordedRequest = request;
        return http.Response(xmlResponse, 200);
      });

      final client = S3Storage(config: config, httpClient: mockClient);

      final result = await client.listObjectsV2(
        bucket: 'mybucket',
        prefix: 'photos/',
        maxKeys: 10,
      );

      expect(recordedRequest.url.queryParameters['list-type'], equals('2'));
      expect(recordedRequest.url.queryParameters['prefix'], equals('photos/'));
      expect(recordedRequest.url.queryParameters['max-keys'], equals('10'));

      expect(result.name, equals('mybucket'));
      expect(result.isTruncated, isFalse);
      expect(result.objects.length, equals(1));
      expect(result.objects.first.key, equals('photos/beach.jpg'));
      expect(result.objects.first.size, equals(12345));
    });

    test('multipart upload lifecycle works as expected', () async {
      final requests = <http.Request>[];

      final mockClient = MockClient((request) async {
        requests.add(request);

        // 1. Create multipart
        if (request.method == 'POST' &&
            request.url.queryParameters.containsKey('uploads')) {
          return http.Response(
            '''<InitiateMultipartUploadResult>
                 <Bucket>mybucket</Bucket>
                 <Key>largefile.bin</Key>
                 <UploadId>upload-12345</UploadId>
               </InitiateMultipartUploadResult>''',
            200,
          );
        }

        // 2. Upload part
        if (request.method == 'PUT' &&
            request.url.queryParameters.containsKey('partNumber')) {
          final partNum = request.url.queryParameters['partNumber'];
          return http.Response('', 200,
              headers: {'etag': '"etag-part-$partNum"'});
        }

        // 3. Complete multipart
        if (request.method == 'POST' &&
            request.url.queryParameters.containsKey('uploadId')) {
          return http.Response(
            '''<CompleteMultipartUploadResult>
                 <Location>http://example.com/mybucket/largefile.bin</Location>
                 <Bucket>mybucket</Bucket>
                 <Key>largefile.bin</Key>
                 <ETag>"completed-etag"</ETag>
               </CompleteMultipartUploadResult>''',
            200,
          );
        }

        return http.Response('', 400);
      });

      final client = S3Storage(config: config, httpClient: mockClient);

      // Low-level multipart test
      final init = await client.createMultipartUpload(
          bucket: 'mybucket', key: 'largefile.bin');
      expect(init.uploadId, equals('upload-12345'));

      final part1 = await client.uploadPart(
        bucket: 'mybucket',
        key: 'largefile.bin',
        uploadId: init.uploadId,
        partNumber: 1,
        body: Stream.value([1, 2, 3]),
        contentLength: 3,
      );
      expect(part1.partNumber, equals(1));
      expect(part1.etag, equals('etag-part-1'));

      final completed = await client.completeMultipartUpload(
        bucket: 'mybucket',
        key: 'largefile.bin',
        uploadId: init.uploadId,
        parts: [part1],
      );
      expect(completed.etag, equals('completed-etag'));
      expect(requests.length, equals(3));
    });

    test('uploadStreamMultipart automatically chunks and completes stream',
        () async {
      final requests = <http.Request>[];

      final mockClient = MockClient((request) async {
        requests.add(request);

        if (request.method == 'POST' &&
            request.url.queryParameters.containsKey('uploads')) {
          return http.Response(
            '''<InitiateMultipartUploadResult>
                 <Bucket>mybucket</Bucket>
                 <Key>streamed.dat</Key>
                 <UploadId>stream-upload-abc</UploadId>
               </InitiateMultipartUploadResult>''',
            200,
          );
        }

        if (request.method == 'PUT' &&
            request.url.queryParameters.containsKey('partNumber')) {
          final partNum = request.url.queryParameters['partNumber'];
          return http.Response('', 200, headers: {'etag': '"etag-$partNum"'});
        }

        if (request.method == 'POST' &&
            request.url.queryParameters.containsKey('uploadId')) {
          return http.Response(
            '''<CompleteMultipartUploadResult>
                 <Bucket>mybucket</Bucket>
                 <Key>streamed.dat</Key>
                 <ETag>"final-etag"</ETag>
               </CompleteMultipartUploadResult>''',
            200,
          );
        }

        return http.Response('', 400);
      });

      final client = S3Storage(config: config, httpClient: mockClient);

      // Generate a stream of 150 bytes with minPartSize = 64 (expecting 3 parts: 64, 64, 22)
      final stream = Stream.fromIterable([
        Uint8List.fromList(List.filled(75, 1)),
        Uint8List.fromList(List.filled(75, 2)),
      ]);

      final result = await client.uploadStreamMultipart(
        bucket: 'mybucket',
        key: 'streamed.dat',
        stream: stream,
        minPartSize: 64,
      );

      expect(result.etag, equals('final-etag'));
      // 1 init + 3 parts + 1 complete = 5 requests
      expect(requests.length, equals(5));
      expect(requests[0].method, equals('POST')); // init
      expect(requests[1].method, equals('PUT')); // part 1
      expect(requests[2].method, equals('PUT')); // part 2
      expect(requests[3].method, equals('PUT')); // part 3
      expect(requests[4].method, equals('POST')); // complete
    });

    test('uploadStreamMultipart aborts upload on failure', () async {
      final requests = <http.Request>[];

      final mockClient = MockClient((request) async {
        requests.add(request);

        if (request.method == 'POST' &&
            request.url.queryParameters.containsKey('uploads')) {
          return http.Response(
            '''<InitiateMultipartUploadResult>
                 <Bucket>mybucket</Bucket>
                 <Key>streamed.dat</Key>
                 <UploadId>stream-upload-fail</UploadId>
               </InitiateMultipartUploadResult>''',
            200,
          );
        }

        // Part 1 fails
        if (request.method == 'PUT' &&
            request.url.queryParameters.containsKey('partNumber')) {
          return http.Response(
              '<Error><Code>InternalError</Code></Error>', 500);
        }

        // Abort
        if (request.method == 'DELETE' &&
            request.url.queryParameters.containsKey('uploadId')) {
          return http.Response('', 204);
        }

        return http.Response('', 400);
      });

      final client = S3Storage(config: config, httpClient: mockClient);

      final stream = Stream.value(Uint8List.fromList(List.filled(100, 1)));

      await expectLater(
        client.uploadStreamMultipart(
          bucket: 'mybucket',
          key: 'streamed.dat',
          stream: stream,
          minPartSize: 64,
        ),
        throwsA(isA<S3UploadException>()),
      );

      // Verify that abort was sent
      final abortRequest = requests.firstWhere((r) => r.method == 'DELETE');
      expect(abortRequest.url.queryParameters['uploadId'],
          equals('stream-upload-fail'));
    });

    test(
        'bucket operations (createBucket, deleteBucket, bucketExists, listBuckets)',
        () async {
      var createCalled = false;
      var deleteCalled = false;

      final mockClient = MockClient((request) async {
        if (request.method == 'PUT' && request.url.path == '/') {
          createCalled = true;
          return http.Response('', 200);
        }
        if (request.method == 'DELETE' && request.url.path == '/') {
          deleteCalled = true;
          return http.Response('', 204);
        }
        if (request.method == 'HEAD' && request.url.path == '/') {
          return http.Response('', 200);
        }
        if (request.method == 'GET' && request.url.path == '/') {
          return http.Response(
            '''<ListAllMyBucketsResult>
                 <Buckets>
                   <Bucket>
                     <Name>bucket-a</Name>
                     <CreationDate>2026-01-01T00:00:00.000Z</CreationDate>
                   </Bucket>
                 </Buckets>
               </ListAllMyBucketsResult>''',
            200,
          );
        }
        return http.Response('', 400);
      });

      final client = S3Storage(config: config, httpClient: mockClient);

      await client.createBucket(bucket: 'test-bucket');
      expect(createCalled, isTrue);

      expect(await client.bucketExists(bucket: 'test-bucket'), isTrue);

      final buckets = await client.listBuckets();
      expect(buckets.length, equals(1));
      expect(buckets.first.name, equals('bucket-a'));

      await client.deleteBucket(bucket: 'test-bucket');
      expect(deleteCalled, isTrue);
    });
  });
}
