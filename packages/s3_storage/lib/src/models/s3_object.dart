import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 's3_object_meta.dart';

/// Represents a downloaded S3 object with a streaming body.
///
/// Designed to avoid buffering large payloads into memory.
/// To read the payload as bytes or string, call [readAsBytes] or [readAsString].
class S3Object {
  /// Object metadata attributes.
  final S3ObjectMeta metadata;

  /// Streaming binary data of the object body.
  final Stream<List<int>> contentStream;

  const S3Object({
    required this.metadata,
    required this.contentStream,
  });

  /// Key of the object.
  String get key => metadata.key;

  /// Length of the object in bytes.
  int get contentLength => metadata.contentLength;

  /// Content-Type MIME string.
  String? get contentType => metadata.contentType;

  /// ETag hash of the object.
  String? get eTag => metadata.eTag;

  /// Last modification timestamp.
  DateTime? get lastModified => metadata.lastModified;

  /// User-defined metadata (`x-amz-meta-*`).
  Map<String, String> get userMetadata => metadata.metadata;

  /// Reads the entire content stream into a [Uint8List].
  ///
  /// Note: Only use this for files known to comfortably fit in application memory.
  Future<Uint8List> readAsBytes() async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in contentStream) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  /// Reads the entire content stream decoded as a string.
  Future<String> readAsString({Encoding encoding = utf8}) async {
    return encoding.decode(await readAsBytes());
  }

  @override
  String toString() =>
      'S3Object(key: $key, size: $contentLength, contentType: $contentType)';
}
