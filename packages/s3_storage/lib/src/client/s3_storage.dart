import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:mime/mime.dart';

import '../auth/signer_credentials.dart';
import '../exceptions/s3_exception.dart';
import '../http/retry_policy.dart';
import '../http/s3_http_client.dart';
import '../http/s3_request.dart';
import '../models/list_objects_result.dart';
import '../models/multipart_upload.dart';
import '../models/put_object_options.dart';
import '../models/s3_bucket.dart';
import '../models/s3_client_config.dart';
import '../models/s3_object.dart';
import '../models/s3_object_meta.dart';
import '../multipart/multipart_uploader.dart';
import '../multipart/part_stream_chunker.dart';
import '../presigned/presigned_url_generator.dart';
import '../utils/s3_uri_builder.dart';
import '../utils/s3_xml_parser.dart';
import '../utils/safe_key_validator.dart';

/// Production-ready, framework-agnostic S3-compatible Object Storage Client.
///
/// Works with AWS S3, MinIO, Cloudflare R2, Backblaze B2, and other S3-compatible providers.
class S3Storage {
  /// The active client configuration.
  final S3ClientConfig config;

  /// Internal URI builder.
  final S3UriBuilder uriBuilder;

  /// Internal HTTP transport client.
  final S3HttpClient httpClient;

  /// Presigned URL generator.
  final PresignedUrlGenerator presigner;

  /// Creates an [S3Storage] client from direct parameter options or a pre-configured [config].
  factory S3Storage({
    S3ClientConfig? config,
    dynamic endpoint,
    String? accessKey,
    String? secretKey,
    String? sessionToken,
    String? region,
    String? bucket,
    bool? usePathStyle,
    bool? pathStyle,
    bool? forcePathStyle,
    bool allowHttp = false,
    Duration? connectionTimeout,
    Duration? requestTimeout,
    int? maxRetries,
    RetryPolicy? retryPolicy,
    http.Client? httpClient,
  }) {
    if (config != null) {
      if (httpClient != null) {
        return S3Storage.fromConfig(
          S3ClientConfig(
            endpoint: config.endpoint,
            credentials: config.credentials,
            region: config.region,
            defaultBucket: config.defaultBucket,
            usePathStyle: config.usePathStyle,
            allowHttp: config.allowHttp,
            connectionTimeout: config.connectionTimeout,
            requestTimeout: config.requestTimeout,
            maxRetries: config.maxRetries,
            retryPolicy: config.retryPolicy,
            httpClient: httpClient,
          ),
        );
      }
      return S3Storage.fromConfig(config);
    }

    if (endpoint == null || accessKey == null || secretKey == null) {
      throw const S3ConfigException(
        'Must provide either "config" or ("endpoint", "accessKey", and "secretKey").',
      );
    }

    final clientConfig = S3ClientConfig(
      endpoint: endpoint,
      credentials: SignerCredentials(
        accessKey: accessKey,
        secretKey: secretKey,
        sessionToken: sessionToken,
      ),
      region: region,
      defaultBucket: bucket,
      usePathStyle: usePathStyle ?? pathStyle ?? forcePathStyle,
      allowHttp: allowHttp,
      connectionTimeout: connectionTimeout,
      requestTimeout: requestTimeout,
      maxRetries: maxRetries,
      retryPolicy: retryPolicy,
      httpClient: httpClient,
    );

    return S3Storage.fromConfig(clientConfig);
  }

  /// Creates an [S3Storage] client from a pre-configured [S3ClientConfig].
  S3Storage.fromConfig(this.config)
      : uriBuilder = S3UriBuilder(
          endpoint: config.endpoint,
          usePathStyle: config.usePathStyle,
        ),
        httpClient = S3HttpClient(config),
        presigner = PresignedUrlGenerator(
          config: config,
          uriBuilder: S3UriBuilder(
            endpoint: config.endpoint,
            usePathStyle: config.usePathStyle,
          ),
        );

  /// Resolves the bucket name for an operation.
  String _resolveBucket(String? bucket) {
    final b = bucket ?? config.defaultBucket;
    if (b == null || b.trim().isEmpty) {
      throw const S3ConfigException(
        'Bucket name must be provided or configured in defaultBucket.',
      );
    }
    return SafeKeyValidator.validateBucketName(b);
  }

