import 'safe_key_validator.dart';

/// Resolves S3 endpoints using Path-Style or Virtual-Hosted-Style addressing.
class S3UriBuilder {
  final Uri endpoint;
  final bool usePathStyle;

  S3UriBuilder({
    required this.endpoint,
    bool? usePathStyle,
  }) : usePathStyle = usePathStyle ?? _shouldUsePathStyle(endpoint);

  /// Automatically detects if path-style addressing should be preferred.
  static bool _shouldUsePathStyle(Uri endpoint) {
    final host = endpoint.host.toLowerCase();

    // Localhost or loopback
    if (host == 'localhost' ||
        host == '127.0.0.1' ||
        host == '::1' ||
        host.startsWith('192.168.') ||
        host.startsWith('10.') ||
        host.startsWith('172.16.') ||
        host.startsWith('172.17.') ||
        host.startsWith('172.18.') ||
        host.startsWith('172.19.') ||
        host.startsWith('172.2') ||
        host.startsWith('172.30.') ||
        host.startsWith('172.31.')) {
      return true;
    }

    // IP address pattern (v4)
    final ipv4Pattern = RegExp(r'^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}$');
    if (ipv4Pattern.hasMatch(host)) {
      return true;
    }

    // MinIO default port 9000 or custom dev ports
    if (endpoint.hasPort && endpoint.port != 80 && endpoint.port != 443) {
      return true;
    }

    // By default for standard cloud endpoints (e.g. AWS S3, R2)
    return false;
  }

  /// Builds a URI for a bucket or an object inside [bucket].
  Uri buildUri({
    String? bucket,
    String? key,
    Map<String, dynamic>? queryParameters,
  }) {
    final String cleanKey =
        key != null ? SafeKeyValidator.normalizeKey(key) : '';
    final String? cleanBucket =
        bucket != null && bucket.isNotEmpty ? bucket.trim() : null;

    final baseScheme = endpoint.scheme;
    final basePort = endpoint.hasPort ? endpoint.port : null;
    final basePath = endpoint.path.endsWith('/')
        ? endpoint.path.substring(0, endpoint.path.length - 1)
        : endpoint.path;

    if (cleanBucket == null) {
      // Service-level endpoint (e.g. list buckets)
      final path = basePath.isEmpty ? '/' : basePath;
      return Uri(
        scheme: baseScheme,
        host: endpoint.host,
        port: basePort,
        path: path,
        queryParameters: _normalizeQuery(queryParameters),
      );
    }

    // If bucket contains dots, SSL wildcard certificate matching (*.domain) fails,
    // so path-style addressing is required for HTTPS.
    final bool enforcePathStyle =
        usePathStyle || (cleanBucket.contains('.') && baseScheme == 'https');

    if (enforcePathStyle) {
      // Path-style: http://endpoint/bucket/key
      final pathSegments = <String>[
        if (basePath.isNotEmpty)
          ...basePath.split('/').where((s) => s.isNotEmpty),
        cleanBucket,
        if (cleanKey.isNotEmpty) ...cleanKey.split('/'),
      ];

      return Uri(
        scheme: baseScheme,
        host: endpoint.host,
        port: basePort,
        path: '/${pathSegments.join('/')}',
        queryParameters: _normalizeQuery(queryParameters),
      );
    } else {
      // Virtual-hosted style: http://bucket.endpoint/key
      final newHost = '$cleanBucket.${endpoint.host}';
      final pathSegments = <String>[
        if (basePath.isNotEmpty)
          ...basePath.split('/').where((s) => s.isNotEmpty),
        if (cleanKey.isNotEmpty) ...cleanKey.split('/'),
      ];

      final path = pathSegments.isEmpty ? '/' : '/${pathSegments.join('/')}';

      return Uri(
        scheme: baseScheme,
        host: newHost,
        port: basePort,
        path: path,
        queryParameters: _normalizeQuery(queryParameters),
      );
    }
  }

  Map<String, dynamic>? _normalizeQuery(Map<String, dynamic>? query) {
    if (query == null || query.isEmpty) return null;
    return query;
  }
}
