import 'dart:io';

/// Configuration defining which reverse proxies or load balancers are trusted
/// to supply forwarded client metadata (`X-Forwarded-For`, `X-Real-IP`,
/// `X-Forwarded-Proto`, `X-Forwarded-Host`).
class TrustedProxyConfig {
  /// Global fallback configuration used by [RequestMetadata] when
  /// [TrustedProxyMiddleware] has not explicitly populated request metadata.
  ///
  /// Defaults to [TrustedProxyConfig.none] (fail-closed: forwarded headers
  /// are ignored until trusted proxies are explicitly configured).
  static TrustedProxyConfig global = const TrustedProxyConfig.none();

  /// Trusted proxy IP addresses, CIDR ranges (e.g. `10.0.0.0/8`), or `'*'`
  /// to explicitly trust any direct TCP peer.
  final Set<String> proxies;

  /// Whether to honor `X-Forwarded-For` from trusted peers.
  final bool trustForwardedFor;

  /// Whether to honor `X-Real-IP` from trusted peers when `X-Forwarded-For`
  /// is absent.
  final bool trustRealIp;

  /// Whether to honor `X-Forwarded-Proto` from trusted peers.
  final bool trustForwardedProto;

  /// Whether to honor `X-Forwarded-Host` from trusted peers (disabled by
  /// default to protect against host header injection).
  final bool trustForwardedHost;

  /// Creates a [TrustedProxyConfig].
  const TrustedProxyConfig({
    this.proxies = const {},
    this.trustForwardedFor = true,
    this.trustRealIp = true,
    this.trustForwardedProto = true,
    this.trustForwardedHost = false,
  });

  /// Fail-closed configuration that trusts no proxies.
  const TrustedProxyConfig.none()
    : proxies = const {},
      trustForwardedFor = false,
      trustRealIp = false,
      trustForwardedProto = false,
      trustForwardedHost = false;

  /// Trusts only loopback interfaces (`127.0.0.1`, `::1`).
  const TrustedProxyConfig.loopback({
    this.trustForwardedFor = true,
    this.trustRealIp = true,
    this.trustForwardedProto = true,
    this.trustForwardedHost = false,
  }) : proxies = const {'127.0.0.1', '::1'};

  /// Trusts loopback and RFC 1918 / RFC 4193 private network ranges.
  const TrustedProxyConfig.privateNetworks({
    this.trustForwardedFor = true,
    this.trustRealIp = true,
    this.trustForwardedProto = true,
    this.trustForwardedHost = false,
  }) : proxies = const {
         '127.0.0.1',
         '::1',
         '10.0.0.0/8',
         '172.16.0.0/12',
         '192.168.0.0/16',
         'fc00::/7',
       };

  /// Returns `true` if [ip] matches any configured trusted proxy or CIDR range.
  bool isTrustedProxy(String? ip) {
    if (ip == null || ip.isEmpty || proxies.isEmpty) {
      return false;
    }

    if (proxies.contains('*')) {
      return true;
    }

    final candidate = InternetAddress.tryParse(ip.trim());
    if (candidate == null) {
      return false;
    }

    for (final entry in proxies) {
      final trimmed = entry.trim();
      if (trimmed.isEmpty) {
        continue;
      }

      if (trimmed.contains('/')) {
        if (_matchesCidr(candidate, trimmed)) {
          return true;
        }
      } else {
        final proxyAddr = InternetAddress.tryParse(trimmed);
        if (proxyAddr != null &&
            _bytesEqual(candidate.rawAddress, proxyAddr.rawAddress)) {
          return true;
        }
      }
    }

    return false;
  }

