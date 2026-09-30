import '../auth/aws_signature_v4.dart';
import '../exceptions/s3_exception.dart';
import '../models/s3_client_config.dart';
import '../utils/s3_uri_builder.dart';
import '../utils/safe_key_validator.dart';

/// Generates AWS Signature Version 4 presigned URLs for client-side uploads and downloads.
class PresignedUrlGenerator {
  /// Maximum expiration duration allowed by AWS Signature Version 4 (7 days).
  static const Duration maxExpiration = Duration(days: 7);

  final S3ClientConfig config;
  final S3UriBuilder uriBuilder;
  final AwsSignatureV4 signer;

  PresignedUrlGenerator({
    required this.config,
    required this.uriBuilder,
  }) : signer = AwsSignatureV4(
          credentials: config.credentials,
          region: config.region,
        );

  /// Generates a presigned URL allowing the bearer to download the object via HTTP `GET`.
  Uri presignedGetUrl({
    required String bucket,
    required String key,
    Duration expiresIn = const Duration(minutes: 15),
    Map<String, dynamic>? queryParameters,
    DateTime? dateTime,
  }) {
    return generate(
      method: 'GET',
      bucket: bucket,
      key: key,
      expiresIn: expiresIn,
      queryParameters: queryParameters,
      dateTime: dateTime,
    );
  }

  /// Generates a presigned URL allowing the bearer to upload an object directly via HTTP `PUT`.
  Uri presignedPutUrl({
    required String bucket,
    required String key,
    Duration expiresIn = const Duration(minutes: 15),
    String? contentType,
    Map<String, String>? headers,
    Map<String, dynamic>? queryParameters,
    DateTime? dateTime,
  }) {
    final finalHeaders = <String, String>{
      if (contentType != null && contentType.isNotEmpty)
        'content-type': contentType,
      ...?headers,
    };

    return generate(
      method: 'PUT',
      bucket: bucket,
      key: key,
      expiresIn: expiresIn,
      headers: finalHeaders,
      queryParameters: queryParameters,
      dateTime: dateTime,
    );
  }

  /// Generates a generic presigned URL for any HTTP [method].
  Uri generate({
    required String method,
    required String bucket,
    required String key,
    required Duration expiresIn,
    Map<String, String>? headers,
    Map<String, dynamic>? queryParameters,
    DateTime? dateTime,
  }) {
    _validateExpiration(expiresIn);
    final cleanBucket = SafeKeyValidator.validateBucketName(bucket);
    final cleanKey = SafeKeyValidator.normalizeKey(key);

    final baseUri = uriBuilder.buildUri(
      bucket: cleanBucket,
      key: cleanKey,
      queryParameters: queryParameters,
    );

    return signer.presignUri(
      method: method.toUpperCase(),
      uri: baseUri,
      expiresIn: expiresIn,
      dateTime: dateTime,
      headers: headers,
    );
  }

  void _validateExpiration(Duration expiresIn) {
    if (expiresIn.isNegative || expiresIn == Duration.zero) {
      throw const S3ConfigException('Expiration duration must be positive.');
    }
    if (expiresIn > maxExpiration) {
      throw S3ConfigException(
        'Expiration duration exceeds AWS SigV4 limit of 7 days (${maxExpiration.inSeconds} seconds).',
      );
    }
  }
}
