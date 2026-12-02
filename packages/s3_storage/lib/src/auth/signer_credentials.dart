import '../exceptions/s3_exception.dart';

/// Immutable container holding S3 authentication credentials.
///
/// Automatically masks [secretKey] and [sessionToken] in [toString] to avoid
/// leaking sensitive secrets in logs or diagnostics.
class SignerCredentials {
  /// The AWS / S3 Access Key ID.
  final String accessKey;

  /// The AWS / S3 Secret Access Key.
  final String secretKey;

  /// Optional session token when using temporary security credentials (STS).
  final String? sessionToken;

  SignerCredentials({
    required String accessKey,
    required String secretKey,
    this.sessionToken,
  })  : accessKey = accessKey.trim(),
        secretKey = secretKey.trim() {
    if (this.accessKey.isEmpty) {
      throw const S3ConfigException('Access Key cannot be empty.');
    }
    if (this.secretKey.isEmpty) {
      throw const S3ConfigException('Secret Key cannot be empty.');
    }
  }

  /// Returns true if temporary session credentials are being used.
  bool get hasSessionToken =>
      sessionToken != null && sessionToken!.trim().isNotEmpty;

  @override
  String toString() {
    final masked = secretKey.length > 4
        ? '${secretKey.substring(0, 2)}...${secretKey.substring(secretKey.length - 2)}'
        : '***';
    return 'SignerCredentials(accessKey: $accessKey, secretKey: [PROTECTED:$masked])';
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SignerCredentials &&
          runtimeType == other.runtimeType &&
          accessKey == other.accessKey &&
          secretKey == other.secretKey &&
          sessionToken == other.sessionToken;

  @override
  int get hashCode => Object.hash(accessKey, secretKey, sessionToken);
}
