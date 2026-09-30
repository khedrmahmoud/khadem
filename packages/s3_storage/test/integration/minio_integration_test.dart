import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:s3_storage/s3_storage.dart';
import 'package:test/test.dart';

void main() {
  final endpoint = Platform.environment['S3_TEST_ENDPOINT'];
  final accessKey = Platform.environment['S3_TEST_ACCESS_KEY'] ?? 'minioadmin';
  final secretKey = Platform.environment['S3_TEST_SECRET_KEY'] ?? 'minioadmin';
  final bucket =
      Platform.environment['S3_TEST_BUCKET'] ?? 'khadem-integration-test';
  final region = Platform.environment['S3_TEST_REGION'] ?? 'us-east-1';

  final shouldRun = endpoint != null && endpoint.isNotEmpty;

  group('Live S3 / MinIO Integration Tests', () {
    late S3Storage client;

    setUpAll(() {
      if (!shouldRun) return;

      final config = S3ClientConfig(
        endpoint: endpoint,
        region: region,
        credentials: S3Credentials(accessKey: accessKey, secretKey: secretKey),
        allowHttp: endpoint.startsWith('http://'),
        pathStyle: true, // typical for MinIO / local dev
      );
      client = S3Storage(config: config);
    });

    test(
      'Full S3 object and bucket lifecycle against live provider',
      () async {
        // 1. Ensure bucket exists
        final bucketAlreadyExists = await client.bucketExists(bucket: bucket);
        if (!bucketAlreadyExists) {
          await client.createBucket(bucket: bucket);
        }

        const testKey = 'integration-tests/sample.txt';
        const testContent = 'Hello from Khadem S3 Storage integration test!';

        // 2. Put object with custom metadata
        await client.putObjectBytes(
          bucket: bucket,
          key: testKey,
          bytes: utf8.encode(testContent),
          options: const PutObjectOptions(
            contentType: 'text/plain',
            metadata: {'runner': 'automated-test'},
          ),
        );

        // 3. Verify exists and headObject
        expect(await client.exists(bucket: bucket, key: testKey), isTrue);

        final meta = await client.headObject(bucket: bucket, key: testKey);
        expect(meta.contentType, equals('text/plain'));
        expect(meta.contentLength, equals(utf8.encode(testContent).length));
        expect(meta.customMetadata['runner'], equals('automated-test'));

        // 4. Get object and verify content
        final s3Obj = await client.getObject(bucket: bucket, key: testKey);
        final downloadedContent = await s3Obj.readAsString();
        expect(downloadedContent, equals(testContent));

        // 5. List objects
        final listResult = await client.listObjectsV2(
          bucket: bucket,
          prefix: 'integration-tests/',
        );
        expect(listResult.objects.any((o) => o.key == testKey), isTrue);

        // 6. Presigned GET URL
        final presignedGet = client.presignGetObject(
          bucket: bucket,
          key: testKey,
          expiresIn: const Duration(minutes: 5),
        );
        final presignedRes = await http.get(presignedGet);
        expect(presignedRes.statusCode, equals(200));
        expect(presignedRes.body, equals(testContent));

        // 7. Multipart upload with 2 parts (each 5MB)
        const multipartKey = 'integration-tests/large-multipart.dat';
        const partSize = 5 * 1024 * 1024; // 5 MB min AWS size
        final part1Data = Uint8List(partSize)
          ..fillRange(0, partSize, 65); // 'A'
        final part2Data = Uint8List(1024)..fillRange(0, 1024, 66); // 'B'

        final multipartStream = Stream.fromIterable([part1Data, part2Data]);
        final mpResult = await client.uploadStreamMultipart(
          bucket: bucket,
          key: multipartKey,
          stream: multipartStream,
        );
        expect(mpResult.etag, isNotEmpty);

        // Verify multipart object
        expect(await client.exists(bucket: bucket, key: multipartKey), isTrue);
        final mpMeta =
            await client.headObject(bucket: bucket, key: multipartKey);
        expect(mpMeta.contentLength, equals(partSize + 1024));

        // 8. Cleanup objects
        await client.deleteObject(bucket: bucket, key: testKey);
        await client.deleteObject(bucket: bucket, key: multipartKey);

        expect(await client.exists(bucket: bucket, key: testKey), isFalse);
        expect(await client.exists(bucket: bucket, key: multipartKey), isFalse);
      },
      skip: shouldRun
          ? false
          : 'Live S3 integration test requires S3_TEST_ENDPOINT environment variable (e.g. S3_TEST_ENDPOINT=http://localhost:9000)',
    );
  });
}