  // ===========================================================================
  // Object Operations
  // ===========================================================================

  /// Uploads an object to S3.
  ///
  /// [body] can be a [List<int>], [Uint8List], [String], [Stream<List<int>>], or [File].
  Future<S3ObjectMeta> putObject({
    String? bucket,
    required String key,
    required dynamic body,
    String? contentType,
    int? contentLength,
    PutObjectOptions? options,
  }) async {
    final cleanBucket = _resolveBucket(bucket);
    final cleanKey = SafeKeyValidator.normalizeKey(key);

    final resolvedContentType = contentType ??
        options?.contentType ??
        lookupMimeType(cleanKey) ??
        'application/octet-stream';

    final headers = options?.toHeaders() ?? <String, String>{};
    headers['content-type'] = resolvedContentType;

    S3Request request;

    if (body is List<int>) {
      headers['content-length'] = body.length.toString();
      final uri = uriBuilder.buildUri(bucket: cleanBucket, key: cleanKey);
      request = S3Request.bytes(
        method: 'PUT',
        uri: uri,
        headers: headers,
        bytes: body,
      );
    } else if (body is String) {
      final bytes = utf8.encode(body);
      headers['content-length'] = bytes.length.toString();
      final uri = uriBuilder.buildUri(bucket: cleanBucket, key: cleanKey);
      request = S3Request.bytes(
        method: 'PUT',
        uri: uri,
        headers: headers,
        bytes: bytes,
      );
    } else if (body is File) {
      final length = contentLength ?? await body.length();
      headers['content-length'] = length.toString();
      final uri = uriBuilder.buildUri(bucket: cleanBucket, key: cleanKey);
      request = S3Request.stream(
        method: 'PUT',
        uri: uri,
        headers: headers,
        stream: body.openRead(),
        contentLength: length,
      );
    } else if (body is Stream<List<int>>) {
      if (contentLength != null) {
        headers['content-length'] = contentLength.toString();
      }
      final uri = uriBuilder.buildUri(bucket: cleanBucket, key: cleanKey);
      request = S3Request.stream(
        method: 'PUT',
        uri: uri,
        headers: headers,
        stream: body,
        contentLength: contentLength,
      );
    } else {
      throw S3ConfigException(
        'Unsupported body type: ${body.runtimeType}. Supported: List<int>, String, File, Stream<List<int>>.',
      );
    }

    final response = await httpClient.send(
      request,
      bucket: cleanBucket,
      key: cleanKey,
    );

    // Consume response stream
    await response.readAsBytes();

    return S3ObjectMeta.fromHeaders(cleanKey, response.headers);
  }

  /// Convenience helper to upload a byte list or buffer.
  Future<S3ObjectMeta> putObjectBytes({
    String? bucket,
    required String key,
    required List<int> bytes,
    String? contentType,
    PutObjectOptions? options,
  }) =>
      putObject(
        bucket: bucket,
        key: key,
        body: bytes,
        contentType: contentType,
        options: options,
      );

  /// Downloads an object from S3 as a streaming [S3Object].
  ///
  /// Does NOT load the object into memory; memory usage is constant regardless
  /// of file size.
  Future<S3Object> getObject({
    String? bucket,
    required String key,
    String? range,
  }) async {
    final cleanBucket = _resolveBucket(bucket);
    final cleanKey = SafeKeyValidator.normalizeKey(key);

    final headers = <String, String>{};
    if (range != null && range.isNotEmpty) {
      headers['range'] = range;
    }

    final uri = uriBuilder.buildUri(bucket: cleanBucket, key: cleanKey);
    final request = S3Request.empty(method: 'GET', uri: uri, headers: headers);

    final response = await httpClient.send(
      request,
      bucket: cleanBucket,
      key: cleanKey,
    );

    final meta = S3ObjectMeta.fromHeaders(cleanKey, response.headers);

    return S3Object(
      metadata: meta,
      contentStream: response.stream,
    );
  }

