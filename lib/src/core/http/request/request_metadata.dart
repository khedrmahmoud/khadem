import 'dart:io';

import 'trusted_proxy.dart';

/// Provides HTTP request metadata and utilities.
class RequestMetadata {
  final HttpRequest _raw;
  late final Map<String, dynamic> _metadata;
  String? _trustedClientIp;
  String? _trustedProto;
  String? _trustedHost;

  RequestMetadata(this._raw) {
    _metadata = <String, dynamic>{};
  }

  /// Gets HTTP method.
  String get method => _raw.method;

  /// Gets request path.
  String get path => _raw.uri.path;

  /// Gets full URI.
  Uri get uri => _raw.uri;

  /// Gets query parameters.
  Map<String, String> get query => _raw.uri.queryParameters;

  /// Gets a query parameter with type conversion.
  ///
  /// Supports common types: int, double, bool, String, List&lt;String&gt;.
  /// Returns null if the parameter doesn't exist or can't be converted.
  T? getQuery<T>(String key, {T? defaultValue}) {
    final value = _raw.uri.queryParameters[key];
    if (value == null || value.isEmpty) {
      return defaultValue;
    }

    try {
      if (T == int) {
        return int.tryParse(value) as T?;
      } else if (T == double) {
        return double.tryParse(value) as T?;
      } else if (T == bool) {
        if (value.toLowerCase() == 'true' || value == '1') return true as T?;
        if (value.toLowerCase() == 'false' || value == '0') return false as T?;
        return null;
      } else if (T == String) {
        return value as T?;
      } else if (T == List<String>) {
        return value.split(',').map((s) => s.trim()).toList() as T?;
      }
    } catch (_) {
      // Return default value on parsing error
    }

    return defaultValue;
  }

  /// Gets a query parameter as integer.
  int? queryInt(String key, {int? defaultValue}) {
    return getQuery<int>(key, defaultValue: defaultValue);
  }

  /// Gets a query parameter as double.
  double? queryDouble(String key, {double? defaultValue}) {
    return getQuery<double>(key, defaultValue: defaultValue);
  }

  /// Gets a query parameter as boolean.
  ///
  /// Accepts: 'true', 'false', '1', '0' (case insensitive).
  bool? queryBool(String key, {bool? defaultValue}) {
    return getQuery<bool>(key, defaultValue: defaultValue);
  }

  /// Gets a query parameter as string.
  String? queryString(String key, {String? defaultValue}) {
    return getQuery<String>(key, defaultValue: defaultValue);
  }

  /// Gets a query parameter as list of strings.
  ///
  /// Splits by comma and trims whitespace by default.
  List<String>? queryList(
    String key, {
    String separator = ',',
    List<String>? defaultValue,
  }) {
    final value = _raw.uri.queryParameters[key];
    if (value == null || value.isEmpty) {
      return defaultValue;
    }

    try {
      return value
          .split(separator)
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
    } catch (_) {
      return defaultValue;
    }
  }

  /// Gets a query parameter with custom parsing function.
  T? queryWith<T>(String key, T? Function(String) parser, {T? defaultValue}) {
    final value = _raw.uri.queryParameters[key];
    if (value == null || value.isEmpty) {
      return defaultValue;
    }

    try {
      return parser(value);
    } catch (_) {
      return defaultValue;
    }
  }

  /// Checks if a query parameter exists.
  bool hasQuery(String key) {
    return _raw.uri.queryParameters.containsKey(key);
  }

  /// Gets all query parameter keys.
  Iterable<String> get queryKeys => _raw.uri.queryParameters.keys;

  /// Direct TCP peer IP address without proxy header resolution.
  String get remoteIp =>
      _raw.connectionInfo?.remoteAddress.address ?? 'unknown';

  /// Applies [config] to resolve and cache trusted proxy metadata for this
  /// request (`X-Forwarded-For`, `X-Real-IP`, `X-Forwarded-Proto`,
  /// `X-Forwarded-Host`).
  void applyTrustedProxy(TrustedProxyConfig config) {
    _trustedClientIp = TrustedProxyResolver.resolveClientIp(
      remoteIp: remoteIp,
      config: config,
      forwardedFor: _raw.headers.value('x-forwarded-for'),
      realIp: _raw.headers.value('x-real-ip'),
    );
    _trustedProto = TrustedProxyResolver.resolveForwardedProto(
      remoteIp: remoteIp,
      config: config,
      forwardedProto: _raw.headers.value('x-forwarded-proto'),
    );
    _trustedHost = TrustedProxyResolver.resolveForwardedHost(
      remoteIp: remoteIp,
      config: config,
      forwardedHost: _raw.headers.value('x-forwarded-host'),
    );
  }

