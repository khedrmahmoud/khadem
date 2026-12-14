import 'dart:convert';
import 'package:crypto/crypto.dart';

/// Utilities for creating AWS Signature Version 4 Canonical Requests and RFC 3986 encoding.
class CanonicalRequest {
  /// Hex-encoded SHA-256 hash of an empty byte array.
  static const String emptyPayloadHash =
      'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855';

  /// Literal identifier used for streaming requests where payload hash is unsigned.
  static const String unsignedPayload = 'UNSIGNED-PAYLOAD';

  /// Performs strict RFC 3986 URI encoding.
  ///
  /// Only unreserved characters (`A-Z`, `a-z`, `0-9`, `-`, `_`, `.`, `~`)
  /// remain unencoded. All other characters are percent-encoded with uppercase hex.
  /// If [encodeSlash] is `false`, the forward slash `/` is preserved.
  static String rfc3986Encode(String input, {bool encodeSlash = true}) {
    final buffer = StringBuffer();
    final bytes = utf8.encode(input);

    for (final byte in bytes) {
      if ((byte >= 0x41 && byte <= 0x5A) || // A-Z
          (byte >= 0x61 && byte <= 0x7A) || // a-z
          (byte >= 0x30 && byte <= 0x39) || // 0-9
          byte == 0x2D || // -
          byte == 0x2E || // .
          byte == 0x5F || // _
          byte == 0x7E) {
        // ~
        buffer.writeCharCode(byte);
      } else if (byte == 0x2F && !encodeSlash) {
        buffer.writeCharCode(0x2F); // /
      } else {
        buffer.write('%');
        buffer.write(byte.toRadixString(16).toUpperCase().padLeft(2, '0'));
      }
    }

    return buffer.toString();
  }

  /// Builds the Canonical URI path.
  ///
  /// Encodes each path segment per RFC 3986 (preserving slashes).
  /// Ensures the path starts with a leading `/`.
  static String buildCanonicalUri(String path) {
    if (path.isEmpty || path == '/') {
      return '/';
    }

    final segments = path.split('/');
    final encodedSegments = segments.map(rfc3986Encode);
    var encoded = encodedSegments.join('/');

    if (!encoded.startsWith('/')) {
      encoded = '/$encoded';
    }

    return encoded;
  }

  /// Builds the Canonical URI path from an already-normalized [Uri.path].
  ///
  /// Decodes one layer of percent-encoding produced by Dart's [Uri] before
  /// applying strict RFC 3986 encoding so spaces or special characters in S3
  /// object keys are encoded once rather than double-encoded (`%2520`).
  static String buildCanonicalUriFromUriPath(String uriPath) {
    if (uriPath.isEmpty || uriPath == '/') {
      return '/';
    }

    final segments = uriPath.split('/');
    final encodedSegments = segments.map((segment) {
      if (segment.isEmpty) {
        return '';
      }
      String decoded;
      try {
        decoded = Uri.decodeComponent(segment);
      } on ArgumentError {
        decoded = segment;
      }
      return rfc3986Encode(decoded);
    });

    var encoded = encodedSegments.join('/');
    if (!encoded.startsWith('/')) {
      encoded = '/$encoded';
    }
    return encoded;
  }

  /// Builds the Canonical Query String according to AWS SigV4 rules.
  ///
  /// Parameters are sorted strictly by character code (ASCII byte order).
  /// Both parameter names and values are RFC 3986 encoded (`encodeSlash: true`).
  /// Multiple values for the same parameter are supported and sorted.
  static String buildCanonicalQueryString(Map<String, dynamic> queryParams) {
    if (queryParams.isEmpty) {
      return '';
    }

    final entries = <MapEntry<String, String>>[];

    for (final entry in queryParams.entries) {
      final key = entry.key;
      final val = entry.value;

      if (val is Iterable) {
        for (final v in val) {
          entries.add(MapEntry(key, v?.toString() ?? ''));
        }
      } else {
        entries.add(MapEntry(key, val?.toString() ?? ''));
      }
    }

    // Sort entries strictly by ASCII byte order of encoded keys, then encoded values
    final encodedList = entries.map((e) {
      return MapEntry(
        rfc3986Encode(e.key),
        rfc3986Encode(e.value),
      );
    }).toList();

    encodedList.sort((a, b) {
      final keyComp = a.key.compareTo(b.key);
      if (keyComp != 0) return keyComp;
      return a.value.compareTo(b.value);
    });

    return encodedList.map((e) => '${e.key}=${e.value}').join('&');
  }

  /// Builds canonical headers and the signed headers string.
  ///
  /// Header names are converted to lowercase, sorted alphabetically,
  /// leading/trailing whitespaces are stripped, and internal contiguous whitespace
  /// is collapsed to a single space.
  ///
  /// Returns a record of `(canonicalHeaders, signedHeaders)`.
  static ({String canonicalHeaders, String signedHeaders})
      buildCanonicalHeaders(
    Map<String, String> headers,
  ) {
    if (headers.isEmpty) {
      return (canonicalHeaders: '', signedHeaders: '');
    }

    // Normalize: lowercase key, collapse whitespace in value
    final normalized = <String, String>{};

    for (final entry in headers.entries) {
      final key = entry.key.trim().toLowerCase();
      if (key.isEmpty) continue;

      // Collapse sequential whitespace in value to a single space
      final val = entry.value.trim().replaceAll(RegExp(r'\s+'), ' ');
      normalized[key] = val;
    }

    // Sort keys alphabetically by ASCII code
    final sortedKeys = normalized.keys.toList()..sort();

    final buffer = StringBuffer();
    for (final key in sortedKeys) {
      buffer.write('$key:${normalized[key]}\n');
    }

    final signedHeaders = sortedKeys.join(';');
    return (
      canonicalHeaders: buffer.toString(),
      signedHeaders: signedHeaders,
    );
  }

  /// Calculates SHA-256 hash of [payloadBytes] as lower-case hex string.
  static String hashPayload(List<int> payloadBytes) {
    if (payloadBytes.isEmpty) {
      return emptyPayloadHash;
    }
    return sha256.convert(payloadBytes).toString();
  }

  /// Constructs the complete Canonical Request text representation.
  static String build({
    required String httpMethod,
    required String canonicalUri,
    required String canonicalQueryString,
    required String canonicalHeaders,
    required String signedHeaders,
    required String hashedPayload,
  }) {
    return '$httpMethod\n'
        '$canonicalUri\n'
        '$canonicalQueryString\n'
        '$canonicalHeaders\n'
        '$signedHeaders\n'
        '$hashedPayload';
  }
}
