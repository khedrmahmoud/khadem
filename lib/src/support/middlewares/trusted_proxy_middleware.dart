import '../../contracts/http/middleware_contract.dart';
import '../../core/http/request/trusted_proxy.dart';

/// Middleware that resolves client IP, scheme (`https`), and optional host
/// from forwarded proxy headers only when the direct TCP peer matches
/// [config].
///
/// Register with global priority so downstream middleware such as
/// `RateLimitMiddleware` and `LoggingMiddleware` observe the verified
/// client IP.
class TrustedProxyMiddleware implements Middleware {
  /// Trusted proxy configuration applied to incoming requests.
  final TrustedProxyConfig config;

  /// Creates a [TrustedProxyMiddleware] with the given [config].
  TrustedProxyMiddleware(this.config);

  /// Convenience factory trusting only loopback proxies (`127.0.0.1`, `::1`).
  factory TrustedProxyMiddleware.loopback({bool trustForwardedHost = false}) {
    return TrustedProxyMiddleware(
      TrustedProxyConfig.loopback(trustForwardedHost: trustForwardedHost),
    );
  }

  /// Convenience factory trusting RFC 1918 / RFC 4193 private networks.
  factory TrustedProxyMiddleware.privateNetworks({
    bool trustForwardedHost = false,
  }) {
    return TrustedProxyMiddleware(
      TrustedProxyConfig.privateNetworks(
        trustForwardedHost: trustForwardedHost,
      ),
    );
  }

  @override
  MiddlewareHandler get handler => (req, res, next) async {
    req.applyTrustedProxy(config);
    await next();
  };

  @override
  String get name => 'TrustedProxy';

  @override
  MiddlewarePriority get priority => MiddlewarePriority.global;
}
