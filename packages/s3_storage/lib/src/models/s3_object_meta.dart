/// Metadata attributes describing an S3 object (returned by `headObject`).
class S3ObjectMeta {
  /// The object key.
  final String key;

  /// Size of the object in bytes.
  final int contentLength;

  /// MIME type of the object (e.g. `application/pdf`, `image/png`).
  final String? contentType;

  /// Entity tag (ETag) representing the object content hash.
  final String? eTag;

  /// Alias for [eTag].
  String? get etag => eTag;

  /// Timestamp when the object was last modified.
  final DateTime? lastModified;

  /// Cache control header value if set.
  final String? cacheControl;

  /// Content disposition header value if set.
  final String? contentDisposition;

  /// Content encoding header value if set.
  final String? contentEncoding;

  /// User-defined metadata key-value pairs (extracted from `x-amz-meta-*` headers).
  final Map<String, String> metadata;

  /// Alias for [metadata].
  Map<String, String> get customMetadata => metadata;

  /// All raw HTTP headers returned by the server.
  final Map<String, String> rawHeaders;

  const S3ObjectMeta({
    required this.key,
    required this.contentLength,
    this.contentType,
    this.eTag,
    this.lastModified,
    this.cacheControl,
    this.contentDisposition,
    this.contentEncoding,
    this.metadata = const {},
    this.rawHeaders = const {},
  });

  /// Factory constructing metadata from HTTP response headers.
  factory S3ObjectMeta.fromHeaders(String key, Map<String, String> headers) {
    int length = 0;
    final cl = headers['content-length'] ?? headers['Content-Length'];
    if (cl != null) {
      length = int.tryParse(cl) ?? 0;
    }

    final ct = headers['content-type'] ?? headers['Content-Type'];
    var etag = headers['etag'] ?? headers['ETag'];
    if (etag != null && etag.startsWith('"') && etag.endsWith('"')) {
      etag = etag.substring(1, etag.length - 1);
    }

    DateTime? lastMod;
    final lm = headers['last-modified'] ?? headers['Last-Modified'];
    if (lm != null) {
      try {
        lastMod = HttpDate.parse(lm);
      } catch (_) {
        lastMod = DateTime.tryParse(lm);
      }
    }

    final userMeta = <String, String>{};
    for (final entry in headers.entries) {
      final k = entry.key.toLowerCase();
      if (k.startsWith('x-amz-meta-')) {
        final metaKey = entry.key.substring(11);
        userMeta[metaKey] = entry.value;
      }
    }

    return S3ObjectMeta(
      key: key,
      contentLength: length,
      contentType: ct,
      eTag: etag,
      lastModified: lastMod,
      cacheControl: headers['cache-control'] ?? headers['Cache-Control'],
      contentDisposition:
          headers['content-disposition'] ?? headers['Content-Disposition'],
      contentEncoding:
          headers['content-encoding'] ?? headers['Content-Encoding'],
      metadata: userMeta,
      rawHeaders: headers,
    );
  }

  @override
  String toString() {
    return 'S3ObjectMeta(key: $key, size: $contentLength, contentType: $contentType, eTag: $eTag)';
  }
}

/// Helper to parse HTTP standard dates (RFC 1123: "Sun, 06 Nov 1994 08:49:37 GMT").
class HttpDate {
  static const _months = {
    'Jan': 1,
    'Feb': 2,
    'Mar': 3,
    'Apr': 4,
    'May': 5,
    'Jun': 6,
    'Jul': 7,
    'Aug': 8,
    'Sep': 9,
    'Oct': 10,
    'Nov': 11,
    'Dec': 12,
  };

  static DateTime parse(String dateString) {
    try {
      final trimmed = dateString.trim();
      // Handle RFC 1123: "Wed, 21 Oct 2015 07:28:00 GMT" or "21 Oct 2015 07:28:00 GMT"
      final parts = trimmed.contains(',')
          ? trimmed.split(',')[1].trim().split(' ')
          : trimmed.split(' ');
      if (parts.length >= 4) {
        final day = int.parse(parts[0]);
        final month = _months[parts[1]] ?? 1;
        final year = int.parse(parts[2]);
        final timeParts = parts[3].split(':');
        final hour = int.parse(timeParts[0]);
        final minute = int.parse(timeParts[1]);
        final second = int.parse(timeParts[2]);
        return DateTime.utc(year, month, day, hour, minute, second);
      }
    } catch (_) {}
    return DateTime.parse(dateString);
  }
}
