import 'dart:async';
import 'dart:typed_data';

/// Transforms an arbitrary binary [Stream] into discrete byte chunks of a minimum size.
///
/// Designed specifically for S3 multipart uploads to ensure every part (except the last)
/// is at least [minPartSize] (default: 5 MB), without buffering the entire stream into memory.
class PartStreamChunker {
  /// Default minimum part size in bytes for S3 multipart uploads (5 MB).
  static const int defaultMinPartSize = 5 * 1024 * 1024;

  final int minPartSize;

  const PartStreamChunker({this.minPartSize = defaultMinPartSize});

  /// Chunks [source] into a stream of byte arrays.
  ///
  /// Every yielded chunk (except possibly the last one) will contain at least [minPartSize] bytes.
  /// Throws [RangeError] if [minPartSize] is not strictly positive.
  Stream<Uint8List> chunk(Stream<List<int>> source) async* {
    if (minPartSize <= 0) {
      throw RangeError.value(
        minPartSize,
        'minPartSize',
        'minPartSize must be greater than zero.',
      );
    }
    var builder = BytesBuilder(copy: false);

    await for (final data in source) {
      int offset = 0;
      while (offset < data.length) {
        final remainingInChunk = data.length - offset;
        final neededForMin = minPartSize - builder.length;

        if (remainingInChunk < neededForMin) {
          if (data is Uint8List) {
            builder.add(Uint8List.sublistView(data, offset));
          } else {
            builder.add(data.sublist(offset));
          }
          offset = data.length;
        } else {
          if (data is Uint8List) {
            builder.add(
                Uint8List.sublistView(data, offset, offset + neededForMin));
          } else {
            builder.add(data.sublist(offset, offset + neededForMin));
          }
          offset += neededForMin;
          yield builder.takeBytes();
          builder = BytesBuilder(copy: false);
        }
      }
    }

    if (builder.length > 0) {
      yield builder.takeBytes();
    }
  }
}
