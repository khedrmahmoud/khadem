import '../exceptions/s3_exception.dart';

/// Utilities for validating and sanitizing S3 object keys.
class SafeKeyValidator {
  /// Validates and normalizes an S3 object key.
  ///
  /// - Trims leading `/` (e.g. `/photos/cat.png` -> `photos/cat.png`).
  /// - Forbids empty keys.
  /// - Forbids null characters (`\u0000`).
  /// - Rejects keys containing relative traversal segments (`../` or `..`) if requested.
  static String normalizeKey(String key, {bool forbidTraversal = true}) {
    final trimmed = key.trim();

    if (trimmed.isEmpty) {
      throw const S3ConfigException('Object key cannot be empty.');
    }

    if (trimmed.contains('\u0000')) {
      throw const S3ConfigException('Object key cannot contain null bytes.');
    }

    // Strip leading slashes to conform to standard S3 key conventions
    var normalized = trimmed;
    while (normalized.startsWith('/')) {
      normalized = normalized.substring(1);
    }

    if (normalized.isEmpty) {
      throw const S3ConfigException('Object key cannot be a bare slash.');
    }

    if (forbidTraversal) {
      final segments = normalized.split('/');
      if (segments.any((s) => s == '..')) {
        throw S3ConfigException(
          'Object key "$key" contains forbidden directory traversal segment ("..").',
        );
      }
    }

    return normalized;
  }

  /// Validates bucket name format according to S3 and DNS naming conventions.
  static String validateBucketName(String bucket) {
    final b = bucket.trim();

    if (b.isEmpty) {
      throw const S3ConfigException('Bucket name cannot be empty.');
    }

    if (b.length < 3 || b.length > 63) {
      throw S3ConfigException(
        'Bucket name "$bucket" must be between 3 and 63 characters long.',
      );
    }

    // S3 bucket naming rules: lowercase letters, numbers, hyphens, and periods
    final validPattern = RegExp(r'^[a-z0-9][a-z0-9.-]*[a-z0-9]$');
    if (!validPattern.hasMatch(b)) {
      throw S3ConfigException(
        'Bucket name "$bucket" must start and end with a letter or number, and contain only lowercase letters, numbers, periods, and hyphens.',
      );
    }

    if (b.contains('..')) {
      throw S3ConfigException(
        'Bucket name "$bucket" cannot contain consecutive periods.',
      );
    }

    return b;
  }
}
