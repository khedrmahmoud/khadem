# s3_storage

A high-performance, production-ready, framework-agnostic Dart client for **AWS S3** and S3-compatible object storage engines (**MinIO**, **Cloudflare R2**, **Backblaze B2**, and more).

Designed from first principles for modern server-side Dart backends with:
- **Zero Framework Coupling**: Standalone pure Dart package (works with Khadem, Shelf, Dart Frog, or raw Dart CLI/server applications).
- **True Streaming Memory Safety**: Never buffers multi-gigabyte files into memory. Streams directly from disk or network to S3 and vice versa in constant memory ($O(1)$ RAM).
- **Full AWS Signature Version 4 (SigV4)**: Compliant canonical request normalization, RFC 3986 percent-encoding, alphanumeric query parameter sorting, payload SHA-256 hashing, and 4-tier HMAC key derivation (`date` -> `region` -> `service` -> `signing_key`).
- **SigV4 Presigned URLs**: Query-based signed URLs for secure direct-to-browser GET downloads and PUT uploads.
- **Robust Resilience & Retries**: Conservative exponential backoff with full jitter for transient 429, 5xx, socket closures, and connection timeouts.
- **High-Level & Low-Level Multipart Uploads**: Automated chunking of unbounded streams into standard $\ge 5\,\text{MB}$ parts with automatic cleanup abort on failure to eliminate orphaned storage costs.
- **Strict Security & Secret Masking**: Credentials automatically masked in string representations and logs. Enforces HTTPS unless connecting to localhost or explicitly opting into `allowHttp: true`.

---

## Table of Contents

