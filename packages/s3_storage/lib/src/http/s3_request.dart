import 'dart:async';
import '../auth/canonical_request.dart';

/// Represents an HTTP request to be signed and sent to an S3-compatible service.
class S3Request {
  /// HTTP method (e.g. GET, PUT, POST, DELETE, HEAD).
  final String method;

  /// Target request URI.
  final Uri uri;

  /// Request headers.
  final Map<String, String> headers;

  /// In-memory body bytes (null if using [bodyStream]).
  final List<int>? bodyBytes;

  /// Streaming body (null if using [bodyBytes] or empty).
  final Stream<List<int>>? bodyStream;

  /// Exact content length in bytes if known.
  final int? contentLength;

  /// Payload hash for SigV4 (e.g. SHA-256 or UNSIGNED-PAYLOAD).
  final String payloadHash;

  S3Request({
    required this.method,
    required this.uri,
    Map<String, String>? headers,
    this.bodyBytes,
    this.bodyStream,
    this.contentLength,
    String? payloadHash,
  })  : headers = headers != null ? Map<String, String>.from(headers) : {},
        payloadHash = payloadHash ??
            (bodyBytes != null
                ? CanonicalRequest.hashPayload(bodyBytes)
                : (bodyStream != null
                    ? CanonicalRequest.unsignedPayload
                    : CanonicalRequest.emptyPayloadHash));

  /// Creates a simple byte-based request.
  factory S3Request.bytes({
    required String method,
    required Uri uri,
    Map<String, String>? headers,
    required List<int> bytes,
  }) {
    return S3Request(
      method: method,
      uri: uri,
      headers: headers,
      bodyBytes: bytes,
      contentLength: bytes.length,
      payloadHash: CanonicalRequest.hashPayload(bytes),
    );
  }

  /// Creates a streaming request.
  factory S3Request.stream({
    required String method,
    required Uri uri,
    Map<String, String>? headers,
    required Stream<List<int>> stream,
    int? contentLength,
  }) {
    return S3Request(
      method: method,
      uri: uri,
      headers: headers,
      bodyStream: stream,
      contentLength: contentLength,
      payloadHash: CanonicalRequest.unsignedPayload,
    );
  }

  /// Creates an empty body request (e.g. GET, DELETE, HEAD).
  factory S3Request.empty({
    required String method,
    required Uri uri,
    Map<String, String>? headers,
  }) {
    return S3Request(
      method: method,
      uri: uri,
      headers: headers,
      bodyBytes: const [],
      contentLength: 0,
      payloadHash: CanonicalRequest.emptyPayloadHash,
    );
  }
}
