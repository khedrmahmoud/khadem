import 'package:http/http.dart' as http;
import '../auth/signer_credentials.dart';
import '../exceptions/s3_exception.dart';
import '../http/retry_policy.dart';

/// Configuration options for connecting to an S3-compatible storage service.
class S3ClientConfig {
  /// The S3 base endpoint (e.g. `https://s3.us-east-1.amazonaws.com`,
  /// `http://localhost:9000`, `https://<account>.r2.cloudflarestorage.com`).
  final Uri endpoint;

  /// The S3 region (e.g. `us-east-1`, `eu-central-1`, or `auto` for Cloudflare R2).
  final String region;

  /// S3 Access and Secret credentials.
  final SignerCredentials credentials;

  /// Default bucket name to use if not specified per request.
  final String? defaultBucket;

  /// Whether to enforce path-style addressing (`endpoint/bucket/key`).
  ///
  /// If `null`, path-style is automatically detected for localhost, IP addresses,
  /// or non-standard ports (e.g. MinIO).
  final bool? usePathStyle;

  /// Whether to allow unencrypted `http://` endpoints.
  ///
  /// Must be explicitly set to `true` when connecting over plain HTTP
  /// (e.g. for local MinIO testing) to prevent accidental plaintext transmission in production.
  final bool allowHttp;

  /// Maximum timeout duration for initial connection.
  final Duration connectionTimeout;

  /// Maximum timeout duration for individual requests.
  final Duration requestTimeout;

  /// Maximum number of retry attempts for transient errors.
  final int maxRetries;

  /// Strategy for retrying transient network and server errors.
  final RetryPolicy retryPolicy;

  /// Optional custom HTTP client (useful for connection pooling or test mocking).
  final http.Client? httpClient;

  S3ClientConfig({
    required dynamic endpoint,
    required this.credentials,
    String? region,
    this.defaultBucket,
    bool? usePathStyle,
    bool? pathStyle,
    bool? forcePathStyle,
    this.allowHttp = false,
    Duration? connectionTimeout,
    Duration? requestTimeout,
    int? maxRetries,
    RetryPolicy? retryPolicy,
    this.httpClient,
  })  : usePathStyle = usePathStyle ?? pathStyle ?? forcePathStyle,
        endpoint = _parseEndpoint(endpoint),
        region = (region != null && region.trim().isNotEmpty)
            ? region.trim()
            : 'us-east-1',
        connectionTimeout = connectionTimeout ?? const Duration(seconds: 30),
        requestTimeout = requestTimeout ?? const Duration(seconds: 60),
        maxRetries = maxRetries ?? 3,
        retryPolicy = retryPolicy ?? const RetryPolicy() {
    _validate();
  }

  static Uri _parseEndpoint(dynamic ep) {
    if (ep is Uri) return ep;
    if (ep is String) {
      final trimmed = ep.trim();
      if (trimmed.isEmpty) {
        throw const S3ConfigException('Endpoint cannot be empty.');
      }
      final parsed = Uri.tryParse(trimmed);
      if (parsed == null || !parsed.hasScheme || parsed.host.isEmpty) {
        throw S3ConfigException(
          'Invalid endpoint "$trimmed". Must be a valid URI with scheme and host (e.g. https://s3.amazonaws.com).',
        );
      }
      return parsed;
    }
    throw S3ConfigException(
      'Endpoint must be either a String or a Uri, got: ${ep.runtimeType}.',
    );
  }

  void _validate() {
    if (endpoint.scheme != 'http' && endpoint.scheme != 'https') {
      throw S3ConfigException(
        'Endpoint scheme must be "http" or "https", got "${endpoint.scheme}".',
      );
    }

    final isLocalhost = endpoint.host == 'localhost' ||
        endpoint.host == '127.0.0.1' ||
        endpoint.host == '::1';

    if (endpoint.scheme == 'http' && !allowHttp && !isLocalhost) {
      throw S3ConfigException(
        'Insecure HTTP endpoint detected for remote host "${endpoint.host}". '
        'Set "allowHttp: true" if you explicitly intend to use unencrypted HTTP.',
      );
    }

    if (maxRetries < 0) {
      throw const S3ConfigException('maxRetries cannot be negative.');
    }
  }

  @override
  String toString() {
    return 'S3ClientConfig(endpoint: $endpoint, region: $region, '
        'defaultBucket: $defaultBucket, usePathStyle: $usePathStyle, allowHttp: $allowHttp)';
  }
}