  /// Retrieves metadata for an object without downloading its content.
  Future<S3ObjectMeta> headObject({
    String? bucket,
    required String key,
  }) async {
    final cleanBucket = _resolveBucket(bucket);
    final cleanKey = SafeKeyValidator.normalizeKey(key);

    final uri = uriBuilder.buildUri(bucket: cleanBucket, key: cleanKey);
    final request = S3Request.empty(method: 'HEAD', uri: uri);

    final response = await httpClient.send(
      request,
      bucket: cleanBucket,
      key: cleanKey,
    );

    await response.readAsBytes();
    return S3ObjectMeta.fromHeaders(cleanKey, response.headers);
  }

  /// Checks if an object exists in the bucket.
  Future<bool> exists({
    String? bucket,
    required String key,
  }) async {
    try {
      await headObject(bucket: bucket, key: key);
      return true;
    } on S3NotFoundException {
      return false;
    } catch (_) {
      rethrow;
    }
  }

  /// Deletes a single object from S3.
  Future<void> deleteObject({
    String? bucket,
    required String key,
  }) async {
    final cleanBucket = _resolveBucket(bucket);
    final cleanKey = SafeKeyValidator.normalizeKey(key);

    final uri = uriBuilder.buildUri(bucket: cleanBucket, key: cleanKey);
    final request = S3Request.empty(method: 'DELETE', uri: uri);

    final response = await httpClient.send(
      request,
      bucket: cleanBucket,
      key: cleanKey,
    );

    await response.readAsBytes();
  }

  /// Deletes multiple objects in a single batch request.
  Future<void> deleteObjects({
    String? bucket,
    required List<String> keys,
    bool quiet = true,
  }) async {
    if (keys.isEmpty) return;

    final cleanBucket = _resolveBucket(bucket);
    final cleanKeys = keys.map(SafeKeyValidator.normalizeKey).toList();

    final xmlPayload =
        S3XmlParser.buildDeleteObjectsXml(cleanKeys, quiet: quiet);
    final bytes = utf8.encode(xmlPayload);

    final uri = uriBuilder.buildUri(
      bucket: cleanBucket,
      queryParameters: {'delete': ''},
    );

    final headers = {
      'content-type': 'application/xml',
      'content-length': bytes.length.toString(),
    };

    final request = S3Request.bytes(
      method: 'POST',
      uri: uri,
      headers: headers,
      bytes: bytes,
    );

    final response = await httpClient.send(request, bucket: cleanBucket);
    await response.readAsBytes();
  }

  /// Copies an object from a source location to a destination location.
  Future<S3ObjectMeta> copyObject({
    required String sourceBucket,
    required String sourceKey,
    String? destinationBucket,
    required String destinationKey,
    PutObjectOptions? options,
  }) async {
    final cleanDestBucket = _resolveBucket(destinationBucket);
    final cleanDestKey = SafeKeyValidator.normalizeKey(destinationKey);
    final cleanSourceBucket = SafeKeyValidator.validateBucketName(sourceBucket);
    final cleanSourceKey = SafeKeyValidator.normalizeKey(sourceKey);

    final copySource = '/$cleanSourceBucket/$cleanSourceKey';
    final headers = options?.toHeaders() ?? <String, String>{};
    headers['x-amz-copy-source'] = copySource;
    headers['content-length'] = '0';

    final uri = uriBuilder.buildUri(bucket: cleanDestBucket, key: cleanDestKey);
    final request = S3Request.empty(
      method: 'PUT',
      uri: uri,
      headers: headers,
    );

    final response = await httpClient.send(
      request,
      bucket: cleanDestBucket,
      key: cleanDestKey,
    );

    await response.readAsBytes();
    return S3ObjectMeta.fromHeaders(cleanDestKey, response.headers);
  }

