/// Optional parameters for S3 `putObject` requests.
class PutObjectOptions {
  /// Standard MIME type of the uploaded object (e.g. `application/pdf`, `image/png`).
  final String? contentType;

  /// Exact length of content in bytes.
  final int? contentLength;

  /// User-defined metadata key-value pairs (sent as `x-amz-meta-<key>`).
  final Map<String, String>? metadata;

  /// Cache-Control header value (e.g. `max-age=3600, public`).
  final String? cacheControl;

  /// Content-Disposition header value (e.g. `attachment; filename="doc.pdf"`).
  final String? contentDisposition;

  /// Content-Encoding header value (e.g. `gzip`).
  final String? contentEncoding;

  /// Canned Access Control List (e.g. `private`, `public-read`).
  final String? acl;

  /// S3 Storage Class (e.g. `STANDARD`, `STANDARD_IA`, `ONEZONE_IA`).
  final String? storageClass;

  const PutObjectOptions({
    this.contentType,
    this.contentLength,
    this.metadata,
    this.cacheControl,
    this.contentDisposition,
    this.contentEncoding,
    this.acl,
    this.storageClass,
  });

  /// Serializes options into S3 HTTP request headers.
  Map<String, String> toHeaders() {
    final headers = <String, String>{};

    if (contentType != null && contentType!.isNotEmpty) {
      headers['content-type'] = contentType!;
    }
    if (contentLength != null && contentLength! >= 0) {
      headers['content-length'] = contentLength!.toString();
    }
    if (cacheControl != null && cacheControl!.isNotEmpty) {
      headers['cache-control'] = cacheControl!;
    }
    if (contentDisposition != null && contentDisposition!.isNotEmpty) {
      headers['content-disposition'] = contentDisposition!;
    }
    if (contentEncoding != null && contentEncoding!.isNotEmpty) {
      headers['content-encoding'] = contentEncoding!;
    }
    if (acl != null && acl!.isNotEmpty) {
      headers['x-amz-acl'] = acl!;
    }
    if (storageClass != null && storageClass!.isNotEmpty) {
      headers['x-amz-storage-class'] = storageClass!;
    }

    if (metadata != null) {
      for (final entry in metadata!.entries) {
        final key = entry.key.trim().toLowerCase();
        final finalKey =
            key.startsWith('x-amz-meta-') ? key : 'x-amz-meta-$key';
        headers[finalKey] = entry.value.trim();
      }
    }

    return headers;
  }
}