- [Supported Providers](#supported-providers)
- [Installation](#installation)
- [Quick Start](#quick-start)
- [Provider Configuration](#provider-configuration)
  - [AWS S3](#aws-s3)
  - [MinIO (Local Dev / Self-Hosted)](#minio-local-dev--self-hosted)
  - [Cloudflare R2](#cloudflare-r2)
  - [Backblaze B2](#backblaze-b2)
- [Core Operations](#core-operations)
  - [Uploading Objects (PutObject)](#uploading-objects-putobject)
  - [Downloading & Streaming Objects (GetObject)](#downloading--streaming-objects-getobject)
  - [Object Metadata & Existence (HeadObject & Exists)](#object-metadata--existence-headobject--exists)
  - [Deleting Objects (Single & Batch)](#deleting-objects-single--batch)
  - [Copying Objects (CopyObject)](#copying-objects-copyobject)
  - [Listing Objects (ListObjectsV2)](#listing-objects-listobjectsv2)
- [Presigned URLs](#presigned-urls)
  - [Presigned GET (Downloads)](#presigned-get-downloads)
  - [Presigned PUT (Direct Client Uploads)](#presigned-put-direct-client-uploads)
- [Multipart Uploads](#multipart-uploads)
  - [High-Level Streaming Multipart (Recommended)](#high-level-streaming-multipart-recommended)
  - [Low-Level Multipart Primitives](#low-level-multipart-primitives)
- [Bucket Management](#bucket-management)
- [Architecture & Memory Safety](#architecture--memory-safety)
- [Error Handling & Exceptions](#error-handling--exceptions)
- [Testing](#testing)
- [License](#license)

---

## Supported Providers

| Provider | Path-Style | Virtual-Hosted Style | Tested |
| :--- | :---: | :---: | :---: |
| **AWS S3** | Supported | **Default** | Yes |
| **MinIO** | **Default (Auto-detected)** | Supported | Yes |
| **Cloudflare R2** | Supported | **Default** | Yes |
| **Backblaze B2** | Supported | **Default** | Yes |
| **Custom / Ceph / Wasabi** | Auto-detected | Auto-detected | Yes |

---

## Installation

Add `s3_storage` to your `pubspec.yaml`:

```yaml
dependencies:
  s3_storage: ^0.1.0
```

Then run:

```bash
dart pub get
```

---

## Quick Start

```dart
import 'dart:io';
import 'package:s3_storage/s3_storage.dart';

void main() async {
  // 1. Initialize S3 client
  final s3 = S3Storage(
    endpoint: 'https://s3.us-east-1.amazonaws.com',
    region: 'us-east-1',
    accessKey: Platform.environment['AWS_ACCESS_KEY_ID']!,
    secretKey: Platform.environment['AWS_SECRET_ACCESS_KEY']!,
    bucket: 'my-production-bucket',
  );

  // 2. Upload file
  await s3.putObject(
    key: 'reports/annual-2026.pdf',
    body: File('annual-2026.pdf'),
    options: const PutObjectOptions(
      contentType: 'application/pdf',
      metadata: {'department': 'finance'},
    ),
  );

  // 3. Check existence
  final exists = await s3.exists(key: 'reports/annual-2026.pdf');
  print('Exists: $exists');

  // 4. Generate 15-minute download URL
  final downloadUrl = s3.presignGetObject(
    key: 'reports/annual-2026.pdf',
    expiresIn: const Duration(minutes: 15),
  );
  print('Download URL: $downloadUrl');

  // 5. Close client when shutting down server
  s3.close();
}
```

---

## Provider Configuration

### AWS S3

For standard AWS S3, use virtual-hosted style (default).

```dart
final s3 = S3Storage(
  endpoint: 'https://s3.us-east-1.amazonaws.com',
  region: 'us-east-1',
  accessKey: 'AKIAIOSFODNN7EXAMPLE',
  secretKey: 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY',
  bucket: 'my-aws-bucket',
);
```

### MinIO (Local Dev / Self-Hosted)

For local development with MinIO over plain HTTP, set `allowHttp: true`. MinIO running on `localhost`, IP addresses, or non-standard ports automatically defaults to path-style addressing (`http://localhost:9000/bucket/key`).

```dart
final s3 = S3Storage(
  endpoint: 'http://localhost:9000',
  region: 'us-east-1',
  accessKey: 'minioadmin',
  secretKey: 'minioadmin',
  bucket: 'local-dev-bucket',
  allowHttp: true, // Required when connecting over plain HTTP
  usePathStyle: true,
);
```

### Cloudflare R2

Cloudflare R2 uses account-specific endpoints and `region: 'auto'`.

```dart
final s3 = S3Storage(
  endpoint: 'https://<ACCOUNT_ID>.r2.cloudflarestorage.com',
  region: 'auto',
  accessKey: '<R2_ACCESS_KEY_ID>',
  secretKey: '<R2_SECRET_ACCESS_KEY>',
  bucket: 'my-r2-bucket',
);
```

### Backblaze B2

Backblaze B2 S3-compatible API uses regional endpoints:

```dart
final s3 = S3Storage(
  endpoint: 'https://s3.us-west-004.backblazeb2.com',
  region: 'us-west-004',
  accessKey: '<KEY_ID>',
  secretKey: '<APPLICATION_KEY>',
  bucket: 'my-b2-bucket',
);
```

---

## Core Operations

### Uploading Objects (PutObject)

`putObject` accepts:
- `List<int>` / `Uint8List`
- `String` (automatically UTF-8 encoded)
- `File` (automatically streamed from disk with exact `content-length`)
- `Stream<List<int>>` (streaming body)

```dart
// Upload raw bytes
await s3.putObjectBytes(
  key: 'avatars/user-123.png',
  bytes: avatarBytes,
  contentType: 'image/png',
);

// Upload text
await s3.putObject(
  key: 'logs/server.log',
  body: '2026-09-30 Application started successfully.',
  contentType: 'text/plain',
);

// Upload File directly without reading entire file into memory
await s3.putObject(
  key: 'backups/db-dump.tar.gz',
  body: File('/var/backups/db-dump.tar.gz'),
  options: const PutObjectOptions(
    storageClass: 'STANDARD_IA',
    metadata: {'source': 'nightly-cron'},
  ),
);

// Upload arbitrary stream with known content length
await s3.putObject(
  key: 'streams/audio.wav',
  body: audioStream,
  contentLength: totalAudioBytes,
  contentType: 'audio/wav',
);
```

### Downloading & Streaming Objects (GetObject)

To download an object without exhausting memory, read the response stream chunk-by-chunk or pipe it into a file:

```dart
final s3Object = await s3.getObject(key: 'videos/intro.mp4');

print('Content-Type: ${s3Object.metadata.contentType}');
print('Size: ${s3Object.metadata.contentLength} bytes');

// Pipe stream directly to local file (O(1) memory)
final fileSink = File('intro.mp4').openWrite();
await s3Object.contentStream.pipe(fileSink);

// Or read in-memory if small:
final bytes = await s3Object.readAsBytes();
final text = await s3Object.readAsString();

// Byte Range Request (e.g. streaming / resuming partial content)
final partialObject = await s3.getObject(
  key: 'videos/intro.mp4',
  range: 'bytes=0-1048575', // First 1 MB
);
```

### Object Metadata & Existence (HeadObject & Exists)

```dart
// Check if object exists (handles 404 cleanly, rethrows auth/connection errors)
if (await s3.exists(key: 'documents/contract.pdf')) {
  // Fetch metadata without fetching body
  final meta = await s3.headObject(key: 'documents/contract.pdf');
  print('ETag: ${meta.eTag}');
  print('Size: ${meta.contentLength}');
  print('Last Modified: ${meta.lastModified}');
  print('Custom Metadata: ${meta.customMetadata}');
}
```

### Deleting Objects (Single & Batch)

```dart
// Delete single object
await s3.deleteObject(key: 'temporary/file.tmp');

// Batch delete up to 1000 objects in a single HTTP request
await s3.deleteObjects(
  keys: [
    'cache/chunk-1.bin',
    'cache/chunk-2.bin',
    'cache/chunk-3.bin',
  ],
  quiet: true, // Only return errors in response
);
```

### Copying Objects (CopyObject)

```dart
await s3.copyObject(
  sourceBucket: 'raw-uploads',
  sourceKey: 'incoming/photo.jpg',
  destinationBucket: 'production-assets',
  destinationKey: 'photos/photo-2026.jpg',
  options: const PutObjectOptions(
    acl: 'public-read',
    metadata: {'processed': 'true'},
  ),
);
```

### Listing Objects (ListObjectsV2)

```dart
final result = await s3.listObjectsV2(
  prefix: 'users/123/',
  maxKeys: 100,
);

for (final object in result.objects) {
  print('${object.key} (${object.size} bytes, modified ${object.lastModified})');
}

// Handling Pagination
if (result.isTruncated) {
  final nextPage = await s3.listObjectsV2(
    prefix: 'users/123/',
    continuationToken: result.nextContinuationToken,
  );
}

// Directory-style grouping using delimiter
final dirResult = await s3.listObjectsV2(
  prefix: 'photos/',
  delimiter: '/',
);
print('Subdirectories: ${dirResult.commonPrefixes}');
```

---

## Presigned URLs

### Presigned GET (Downloads)

Generates a time-limited, signed URL for clients (browsers, mobile apps) to download private files securely without proxying through your backend server:

```dart
final downloadUri = s3.presignGetObject(
  key: 'invoices/inv-9002.pdf',
  expiresIn: const Duration(minutes: 30),
);

print('Direct download link: $downloadUri');
```

### Presigned PUT (Direct Client Uploads)

Generates a signed URL allowing web or mobile clients to upload directly to S3:

```dart
final uploadUri = s3.presignPutObject(
  key: 'uploads/user-avatar.jpg',
  expiresIn: const Duration(minutes: 15),
  contentType: 'image/jpeg',
);

// Frontend client can now perform:
// fetch(uploadUri, { method: 'PUT', headers: { 'Content-Type': 'image/jpeg' }, body: file })
```

---

## Multipart Uploads

### High-Level Streaming Multipart (Recommended)

When uploading large files (e.g. videos, database dumps, archives) or streaming data of unknown length, `uploadStreamMultipart` partitions the incoming stream into memory-safe chunks ($\ge 5\,\text{MB}$ each) and uploads them concurrently or sequentially.

If any failure occurs, `s3_storage` **automatically sends an AbortMultipartUpload request** to clean up allocated parts and prevent hidden storage bills.

```dart
final largeStream = File('large-dataset.csv').openRead();

final completed = await s3.uploadStreamMultipart(
  key: 'datasets/large-dataset.csv',
  stream: largeStream,
  minPartSize: 5 * 1024 * 1024, // 5 MB minimum
  options: const PutObjectOptions(
    contentType: 'text/csv',
    storageClass: 'STANDARD_IA',
  ),
);

print('Completed ETag: ${completed.eTag}');
```

### Low-Level Multipart Primitives

For distributed workers or background jobs uploading separate parts independently:

```dart
// 1. Initiate upload
final init = await s3.createMultipartUpload(key: 'huge-file.iso');
final uploadId = init.uploadId;

try {
  // 2. Upload individual parts
  final part1 = await s3.uploadPart(
    key: 'huge-file.iso',
    uploadId: uploadId,
    partNumber: 1,
    bytes: chunk1Bytes,
  );

  final part2 = await s3.uploadPart(
    key: 'huge-file.iso',
    uploadId: uploadId,
    partNumber: 2,
    bytes: chunk2Bytes,
  );

  // 3. Complete upload
  final completed = await s3.completeMultipartUpload(
    key: 'huge-file.iso',
    uploadId: uploadId,
    parts: [part1, part2],
  );
} catch (e) {
  // 4. Abort on error
  await s3.abortMultipartUpload(
    key: 'huge-file.iso',
    uploadId: uploadId,
  );
  rethrow;
}
```

---

## Bucket Management

```dart
// Check if bucket exists
final exists = await s3.bucketExists(bucket: 'my-bucket');

// Create bucket
if (!exists) {
  await s3.createBucket(bucket: 'my-bucket');
}

// List all buckets owned by credentials
final buckets = await s3.listBuckets();
for (final b in buckets) {
  print('Bucket: ${b.name} (Created: ${b.creationDate})');
}

// Delete bucket (must be empty)
await s3.deleteBucket(bucket: 'my-bucket');
```

---

## Architecture & Memory Safety

### Streaming Pipeline

```
[Network / Disk Stream] 
       │
       ▼
[PartStreamChunker]  ── (Buffers only 1 chunk at a time, max minPartSize, e.g. 5 MB)
       │
       ▼
[SigV4 Chunk Signer] ── (Signs SHA-256 payload on the fly)
       │
       ▼
[S3HttpClient]       ── (Streams bytes over HTTP chunked transfer)
       │
       ▼
[S3 / MinIO Server]
```

At no point does `s3_storage` load an entire 10 GB file into memory. Peak heap memory is strictly bounded by the `minPartSize` buffer size ($5\,\text{MB}$ default).

---

## Error Handling & Exceptions

All client operations throw typed, structured exceptions deriving from `S3Exception`:

| Exception | Status Code | Description |
| :--- | :---: | :--- |
| `S3AuthException` | 403 | Invalid credentials, expired token, or signature mismatch |
| `S3NotFoundException` | 404 | Bucket or object key does not exist |
| `S3ConnectionException` | - | Network unreachable, TLS handshake failure, or DNS failure |
| `S3TimeoutException` | 408 | Socket or request exceeded configured timeout |
| `S3UploadException` | - | Single-part or multipart upload failure (includes part & upload ID) |
| `S3ConfigException` | - | Invalid configuration, empty key, or path traversal attempt |

```dart
try {
  await s3.getObject(key: 'restricted/secret.pdf');
} on S3NotFoundException catch (e) {
  print('Object not found: ${e.key}');
} on S3AuthException catch (e) {
  print('Auth denied: ${e.message} (Request ID: ${e.requestId})');
} on S3ConnectionException catch (e) {
  print('Network error: ${e.originalError}');
} on S3Exception catch (e) {
  print('General S3 Error [${e.code}]: ${e.message}');
}
```

---

## Testing

The package includes comprehensive unit tests and a live integration test harness.

### Running Unit Tests

```bash
dart test
```

### Running Static Analysis

```bash
dart analyze
```

### Running Live MinIO Integration Tests

You can run live tests against a local or remote S3 / MinIO instance by providing environment variables:

```bash
export S3_TEST_ENDPOINT="http://localhost:9000"
export S3_TEST_ACCESS_KEY="minioadmin"
export S3_TEST_SECRET_KEY="minioadmin"
export S3_TEST_BUCKET="test-bucket"
export S3_TEST_REGION="us-east-1"

dart test test/integration/minio_integration_test.dart
```

When `S3_TEST_ENDPOINT` is omitted, the integration test suite skips gracefully.

---

## License

MIT License. See [LICENSE](LICENSE) for details.
