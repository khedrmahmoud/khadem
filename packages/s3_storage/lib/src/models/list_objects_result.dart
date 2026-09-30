import 'package:xml/xml.dart';
import 's3_object_meta.dart';
import 's3_object_summary.dart';

/// Paginated result of an S3 object listing (`listObjectsV2`).
class ListObjectsResult {
  /// Bucket name.
  final String? bucket;

  /// Alias for [bucket].
  String? get name => bucket;

  /// Objects matched in this page.
  final List<S3ObjectSummary> objects;

  /// Common prefixes (directories) when a delimiter was specified.
  final List<String> commonPrefixes;

  /// True if there are additional objects to fetch in subsequent pages.
  final bool isTruncated;

  /// Token to provide in `continuationToken` to retrieve the next page.
  final String? nextContinuationToken;

  /// Number of keys returned in this response.
  final int keyCount;

  /// Filter prefix that was used for the request.
  final String? prefix;

  /// Delimiter used for grouping keys into common prefixes.
  final String? delimiter;

  /// Maximum keys requested.
  final int? maxKeys;

  const ListObjectsResult({
    this.bucket,
    required this.objects,
    required this.commonPrefixes,
    required this.isTruncated,
    this.nextContinuationToken,
    required this.keyCount,
    this.prefix,
    this.delimiter,
    this.maxKeys,
  });

  /// Parses an S3 `ListBucketResult` XML response.
  factory ListObjectsResult.fromXml(String xmlString) {
    final doc = XmlDocument.parse(xmlString);
    final root =
        doc.findAllElements('ListBucketResult').firstOrNull ?? doc.rootElement;

    final bucket = root.findElements('Name').firstOrNull?.innerText;
    final isTruncated =
        root.findElements('IsTruncated').firstOrNull?.innerText.toLowerCase() ==
            'true';
    final nextContinuationToken =
        root.findElements('NextContinuationToken').firstOrNull?.innerText;
    final prefix = root.findElements('Prefix').firstOrNull?.innerText;
    final delimiter = root.findElements('Delimiter').firstOrNull?.innerText;
    final keyCountStr = root.findElements('KeyCount').firstOrNull?.innerText;
    final maxKeysStr = root.findElements('MaxKeys').firstOrNull?.innerText;

    final objects = <S3ObjectSummary>[];
    for (final elem in root.findElements('Contents')) {
      final key = elem.findElements('Key').firstOrNull?.innerText ?? '';
      final size = int.tryParse(
              elem.findElements('Size').firstOrNull?.innerText ?? '0') ??
          0;
      var etag = elem.findElements('ETag').firstOrNull?.innerText;
      if (etag != null && etag.startsWith('"') && etag.endsWith('"')) {
        etag = etag.substring(1, etag.length - 1);
      }

      DateTime? lastModified;
      final lm = elem.findElements('LastModified').firstOrNull?.innerText;
      if (lm != null) {
        try {
          lastModified = HttpDate.parse(lm);
        } catch (_) {
          lastModified = DateTime.tryParse(lm);
        }
      }

      final storageClass =
          elem.findElements('StorageClass').firstOrNull?.innerText;

      objects.add(
        S3ObjectSummary(
          key: key,
          size: size,
          eTag: etag,
          lastModified: lastModified,
          storageClass: storageClass,
        ),
      );
    }

    final prefixes = <String>[];
    for (final elem in root.findElements('CommonPrefixes')) {
      final p = elem.findElements('Prefix').firstOrNull?.innerText;
      if (p != null) {
        prefixes.add(p);
      }
    }

    return ListObjectsResult(
      bucket: bucket,
      objects: objects,
      commonPrefixes: prefixes,
      isTruncated: isTruncated,
      nextContinuationToken: nextContinuationToken,
      keyCount: int.tryParse(keyCountStr ?? '') ?? objects.length,
      prefix: prefix,
      delimiter: delimiter,
      maxKeys: int.tryParse(maxKeysStr ?? ''),
    );
  }

  @override
  String toString() =>
      'ListObjectsResult(keys: ${objects.length}, prefixes: ${commonPrefixes.length}, isTruncated: $isTruncated)';
}
