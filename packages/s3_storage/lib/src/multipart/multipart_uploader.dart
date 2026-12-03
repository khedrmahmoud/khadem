import 'dart:async';
import '../client/s3_storage.dart';
import '../exceptions/s3_exception.dart';
import '../models/multipart_upload.dart';
import '../models/put_object_options.dart';
import 'part_stream_chunker.dart';

/// Orchestrates high-level S3 multipart uploads from binary streams.
class MultipartUploader {
  final S3Storage storage;
  final int partSize;

  const MultipartUploader({
    required this.storage,
    this.partSize = PartStreamChunker.defaultMinPartSize,
  });

  /// Streams [contentStream] to S3 using a managed multipart upload.
  ///
  /// Automatically initiates the upload, streams chunks in memory-safe increments,
  /// completes the upload upon finish, or aborts the upload on failure to prevent
  /// orphaned part costs.
  Future<CompletedMultipartUpload> upload({
    required String bucket,
    required String key,
    required Stream<List<int>> contentStream,
    PutObjectOptions? options,
  }) async {
    final init = await storage.createMultipartUpload(
      bucket: bucket,
      key: key,
      options: options,
    );

    final uploadId = init.uploadId;
    final parts = <({int partNumber, String eTag})>[];
    int partNumber = 1;

    try {
      final chunker = PartStreamChunker(minPartSize: partSize);

      await for (final chunk in chunker.chunk(contentStream)) {
        if (partNumber > 10000) {
          throw S3UploadException(
            message:
                'Exceeded maximum S3 multipart part limit of 10,000 parts.',
            bucket: bucket,
            key: key,
            uploadId: uploadId,
            partNumber: partNumber,
          );
        }

        final partResult = await storage.uploadPart(
          bucket: bucket,
          key: key,
          uploadId: uploadId,
          partNumber: partNumber,
          bytes: chunk,
        );

        parts.add((partNumber: partNumber, eTag: partResult.eTag));
        partNumber++;
      }

      if (parts.isEmpty) {
        // If stream was completely empty, upload a single empty part
        final emptyResult = await storage.uploadPart(
          bucket: bucket,
          key: key,
          uploadId: uploadId,
          partNumber: 1,
          bytes: const [],
        );
        parts.add((partNumber: 1, eTag: emptyResult.eTag));
      }

      return await storage.completeMultipartUpload(
        bucket: bucket,
        key: key,
        uploadId: uploadId,
        parts: parts,
      );
    } catch (e) {
      // Best-effort abort on failure
      try {
        await storage.abortMultipartUpload(
          bucket: bucket,
          key: key,
          uploadId: uploadId,
        );
      } catch (_) {
        // Ignore abort errors to preserve original exception
      }

      if (e is S3UploadException) {
        rethrow;
      }

      throw S3UploadException(
        message: 'Multipart upload failed: ${e is S3Exception ? e.message : e}',
        statusCode: e is S3Exception ? e.statusCode : null,
        requestId: e is S3Exception ? e.requestId : null,
        hostId: e is S3Exception ? e.hostId : null,
        rawXml: e is S3Exception ? e.rawXml : null,
        bucket: bucket,
        key: key,
        uploadId: uploadId,
        partNumber: partNumber,
      );
    }
  }
}
