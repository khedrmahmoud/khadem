import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

/// Encapsulates an HTTP response returned by an S3 service.
class S3Response {
  /// HTTP status code.
  final int statusCode;

  /// Response headers.
  final Map<String, String> headers;

  /// Streaming body chunks.
  final Stream<List<int>> stream;

  /// Content-Length in bytes if provided.
  final int? contentLength;

  const S3Response({
    required this.statusCode,
    required this.headers,
    required this.stream,
    this.contentLength,
  });

  /// True if HTTP status code indicates success (2xx).
  bool get isSuccessful => statusCode >= 200 && statusCode < 300;

  /// S3 Request ID (`x-amz-request-id`).
  String? get requestId =>
      headers['x-amz-request-id'] ?? headers['x-amz-requestid'];

  /// S3 Host ID (`x-amz-id-2`).
  String? get hostId => headers['x-amz-id-2'];

  /// Entity Tag (`etag`).
  String? get eTag {
    var raw = headers['etag'] ?? headers['ETag'];
    if (raw != null && raw.startsWith('"') && raw.endsWith('"')) {
      raw = raw.substring(1, raw.length - 1);
    }
    return raw;
  }

  /// Consumes the entire response stream into a [Uint8List].
  Future<Uint8List> readAsBytes() async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  /// Consumes the entire response stream and decodes it as a UTF-8 string.
  Future<String> readAsString({Encoding encoding = utf8}) async {
    final bytes = await readAsBytes();
    return encoding.decode(bytes);
  }

  @override
  String toString() =>
      'S3Response(status: $statusCode, length: $contentLength, requestId: $requestId)';
}
