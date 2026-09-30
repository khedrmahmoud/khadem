# Changelog

All notable changes to the `s3_storage` package will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.1.0] - 2026-09-30

### Added
- **Core Architecture & Client**:
  - `S3Storage` unified client facade with support for AWS S3, MinIO, Cloudflare R2, Backblaze B2, and other S3-compatible providers.
  - `S3ClientConfig` supporting virtual-hosted style and path-style addressing with automatic detection for localhost, IP addresses, and non-standard ports.
  - Full AWS Signature Version 4 (SigV4) implementation (`AwsSignatureV4`, `CanonicalRequest`) with RFC 3986 percent-encoding, query sorting, payload SHA-256 hashing, and 4-tier HMAC signing key derivation.
  - Strict security controls: secret masking in `SignerCredentials.toString()`, path traversal protection in `SafeKeyValidator`, and mandatory HTTPS unless `allowHttp: true` or localhost.
- **Object Operations**:
  - `putObject` and `putObjectBytes` supporting raw bytes, strings, files, and binary streams with automatic MIME type lookup and customizable headers (`x-amz-acl`, `x-amz-storage-class`, `x-amz-meta-*`).
  - `getObject` returning streaming `S3Object` with constant memory usage ($O(1)$ RAM), supporting byte-range requests and stream piping.
  - `headObject` and `exists` for efficient metadata inspection and existence checking.
  - `deleteObject` and `deleteObjects` (batch XML deletion).
  - `copyObject` supporting cross-bucket and same-bucket object duplication.
  - `listObjectsV2` (`listObjects`) with pagination, prefix filtering, delimiter directory grouping, and key count tracking.
- **Presigned URLs**:
  - `presignedGetUrl` (`presignGetObject`) for secure, time-limited direct client downloads.
  - `presignedPutUrl` (`presignPutObject`) for direct-to-S3 client uploads with content-type constraints.
- **Multipart Uploads**:
  - `uploadMultipart` (`uploadStreamMultipart`) streaming uploader with automated $\ge 5\,\text{MB}$ chunking via `PartStreamChunker`.
  - Automatic failure recovery: sends `AbortMultipartUpload` on exceptions to eliminate orphaned storage costs.
  - Low-level multipart primitives: `createMultipartUpload`, `uploadPart`, `completeMultipartUpload`, and `abortMultipartUpload`.
- **Bucket Management**:
  - `createBucket`, `deleteBucket`, `bucketExists` (`headBucket`), and `listBuckets`.
- **Resilience & Diagnostics**:
  - Conservative exponential backoff with full jitter in `RetryPolicy` for transient 429, 5xx, and socket closures.
  - Typed exceptions: `S3Exception`, `S3AuthException`, `S3NotFoundException`, `S3ConnectionException`, `S3TimeoutException`, `S3UploadException`, `S3ConfigException`.
- **Tests & Quality Assurance**:
  - Comprehensive unit test suite covering SigV4 vectors, canonical formatting, retry backoff, XML parsers, stream chunkers, presigned URLs, and mock client operations.
  - Configurable live MinIO/S3 integration test harness with graceful skip when offline.
