/// Base exception class for all S3 storage errors.
class S3Exception implements Exception {
  /// S3 error code (e.g. NoSuchKey, NoSuchBucket, SignatureDoesNotMatch, etc.)
  final String code;

  /// Human-readable error message.
  final String message;

  /// HTTP status code if error was returned by an HTTP response.
  final int? statusCode;

  /// Unique S3 request ID (from x-amz-request-id header or XML body).
  final String? requestId;

  /// S3 host ID (from x-amz-id-2 header or XML body).
  final String? hostId;

  /// The raw XML response body, if available.
  final String? rawXml;

  /// Associated object key, if applicable.
  final String? key;

  /// Associated bucket name, if applicable.
  final String? bucket;

  const S3Exception({
    required this.message,
    this.code = 'UnknownError',
    this.statusCode,
    this.requestId,
    this.hostId,
    this.rawXml,
    this.key,
    this.bucket,
  });

  @override
  String toString() {
    final buffer = StringBuffer('S3Exception: [$code] $message');
    if (statusCode != null) buffer.write(' (HTTP $statusCode)');
    if (bucket != null) buffer.write(' [Bucket: $bucket]');
    if (key != null) buffer.write(' [Key: $key]');
    if (requestId != null) buffer.write(' [RequestId: $requestId]');
    return buffer.toString();
  }
}

/// Thrown when authentication or signature verification fails (HTTP 403 / SignatureDoesNotMatch / InvalidAccessKeyId).
class S3AuthException extends S3Exception {
  const S3AuthException({
    required super.message,
    super.code = 'AccessDenied',
    super.statusCode = 403,
    super.requestId,
    super.hostId,
    super.rawXml,
    super.key,
    super.bucket,
  });
}

/// Thrown when a bucket or object is not found (HTTP 404 / NoSuchKey / NoSuchBucket).
class S3NotFoundException extends S3Exception {
  const S3NotFoundException({
    required super.message,
    super.code = 'NoSuchKey',
    super.statusCode = 404,
    super.requestId,
    super.hostId,
    super.rawXml,
    super.key,
    super.bucket,
  });
}

/// Thrown when network connection, DNS resolution, or TLS handshake fails.
class S3ConnectionException extends S3Exception {
  final Object? originalError;

  const S3ConnectionException({
    required super.message,
    super.code = 'ConnectionFailed',
    this.originalError,
    super.key,
    super.bucket,
  });

  @override
  String toString() {
    if (originalError != null) {
      return '${super.toString()} Cause: $originalError';
    }
    return super.toString();
  }
}

/// Thrown when an S3 operation or stream transfer times out.
class S3TimeoutException extends S3Exception {
  final Duration timeout;

  const S3TimeoutException({
    required super.message,
    required this.timeout,
    super.code = 'RequestTimeout',
    super.key,
    super.bucket,
  });

  @override
  String toString() => '${super.toString()} (Exceeded ${timeout.inSeconds}s)';
}

/// Thrown when a single-part or multipart upload fails.
class S3UploadException extends S3Exception {
  final int? partNumber;
  final String? uploadId;

  const S3UploadException({
    required super.message,
    super.code = 'UploadFailed',
    super.statusCode,
    super.requestId,
    super.hostId,
    super.rawXml,
    super.key,
    super.bucket,
    this.partNumber,
    this.uploadId,
  });

  @override
  String toString() {
    final buffer = StringBuffer(super.toString());
    if (uploadId != null) buffer.write(' [UploadId: $uploadId]');
    if (partNumber != null) buffer.write(' [Part: $partNumber]');
    return buffer.toString();
  }
}

/// Thrown when configuration parameters are invalid (e.g. invalid endpoint, missing credentials, bad key).
class S3ConfigException extends S3Exception {
  const S3ConfigException(String message)
      : super(message: message, code: 'InvalidConfiguration');
}