  /// Lists objects in the bucket using S3 `ListObjectsV2`.
  Future<ListObjectsResult> listObjects({
    String? bucket,
    String? prefix,
    String? delimiter,
    String? continuationToken,
    int? maxKeys,
  }) async {
    final cleanBucket = _resolveBucket(bucket);

    final queryParams = <String, dynamic>{
      'list-type': '2',
      if (prefix != null && prefix.isNotEmpty) 'prefix': prefix,
      if (delimiter != null && delimiter.isNotEmpty) 'delimiter': delimiter,
      if (continuationToken != null && continuationToken.isNotEmpty)
        'continuation-token': continuationToken,
      if (maxKeys != null && maxKeys > 0) 'max-keys': maxKeys.toString(),
    };

    final uri = uriBuilder.buildUri(
      bucket: cleanBucket,
      queryParameters: queryParams,
    );

    final request = S3Request.empty(method: 'GET', uri: uri);
    final response = await httpClient.send(request, bucket: cleanBucket);

    final xmlString = await response.readAsString();
    return ListObjectsResult.fromXml(xmlString);
  }

  /// Alias for [listObjects].
  Future<ListObjectsResult> listObjectsV2({
    String? bucket,
    String? prefix,
    String? delimiter,
    String? continuationToken,
    int? maxKeys,
  }) =>
      listObjects(
        bucket: bucket,
        prefix: prefix,
        delimiter: delimiter,
        continuationToken: continuationToken,
        maxKeys: maxKeys,
      );

  // ===========================================================================
  // Presigned URLs
  // ===========================================================================

  /// Generates a secure SigV4 presigned URL for downloading an object via GET.
  Uri presignedGetUrl({
    String? bucket,
    required String key,
    Duration expiresIn = const Duration(minutes: 15),
    Map<String, dynamic>? queryParameters,
    DateTime? dateTime,
  }) {
    final cleanBucket = _resolveBucket(bucket);
    return presigner.presignedGetUrl(
      bucket: cleanBucket,
      key: key,
      expiresIn: expiresIn,
      queryParameters: queryParameters,
      dateTime: dateTime,
    );
  }

  /// Generates a secure SigV4 presigned URL for direct client-side uploads via PUT.
  Uri presignedPutUrl({
    String? bucket,
    required String key,
    Duration expiresIn = const Duration(minutes: 15),
    String? contentType,
    Map<String, String>? headers,
    Map<String, dynamic>? queryParameters,
    DateTime? dateTime,
  }) {
    final cleanBucket = _resolveBucket(bucket);
    return presigner.presignedPutUrl(
      bucket: cleanBucket,
      key: key,
      expiresIn: expiresIn,
      contentType: contentType,
      headers: headers,
      queryParameters: queryParameters,
      dateTime: dateTime,
    );
  }

  /// Alias for [presignedGetUrl].
  Uri presignGetObject({
    String? bucket,
    required String key,
    Duration expiresIn = const Duration(minutes: 15),
    Map<String, dynamic>? queryParameters,
    DateTime? dateTime,
  }) =>
      presignedGetUrl(
        bucket: bucket,
        key: key,
        expiresIn: expiresIn,
        queryParameters: queryParameters,
        dateTime: dateTime,
      );

  /// Alias for [presignedPutUrl].
  Uri presignPutObject({
    String? bucket,
    required String key,
    Duration expiresIn = const Duration(minutes: 15),
    String? contentType,
    Map<String, String>? headers,
    Map<String, dynamic>? queryParameters,
    DateTime? dateTime,
  }) =>
      presignedPutUrl(
        bucket: bucket,
        key: key,
        expiresIn: expiresIn,
        contentType: contentType,
        headers: headers,
        queryParameters: queryParameters,
        dateTime: dateTime,
      );

  // ===========================================================================
  // Multipart Upload Primitives
  // ===========================================================================

  /// Initiates a multipart upload, returning an [uploadId].
  Future<MultipartUploadInit> createMultipartUpload({
    String? bucket,
    required String key,
    PutObjectOptions? options,
  }) async {
    final cleanBucket = _resolveBucket(bucket);
    final cleanKey = SafeKeyValidator.normalizeKey(key);

    final uri = uriBuilder.buildUri(
      bucket: cleanBucket,
      key: cleanKey,
      queryParameters: {'uploads': ''},
    );

    final headers = options?.toHeaders() ?? <String, String>{};
    if (!headers.containsKey('content-type')) {
      headers['content-type'] =
          lookupMimeType(cleanKey) ?? 'application/octet-stream';
    }

    final request = S3Request.empty(method: 'POST', uri: uri, headers: headers);
    final response = await httpClient.send(
      request,
      bucket: cleanBucket,
      key: cleanKey,
    );

    final xmlString = await response.readAsString();
    return MultipartUploadInit.fromXml(xmlString);
  }

