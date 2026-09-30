import 'package:xml/xml.dart';

/// Details of an initiated multipart upload.
class MultipartUploadInit {
  /// Bucket name.
  final String bucket;

  /// Object key.
  final String key;

  /// Unique upload identifier assigned by S3.
  final String uploadId;

  const MultipartUploadInit({
    required this.bucket,
    required this.key,
    required this.uploadId,
  });

  /// Parses an S3 `InitiateMultipartUploadResult` XML response.
  factory MultipartUploadInit.fromXml(String xmlString) {
    final doc = XmlDocument.parse(xmlString);
    final root =
        doc.findAllElements('InitiateMultipartUploadResult').firstOrNull ??
            doc.rootElement;

    final bucket = root.findElements('Bucket').firstOrNull?.innerText ?? '';
    final key = root.findElements('Key').firstOrNull?.innerText ?? '';
    final uploadId = root.findElements('UploadId').firstOrNull?.innerText ?? '';

    return MultipartUploadInit(
      bucket: bucket,
      key: key,
      uploadId: uploadId,
    );
  }

  @override
  String toString() =>
      'MultipartUploadInit(bucket: $bucket, key: $key, uploadId: $uploadId)';
}

/// Result of uploading an individual part in a multipart upload.
class UploadPartResult {
  /// 1-based part number (1 to 10,000).
  final int partNumber;

  /// The ETag returned by S3 for this uploaded part.
  final String eTag;

  /// Number of bytes uploaded in this part.
  final int? size;

  /// Alias for [eTag].
  String get etag => eTag;

  const UploadPartResult({
    required this.partNumber,
    required this.eTag,
    this.size,
  });

  /// Converts this result into a [CompletedPart].
  CompletedPart toCompletedPart() =>
      CompletedPart(partNumber: partNumber, eTag: eTag);

  @override
  String toString() =>
      'UploadPartResult(part: $partNumber, eTag: $eTag, size: $size)';
}

/// A completed part to include in a CompleteMultipartUpload request.
class CompletedPart {
  /// 1-based part number.
  final int partNumber;

  /// The ETag returned by S3 when the part was uploaded.
  final String eTag;

  /// Alias for [eTag].
  String get etag => eTag;

  const CompletedPart({
    required this.partNumber,
    required this.eTag,
  });

  @override
  String toString() => 'CompletedPart(part: $partNumber, eTag: $eTag)';
}

/// Result of completing a multipart upload.
class CompletedMultipartUpload {
  /// The resource URI or location returned by S3.
  final String? location;

  /// Bucket name.
  final String bucket;

  /// Object key.
  final String key;

  /// Combined ETag of the completed multipart object.
  final String eTag;

  /// Alias for [eTag].
  String get etag => eTag;

  const CompletedMultipartUpload({
    this.location,
    required this.bucket,
    required this.key,
    required this.eTag,
  });

  /// Parses an S3 `CompleteMultipartUploadResult` XML response.
  factory CompletedMultipartUpload.fromXml(String xmlString) {
    final doc = XmlDocument.parse(xmlString);
    final root =
        doc.findAllElements('CompleteMultipartUploadResult').firstOrNull ??
            doc.rootElement;

    final location = root.findElements('Location').firstOrNull?.innerText;
    final bucket = root.findElements('Bucket').firstOrNull?.innerText ?? '';
    final key = root.findElements('Key').firstOrNull?.innerText ?? '';
    var etag = root.findElements('ETag').firstOrNull?.innerText ?? '';
    if (etag.startsWith('"') && etag.endsWith('"')) {
      etag = etag.substring(1, etag.length - 1);
    }

    return CompletedMultipartUpload(
      location: location,
      bucket: bucket,
      key: key,
      eTag: etag,
    );
  }

  @override
  String toString() =>
      'CompletedMultipartUpload(bucket: $bucket, key: $key, eTag: $eTag)';
}
