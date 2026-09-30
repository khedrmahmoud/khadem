import 'package:s3_storage/s3_storage.dart';

void main() async {
  // Configure client for AWS S3, MinIO, Cloudflare R2, or Backblaze B2
  final s3 = S3Storage(
    endpoint: 'https://s3.us-east-1.amazonaws.com',
    region: 'us-east-1',
    accessKey: 'AKIAIOSFODNN7EXAMPLE',
    secretKey: 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY',
    bucket: 'my-app-bucket',
  );

  print('Initialized S3Storage for bucket: ${s3.config.defaultBucket}');

  // 1. Uploading text or bytes
  await s3.putObject(
    key: 'greetings/hello.txt',
    body: 'Hello S3 from Dart!',
    contentType: 'text/plain',
    options: const PutObjectOptions(
      metadata: {'author': 'Khadem Team'},
    ),
  );
  print('Uploaded hello.txt');

  // 2. Checking object existence & inspecting metadata
  final exists = await s3.exists(key: 'greetings/hello.txt');
  print('hello.txt exists: $exists');

  if (exists) {
    final meta = await s3.headObject(key: 'greetings/hello.txt');
    print('Content-Type: ${meta.contentType}');
    print('Size: ${meta.contentLength} bytes');
    print('ETag: ${meta.eTag}');
  }

  // 3. Streaming download
  final s3Object = await s3.getObject(key: 'greetings/hello.txt');
  final content = await s3Object.readAsString();
  print('Downloaded content: $content');

  // 4. Generating a Presigned GET URL (15 minutes)
  final presignedGet = s3.presignGetObject(
    key: 'greetings/hello.txt',
  );
  print('Presigned Download URL: $presignedGet');

  // 5. Generating a Presigned PUT URL for direct browser uploads (10 minutes)
  final presignedPut = s3.presignPutObject(
    key: 'uploads/avatar.png',
    expiresIn: const Duration(minutes: 10),
    contentType: 'image/png',
  );
  print('Presigned Upload URL: $presignedPut');

  // 6. Listing objects with prefix
  final listing = await s3.listObjectsV2(prefix: 'greetings/');
  print('Found ${listing.objects.length} object(s):');
  for (final obj in listing.objects) {
    print(' - ${obj.key} (${obj.size} bytes)');
  }

  // 7. Cleanup
  await s3.deleteObject(key: 'greetings/hello.txt');
  print('Deleted hello.txt');

  s3.close();
}
