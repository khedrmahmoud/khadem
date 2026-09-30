/// Summary of an S3 object returned in object listing operations (`listObjectsV2`).
class S3ObjectSummary {
  /// Object key.
  final String key;

  /// Object size in bytes.
  final int size;

  /// Timestamp when the object was last modified.
  final DateTime? lastModified;

  /// Entity tag (ETag) of the object.
  final String? eTag;

  /// Storage class (e.g. `STANDARD`, `GLACIER`, `REDUCED_REDUNDANCY`).
  final String? storageClass;

  const S3ObjectSummary({
    required this.key,
    required this.size,
    this.lastModified,
    this.eTag,
    this.storageClass,
  });

  @override
  String toString() =>
      'S3ObjectSummary(key: $key, size: $size, lastModified: $lastModified, eTag: $eTag)';
}