  /// Gets client IP address, honoring forwarded headers only from trusted
  /// proxies.
  String get ip {
    if (_trustedClientIp != null) {
      return _trustedClientIp!;
    }

    return TrustedProxyResolver.resolveClientIp(
      remoteIp: remoteIp,
      config: TrustedProxyConfig.global,
      forwardedFor: _raw.headers.value('x-forwarded-for'),
      realIp: _raw.headers.value('x-real-ip'),
    );
  }

  /// Gets port.
  int? get port => _raw.connectionInfo?.remotePort;

  /// Checks if request is HTTPS (directly over TLS or via a trusted proxy).
  ///
  /// Note: `dart:io`'s `HttpRequest.requestedUri` reflects `X-Forwarded-Proto`
  /// automatically when that header is present. To prevent untrusted clients
  /// from spoofing HTTPS, we only trust `X-Forwarded-Proto` when the direct
  /// peer is a configured trusted proxy.
  bool get isHttps {
    final forwardedProto = _raw.headers.value('x-forwarded-proto');
    if (forwardedProto != null && forwardedProto.isNotEmpty) {
      final proto =
          _trustedProto ??
          TrustedProxyResolver.resolveForwardedProto(
            remoteIp: remoteIp,
            config: TrustedProxyConfig.global,
            forwardedProto: forwardedProto,
          );
      return proto == 'https';
    }

    return _raw.requestedUri.isScheme('https');
  }

  /// Checks if request is HTTP.
  bool get isHttp => !isHttps;

  /// Checks if request is secure.
  bool get isSecure => isHttps;

  /// Checks if request is AJAX/XHR.
  bool get isAjax {
    final requested = _raw.headers.value('x-requested-with');
    return requested?.toLowerCase() == 'xmlhttprequest';
  }

  /// Checks if request wants JSON.
  bool get wantsJson {
    final accept = _raw.headers.value('accept') ?? '';
    return accept.contains('application/json');
  }

  /// Gets content length.
  int? get contentLength => _raw.contentLength;

  /// Gets protocol version.
  String get protocol => '${_raw.protocolVersion}';

  /// Gets host name (honoring `X-Forwarded-Host` only when explicitly trusted).
  String? get host =>
      _trustedHost ??
      TrustedProxyResolver.resolveForwardedHost(
        remoteIp: remoteIp,
        config: TrustedProxyConfig.global,
        forwardedHost: _raw.headers.value('x-forwarded-host'),
      ) ??
      _raw.headers.value('host');

  /// Gets origin (for CORS).
  String get origin {
    // Prefer explicit Origin header when present (browser CORS requests)
    final headerOrigin = _raw.headers.value('origin');
    if (headerOrigin != null && headerOrigin.isNotEmpty) return headerOrigin;

    // Use requestedUri origin when URI contains scheme and host
    final requested = _raw.requestedUri;
    if (requested.hasScheme && requested.host.isNotEmpty) {
      try {
        return requested.origin;
      } catch (_) {
        // ignore and fallthrough to header-based fallback
      }
    }

    // Fallback: use trusted forwarded proto/host or direct host header
    final proto = isHttps ? 'https' : 'http';
    final resolvedHost = host ?? requested.host;
    if (resolvedHost.isNotEmpty) return '$proto://$resolvedHost';

    return requested.origin;
  }

  /// Gets referrer.
  String? get referrer => _raw.headers.value('referer');

  /// Gets user agent.
  String? get userAgent => _raw.headers.value('user-agent');

  /// Checks if request method matches.
  bool isMethod(String method) =>
      this.method.toUpperCase() == method.toUpperCase();

  /// Checks if request is GET.
  bool get isGet => isMethod('GET');

  /// Checks if request is POST.
  bool get isPost => isMethod('POST');

  /// Checks if request is PUT.
  bool get isPut => isMethod('PUT');

  /// Checks if request is PATCH.
  bool get isPatch => isMethod('PATCH');

  /// Checks if request is DELETE.
  bool get isDelete => isMethod('DELETE');

  /// Checks if request is HEAD.
  bool get isHead => isMethod('HEAD');

  /// Checks if request is OPTIONS.
  bool get isOptions => isMethod('OPTIONS');

  /// Sets custom metadata.
  void setMetadata(String key, dynamic value) {
    _metadata[key] = value;
  }

  /// Gets custom metadata.
  dynamic getMetadata(String key, [dynamic defaultValue]) {
    return _metadata[key] ?? defaultValue;
  }

  /// Gets all metadata.
  Map<String, dynamic> get metadata => Map.unmodifiable(_metadata);

  /// Converts metadata to map.
  Map<String, dynamic> toMap() => {
    'method': method,
    'path': path,
    'ip': ip,
    'port': port,
    'protocol': protocol,
    'is_secure': isSecure,
    'is_ajax': isAjax,
    'wants_json': wantsJson,
    'host': host,
    'user_agent': userAgent,
    'content_length': contentLength,
  };
}
