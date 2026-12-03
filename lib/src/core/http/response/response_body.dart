import 'dart:convert';
import 'dart:io';

import 'package:mime/mime.dart';

import 'response_headers.dart';

/// Compression algorithms supported by Khadem HTTP responses.
enum ResponseCompressionCodec {
  /// HTTP `gzip` compression encoding.
  gzip('gzip'),

  /// HTTP `deflate` (`zlib`) compression encoding.
  deflate('deflate');

  /// Standard HTTP `Content-Encoding` token.
  final String encodingName;

  const ResponseCompressionCodec(this.encodingName);

  /// Compresses an in-memory payload synchronously.
  List<int> encodeBytes(List<int> bytes) {
    switch (this) {
      case ResponseCompressionCodec.gzip:
        return _ioGzipCodec.encode(bytes);
      case ResponseCompressionCodec.deflate:
        return zlib.encode(bytes);
    }
  }

  /// Streaming byte converter used for compressed streamed responses.
  Converter<List<int>, List<int>> get streamEncoder {
    switch (this) {
      case ResponseCompressionCodec.gzip:
        return _ioGzipCodec.encoder;
      case ResponseCompressionCodec.deflate:
        return zlib.encoder;
    }
  }
}

const GZipCodec _ioGzipCodec = gzip;

class _CompressionConfig {
  final ResponseCompressionCodec codec;
  final int minLength;
  final bool compressStreams;
  final Set<String> compressibleTypes;

  const _CompressionConfig({
    required this.codec,
    required this.minLength,
    required this.compressStreams,
    required this.compressibleTypes,
  });
}

/// Handles HTTP response body content with support for various formats.
///
/// This class provides methods for sending different types of content including
/// text, JSON, files, streams, and binary data.
class ResponseBody {
  static const Set<String> defaultCompressibleTypes = <String>{
    'application/json',
    'application/problem+json',
    'application/javascript',
    'application/ecmascript',
    'application/xml',
    'application/xhtml+xml',
    'application/rss+xml',
    'application/atom+xml',
    'image/svg+xml',
  };

  final HttpResponse _response;
  final ResponseHeaders _headers;
  bool _sent = false;
  bool _legacyCompression = false;
  _CompressionConfig? _compressionConfig;

  ResponseBody(this._response, this._headers);

  /// Whether the response body has already been sent.
  bool get sent => _sent;

  /// Whether response compression is configured on this response.
  bool get isCompressionEnabled =>
      _legacyCompression || _compressionConfig != null;

  /// Enables unconditional Gzip response compression (backward-compatible helper).
  void enableCompression() {
    _legacyCompression = true;
    _compressionConfig = const _CompressionConfig(
      codec: ResponseCompressionCodec.gzip,
      minLength: 0,
      compressStreams: true,
      compressibleTypes: defaultCompressibleTypes,
    );
    _headers.setHeader('Content-Encoding', 'gzip');
  }

  /// Configures content-negotiated response compression with size & MIME thresholds.
  void configureCompression({
    ResponseCompressionCodec codec = ResponseCompressionCodec.gzip,
    int minLength = 1024,
    bool compressStreams = true,
    Set<String>? compressibleTypes,
  }) {
    _compressionConfig = _CompressionConfig(
      codec: codec,
      minLength: minLength < 0 ? 0 : minLength,
      compressStreams: compressStreams,
      compressibleTypes: compressibleTypes ?? defaultCompressibleTypes,
    );
  }

  /// Sends a plain text response.
  void sendText(String text) {
    if (_sent) return;

    _headers.setContentType(ContentType('text', 'plain', charset: 'utf-8'));
    _writeEncodedPayload(_safeUtf8Encode(text), mimeType: 'text/plain');
    _closeResponse();
  }

  /// Sends an HTML response.
  void sendHtml(String html) {
    if (_sent) return;

    _headers.setContentType(ContentType('text', 'html', charset: 'utf-8'));
    _writeEncodedPayload(_safeUtf8Encode(html), mimeType: 'text/html');
    _closeResponse();
  }

  /// Sends a JSON response.
  void sendJson(dynamic data, {String? contentType}) {
    if (_sent) return;

    final resolvedType = contentType ?? 'application/json; charset=utf-8';
    _headers.setContentTypeString(resolvedType);
    final jsonString = data is String
        ? data
        : JsonEncoder(_defaultToEncodable).convert(data);
    _writeEncodedPayload(_safeUtf8Encode(jsonString), mimeType: resolvedType);
    _closeResponse();
  }

