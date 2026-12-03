import 'dart:async';
import 'package:s3_storage/src/multipart/part_stream_chunker.dart';
import 'package:test/test.dart';

void main() {
  group('PartStreamChunker', () {
    test('chunks stream into minimum part sizes without losing bytes',
        () async {
      const partSize = 100;
      const chunker = PartStreamChunker(minPartSize: partSize);

      // Create a stream that emits 25 bytes 10 times = 250 bytes
      Stream<List<int>> generateStream() async* {
        for (int i = 0; i < 10; i++) {
          yield List.filled(25, i);
        }
      }

      final chunks = await chunker.chunk(generateStream()).toList();

      // Expected:
      // Chunk 1: 100 bytes (parts 0, 1, 2, 3)
      // Chunk 2: 100 bytes (parts 4, 5, 6, 7)
      // Chunk 3: 50 bytes (parts 8, 9)
      expect(chunks.length, equals(3));
      expect(chunks[0].length, equals(100));
      expect(chunks[1].length, equals(100));
      expect(chunks[2].length, equals(50));

      final totalBytes = chunks.fold<int>(0, (sum, c) => sum + c.length);
      expect(totalBytes, equals(250));
    });

    test('handles stream smaller than minPartSize', () async {
      const partSize = 500;
      const chunker = PartStreamChunker(minPartSize: partSize);

      final stream = Stream.value(List.filled(150, 42));
      final chunks = await chunker.chunk(stream).toList();

      expect(chunks.length, equals(1));
      expect(chunks.first.length, equals(150));
    });

    test('handles empty stream', () async {
      const chunker = PartStreamChunker(minPartSize: 100);
      const stream = Stream<List<int>>.empty();
      final chunks = await chunker.chunk(stream).toList();

      expect(chunks, isEmpty);
    });

    test('handles exact boundary sizes', () async {
      const partSize = 64;
      const chunker = PartStreamChunker(minPartSize: partSize);

      final stream = Stream.value(List.filled(128, 1));
      final chunks = await chunker.chunk(stream).toList();

      expect(chunks.length, equals(2));
      expect(chunks[0].length, equals(64));
      expect(chunks[1].length, equals(64));
    });

    test('rejects non-positive minPartSize to prevent infinite loop', () async {
      const chunker = PartStreamChunker(minPartSize: 0);
      expect(
        () => chunker.chunk(Stream.value([1, 2, 3])).toList(),
        throwsRangeError,
      );
    });
  });
}
