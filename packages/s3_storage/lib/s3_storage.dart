/// Production-ready, framework-agnostic S3-compatible Object Storage for Dart.
///
/// Designed to work with AWS S3, MinIO, Cloudflare R2, Backblaze B2, and other
/// S3-compatible cloud storage providers.
library s3_storage;

export 'src/auth/signer_credentials.dart';
export 'src/client/s3_storage.dart';
export 'src/exceptions/s3_exception.dart';
export 'src/http/retry_policy.dart';
export 'src/models/list_objects_result.dart';
export 'src/models/multipart_upload.dart';
export 'src/models/put_object_options.dart';
export 'src/models/s3_bucket.dart';
export 'src/models/s3_client_config.dart';
export 'src/models/s3_object.dart';
export 'src/models/s3_object_meta.dart';
export 'src/models/s3_object_summary.dart';
export 'src/multipart/multipart_uploader.dart';
export 'src/multipart/part_stream_chunker.dart';
export 'src/presigned/presigned_url_generator.dart';

import 'src/auth/signer_credentials.dart';

/// Convenient alias for [SignerCredentials].
typedef S3Credentials = SignerCredentials;