  /// Sends a JSON response with pretty printing.
  void sendJsonPretty(dynamic data, {int indent = 2}) {
    if (_sent) return;

    _headers.setContentTypeString('application/json; charset=utf-8');
    final encoder = JsonEncoder.withIndent(' ' * indent, _defaultToEncodable);
    final jsonString = encoder.convert(data);
    _writeEncodedPayload(
      _safeUtf8Encode(jsonString),
      mimeType: 'application/json',
    );
    _closeResponse();
  }

  /// Sends binary data.
  void sendBytes(
    List<int> bytes, {
    String contentType = 'application/octet-stream',
  }) {
    if (_sent) return;

    _headers.setContentTypeString(contentType);
    _writeEncodedPayload(bytes, mimeType: contentType);
    _closeResponse();
  }

  /// Sends a file response with proper MIME type detection and Range support.
  Future<void> sendFile(
    File file, {
    String? contentType,
    String? rangeHeader,
  }) async {
    if (_sent) return;

    final mimeType =
        contentType ?? lookupMimeType(file.path) ?? 'application/octet-stream';
    _headers.setContentTypeString(mimeType);

    final length = await file.length();

    // Handle Range Request
    if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
      final ranges = rangeHeader.substring(6).split('-');
      if (ranges.length == 2) {
        final start = int.tryParse(ranges[0]) ?? 0;
        final end = int.tryParse(ranges[1]) ?? length - 1;

        if (start >= 0 && end < length && start <= end) {
          final contentLength = end - start + 1;

          _response.statusCode = HttpStatus.partialContent;
          _headers.setHeader('Content-Range', 'bytes $start-$end/$length');
          _headers.setContentLength(contentLength);
          _headers.setHeader('Accept-Ranges', 'bytes');

          await _response.addStream(file.openRead(start, end + 1));
          _closeResponse();
          return;
        }
      }
    }