  /// Uploads a single part in an initiated multipart upload.
  Future<UploadPartResult> uploadPart({
    String? bucket,
    required String key,
    required String uploadId,
    required int partNumber,
    dynamic body,
    List<int>? bytes,
    int? contentLength,
  }) async {
    if (partNumber < 1 || partNumber > 10000) {
      throw S3ConfigException(
        'Multipart partNumber must be between 1 and 10000, got $partNumber.',
      );
    }
    final cleanBucket = _resolveBucket(bucket);
    final cleanKey = SafeKeyValidator.normalizeKey(key);

    final uri = uriBuilder.buildUri(
      bucket: cleanBucket,
      key: cleanKey,
      queryParameters: {
        'partNumber': partNumber.toString(),
        'uploadId': uploadId,
      },
    );

    final headers = <String, String>{
      'content-type': 'application/octet-stream',
    };

    S3Request request;
    final payloadBytes = bytes ?? (body is List<int> ? body : null);

    if (payloadBytes != null) {
      headers['content-length'] = payloadBytes.length.toString();
      request = S3Request.bytes(
        method: 'PUT',
        uri: uri,
        headers: headers,
        bytes: payloadBytes,
      );
    } else if (body is Stream<List<int>>) {
      if (contentLength != null) {
        headers['content-length'] = contentLength.toString();
      }
      request = S3Request.stream(
        method: 'PUT',
        uri: uri,
        headers: headers,
        stream: body,
        contentLength: contentLength,
      );
    } else {
      throw const S3ConfigException(
        'uploadPart requires either bytes or a Stream<List<int>> body.',
      );
    }

    final response = await httpClient.send(
      request,
      bucket: cleanBucket,
      key: cleanKey,
    );

    await response.readAsBytes();

    final etag = response.eTag;
    if (etag == null || etag.isEmpty) {
      throw S3UploadException(
        message: 'S3 did not return an ETag header for uploaded part.',
        bucket: cleanBucket,
        key: cleanKey,
        uploadId: uploadId,
        partNumber: partNumber,
      );
    }

    return UploadPartResult(
      partNumber: partNumber,
      eTag: etag,
      size: payloadBytes?.length ?? contentLength,
    );
  }

  /// Completes an initiated multipart upload after all parts are uploaded.
  Future<CompletedMultipartUpload> completeMultipartUpload({
    String? bucket,
    required String key,
    required String uploadId,
    required List<dynamic> parts,
  }) async {
    final cleanBucket = _resolveBucket(bucket);
    final cleanKey = SafeKeyValidator.normalizeKey(key);

    final normalizedParts = parts.map((p) {
      if (p is CompletedPart) {
        return (partNumber: p.partNumber, eTag: p.eTag);
      } else if (p is UploadPartResult) {
        return (partNumber: p.partNumber, eTag: p.eTag);
      } else if (p is ({int partNumber, String eTag})) {
        return p;
      } else {
        return (
          partNumber: (p as dynamic).partNumber as int,
          eTag: (p as dynamic).eTag as String,
        );
      }
    }).toList();

    final xmlPayload =
        S3XmlParser.buildCompleteMultipartUploadXml(normalizedParts);
    final bytes = utf8.encode(xmlPayload);

    final uri = uriBuilder.buildUri(
      bucket: cleanBucket,
      key: cleanKey,
      queryParameters: {'uploadId': uploadId},
    );

    final headers = {
      'content-type': 'application/xml',
      'content-length': bytes.length.toString(),
    };

    final request = S3Request.bytes(
      method: 'POST',
      uri: uri,
      headers: headers,
      bytes: bytes,
    );

    final response = await httpClient.send(
      request,
      bucket: cleanBucket,
      key: cleanKey,
    );

    final xmlString = await response.readAsString();
    return CompletedMultipartUpload.fromXml(xmlString);
  }