  static bool _matchesCidr(InternetAddress candidate, String cidr) {
    final parts = cidr.split('/');
    if (parts.length != 2) {
      return false;
    }

    final network = InternetAddress.tryParse(parts[0].trim());
    final prefixLength = int.tryParse(parts[1].trim());
    if (network == null || prefixLength == null) {
      return false;
    }

    final candBytes = candidate.rawAddress;
    final netBytes = network.rawAddress;
    if (candBytes.length != netBytes.length) {
      return false;
    }

    final maxBits = candBytes.length * 8;
    if (prefixLength < 0 || prefixLength > maxBits) {
      return false;
    }

    final fullBytes = prefixLength ~/ 8;
    final remainingBits = prefixLength % 8;

    for (var i = 0; i < fullBytes; i++) {
      if (candBytes[i] != netBytes[i]) {
        return false;
      }
    }

    if (remainingBits > 0) {
      final mask = (0xff << (8 - remainingBits)) & 0xff;
      if ((candBytes[fullBytes] & mask) != (netBytes[fullBytes] & mask)) {
        return false;
      }
    }

    return true;
  }

  static bool _bytesEqual(List<int> a, List<int> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }
}

/// Resolves authentic client IP, scheme, and host from proxy headers only when
/// the direct TCP peer is trusted by [TrustedProxyConfig].
class TrustedProxyResolver {
  TrustedProxyResolver._();

  static final RegExp _validHostPattern = RegExp(r'^[A-Za-z0-9.\-:[\]]+$');

  /// Resolves the client IP using right-to-left traversal of `X-Forwarded-For`
  /// to defeat client-side header spoofing.
  static String resolveClientIp({
    required String remoteIp,
    required TrustedProxyConfig config,
    String? forwardedFor,
    String? realIp,
  }) {
    if (!config.isTrustedProxy(remoteIp)) {
      return remoteIp;
    }

    if (config.trustForwardedFor &&
        forwardedFor != null &&
        forwardedFor.trim().isNotEmpty) {
      final candidates = forwardedFor
          .split(',')
          .map((e) => e.trim())
          .where((e) => InternetAddress.tryParse(e) != null)
          .toList();

      if (candidates.isNotEmpty) {
        // Walk right-to-left: skip trusted proxies to find the first untrusted
        // hop (the real client IP appended by the outermost trusted proxy).
        for (var i = candidates.length - 1; i >= 0; i--) {
          final hop = candidates[i];
          if (!config.isTrustedProxy(hop)) {
            return hop;
          }
        }
        return candidates.first;
      }
    }

    if (config.trustRealIp && realIp != null && realIp.trim().isNotEmpty) {
      final trimmed = realIp.trim();
      if (InternetAddress.tryParse(trimmed) != null) {
        return trimmed;
      }
    }

    return remoteIp;
  }

  /// Resolves a validated scheme (`http` or `https`) from `X-Forwarded-Proto`
  /// when the direct peer is trusted.
  static String? resolveForwardedProto({
    required String remoteIp,
    required TrustedProxyConfig config,
    String? forwardedProto,
  }) {
    if (!config.trustForwardedProto || !config.isTrustedProxy(remoteIp)) {
      return null;
    }

    if (forwardedProto == null || forwardedProto.trim().isEmpty) {
      return null;
    }

    final proto = forwardedProto.split(',').first.trim().toLowerCase();
    if (proto == 'http' || proto == 'https') {
      return proto;
    }
    return null;
  }

  /// Resolves a sanitized host from `X-Forwarded-Host` when explicitly enabled
  /// and the direct peer is trusted.
  static String? resolveForwardedHost({
    required String remoteIp,
    required TrustedProxyConfig config,
    String? forwardedHost,
  }) {
    if (!config.trustForwardedHost || !config.isTrustedProxy(remoteIp)) {
      return null;
    }

    if (forwardedHost == null || forwardedHost.trim().isEmpty) {
      return null;
    }

    final host = forwardedHost.split(',').first.trim();
    if (host.isEmpty ||
        host.length > 255 ||
        !_validHostPattern.hasMatch(host)) {
      return null;
    }

    return host;
  }
}