    // Standard file response
    _headers.setContentLength(length);
    _headers.setHeader('Accept-Ranges', 'bytes');
    await _response.addStream(file.openRead());
    _closeResponse();
  }

  /// Sends a file download response.
  Future<void> download(
    File file, {
    String? name,
    bool inline = false,
    String? contentType,
  }) async {
    if (_sent) return;

    final filename = name ?? file.uri.pathSegments.last;
    final disposition = inline ? 'inline' : 'attachment';

    _headers.setHeader(
      'Content-Disposition',
      '$disposition; filename="$filename"',
    );

    await sendFile(file, contentType: contentType);
  }

  /// Streams data to the client with optional transformation.
  Future<void> stream<T>(
    Stream<T> stream, {
    String contentType = 'application/octet-stream',
    Map<String, String>? headers,
    List<int> Function(T data)? toBytes,
  }) async {
    if (_sent) return;

    // Set content type
    _headers.setContentTypeString(contentType);

    // Set additional headers
    headers?.forEach((key, value) {
      _headers.setHeader(key, value);
    });

    // Use default converter for common types
    final converter =
        toBytes ??
        (T data) {
          if (data is List<int>) return data;
          if (data is String) return _safeUtf8Encode(data);
          throw ArgumentError(
            'Unsupported type: ${data.runtimeType}. Provide a custom toBytes converter.',
          );
        };

    // Transform and stream the data
    final byteStream = stream.map(converter);
    final config = _compressionConfig;
    if (config != null &&
        config.compressStreams &&
        _shouldCompress(contentType: contentType, payloadLength: null)) {
      _applyCompressionHeaders(config.codec);
      await _response.addStream(
        byteStream.transform(config.codec.streamEncoder),
      );
    } else {
      await _response.addStream(byteStream);
    }
    _closeResponse();
  }

  /// Sends a chunked response with manual control over chunks.
  void sendChunked(String data) {
    if (_sent) return;

    _response.add(_safeUtf8Encode(data));
    // Don't close - allow more chunks
  }

  /// Converts non-encodable objects (e.g., Exceptions) into strings for JSON.
  dynamic _defaultToEncodable(Object? value) {
    if (value == null) return null;
    if (value is DateTime) return value.toIso8601String();
    if (value is Uri) return value.toString();
    if (value is Enum) return value.name;
    final toJson = _tryToJson(value);
    if (toJson != null) return toJson;
    // Fallback to string to avoid encoder failures (e.g., database exceptions).
    return value.toString();
  }

  dynamic _tryToJson(Object value) {
    try {
      final toJson = (value as dynamic).toJson;
      if (toJson is Function) {
        return toJson();
      }
    } catch (_) {
      // ignore – fallback will handle it
    }
    return null;
  }

  /// Sends an empty response (useful for 204 No Content).
  void sendEmpty() {
    if (_sent) return;

    _closeResponse();
  }

  /// Sends a custom response with full control.
  void sendCustom({
    required String content,
    required ContentType contentType,
    Map<String, String>? headers,
  }) {
    if (_sent) return;

    _headers.setContentType(contentType);
    headers?.forEach((key, value) {
      _headers.setHeader(key, value);
    });

    _writeEncodedPayload(
      _safeUtf8Encode(content),
      mimeType: contentType.mimeType,
    );
    _closeResponse();
  }

  void _writeEncodedPayload(List<int> payload, {required String mimeType}) {
    final config = _compressionConfig;
    if (config != null &&
        _shouldCompress(contentType: mimeType, payloadLength: payload.length)) {
      _applyCompressionHeaders(config.codec);
      _response.add(config.codec.encodeBytes(payload));
      return;
    }

    if (_legacyCompression) {
      _response.add(gzip.encode(payload));
      return;
    }

    _response.add(payload);
  }

  bool _shouldCompress({
    required String contentType,
    required int? payloadLength,
  }) {
    final config = _compressionConfig;
    if (config == null) return false;

    if (!_legacyCompression && _hasPreexistingContentEncoding()) {
      return false;
    }

    final cacheControl = _response.headers.value(
      HttpHeaders.cacheControlHeader,
    );
    if (cacheControl != null &&
        cacheControl.toLowerCase().contains('no-transform')) {
      return false;
    }

    if (payloadLength != null && payloadLength < config.minLength) {
      return false;
    }

    if (_legacyCompression) {
      return true;
    }

    return _isCompressibleMime(contentType, config.compressibleTypes);
  }

  bool _hasPreexistingContentEncoding() {
    final existing = _response.headers.value(HttpHeaders.contentEncodingHeader);
    return existing != null && existing.trim().isNotEmpty;
  }

  bool _isCompressibleMime(
    String rawContentType,
    Set<String> compressibleTypes,
  ) {
    final mime = rawContentType.split(';').first.trim().toLowerCase();
    if (mime.isEmpty) return false;
    if (mime.startsWith('text/')) return true;
    if (mime.endsWith('+json') || mime.endsWith('+xml')) return true;
    return compressibleTypes.contains(mime);
  }

  void _applyCompressionHeaders(ResponseCompressionCodec codec) {
    _headers.setHeader(HttpHeaders.contentEncodingHeader, codec.encodingName);
    _headers.removeHeader(HttpHeaders.contentLengthHeader);

    final varyValues = _headers.getHeader(HttpHeaders.varyHeader);
    final hasAcceptEncoding =
        varyValues?.any((v) => v.toLowerCase().contains('accept-encoding')) ??
        false;
    if (!hasAcceptEncoding) {
      _headers.addHeader(HttpHeaders.varyHeader, 'Accept-Encoding');
    }
  }

  List<int> _safeUtf8Encode(String input) {
    try {
      return utf8.encode(input);
    } catch (_) {
      return utf8.encode(_sanitizeUtf16(input));
    }
  }

  String _sanitizeUtf16(String input) {
    final buffer = StringBuffer();
    final units = input.codeUnits;

    for (var i = 0; i < units.length; i++) {
      final unit = units[i];

      // High surrogate
      if (unit >= 0xD800 && unit <= 0xDBFF) {
        if (i + 1 < units.length) {
          final next = units[i + 1];
          // Valid low surrogate
          if (next >= 0xDC00 && next <= 0xDFFF) {
            buffer.writeCharCode(unit);
            buffer.writeCharCode(next);
            i++;
            continue;
          }
        }
        buffer.write('\uFFFD');
        continue;
      }

      // Low surrogate without a preceding high surrogate
      if (unit >= 0xDC00 && unit <= 0xDFFF) {
        buffer.write('\uFFFD');
        continue;
      }

      buffer.writeCharCode(unit);
    }

    return buffer.toString();
  }

  /// Helper method to close the response and mark as sent.
  void _closeResponse() {
    _response.close();
    _sent = true;
  }
}