  /// Aborts an active multipart upload to free up allocated storage.
  Future<void> abortMultipartUpload({
    String? bucket,
    required String key,
    required String uploadId,
  }) async {
    final cleanBucket = _resolveBucket(bucket);
    final cleanKey = SafeKeyValidator.normalizeKey(key);

    final uri = uriBuilder.buildUri(
      bucket: cleanBucket,
      key: cleanKey,
      queryParameters: {'uploadId': uploadId},
    );

    final request = S3Request.empty(method: 'DELETE', uri: uri);
    final response = await httpClient.send(
      request,
      bucket: cleanBucket,
      key: cleanKey,
    );

    await response.readAsBytes();
  }

  /// High-level streaming multipart uploader.
  ///
  /// Streams binary data in memory-safe chunks (minimum 5 MB) without buffering
  /// the full file into memory. Automatically aborts on failure.
  Future<CompletedMultipartUpload> uploadMultipart({
    String? bucket,
    required String key,
    required Stream<List<int>> contentStream,
    int partSize = PartStreamChunker.defaultMinPartSize,
    PutObjectOptions? options,
  }) {
    final cleanBucket = _resolveBucket(bucket);
    final uploader = MultipartUploader(storage: this, partSize: partSize);
    return uploader.upload(
      bucket: cleanBucket,
      key: key,
      contentStream: contentStream,
      options: options,
    );
  }

  /// Alias for [uploadMultipart].
  Future<CompletedMultipartUpload> uploadStreamMultipart({
    String? bucket,
    required String key,
    required Stream<List<int>> stream,
    int minPartSize = PartStreamChunker.defaultMinPartSize,
    PutObjectOptions? options,
  }) =>
      uploadMultipart(
        bucket: bucket,
        key: key,
        contentStream: stream,
        partSize: minPartSize,
        options: options,
      );

  // ===========================================================================
  // Bucket Operations
  // ===========================================================================

  /// Creates a new bucket.
  Future<void> createBucket({
    String? bucket,
    String? acl,
  }) async {
    final cleanBucket = _resolveBucket(bucket);
    final uri = uriBuilder.buildUri(bucket: cleanBucket);

    final headers = <String, String>{
      'content-length': '0',
      if (acl != null) 'x-amz-acl': acl,
    };

    final request = S3Request.empty(method: 'PUT', uri: uri, headers: headers);
    final response = await httpClient.send(request, bucket: cleanBucket);
    await response.readAsBytes();
  }

  /// Checks if a bucket exists and you have permission to access it.
  Future<bool> headBucket({String? bucket}) async {
    final cleanBucket = _resolveBucket(bucket);
    final uri = uriBuilder.buildUri(bucket: cleanBucket);
    final request = S3Request.empty(method: 'HEAD', uri: uri);

    try {
      final response = await httpClient.send(request, bucket: cleanBucket);
      await response.readAsBytes();
      return response.isSuccessful;
    } on S3NotFoundException {
      return false;
    } catch (_) {
      rethrow;
    }
  }

  /// Alias for [headBucket]. Checks if a bucket exists and you have permission to access it.
  Future<bool> bucketExists({String? bucket}) => headBucket(bucket: bucket);

  /// Deletes an empty bucket.
  Future<void> deleteBucket({String? bucket}) async {
    final cleanBucket = _resolveBucket(bucket);
    final uri = uriBuilder.buildUri(bucket: cleanBucket);
    final request = S3Request.empty(method: 'DELETE', uri: uri);
    final response = await httpClient.send(request, bucket: cleanBucket);
    await response.readAsBytes();
  }

  /// Lists all buckets owned by the authenticated sender.
  Future<List<S3Bucket>> listBuckets() async {
    final uri = uriBuilder.buildUri();
    final request = S3Request.empty(method: 'GET', uri: uri);
    final response = await httpClient.send(request);
    final xmlString = await response.readAsString();
    return S3Bucket.listFromXml(xmlString);
  }

  /// Closes internal HTTP resources.
  void close() {
    httpClient.close();
  }
}
