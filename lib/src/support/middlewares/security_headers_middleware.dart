import '../../contracts/http/middleware_contract.dart';

/// Adds modern OWASP-recommended security headers to HTTP responses.
class SecurityHeadersMiddleware implements Middleware {
  /// Optional `Content-Security-Policy` header value.
  final String? contentSecurityPolicy;

  /// `X-Frame-Options` header value (defaults to `DENY`).
  final String frameOptions;

  /// `Referrer-Policy` header value.
  final String referrerPolicy;

  /// `Permissions-Policy` header value.
  final String permissionsPolicy;

  /// `Cross-Origin-Opener-Policy` header value.
  final String crossOriginOpenerPolicy;

  /// `Cross-Origin-Resource-Policy` header value.
  final String crossOriginResourcePolicy;

  /// Whether to include `Strict-Transport-Security`.
  final bool enableHsts;

  /// HSTS `max-age` in seconds (defaults to 1 year).
  final int hstsMaxAge;

  /// Whether to include `includeSubDomains` in HSTS.
  final bool hstsIncludeSubDomains;

  /// Creates a [SecurityHeadersMiddleware] with hardened defaults.
  SecurityHeadersMiddleware({
    this.contentSecurityPolicy,
    this.frameOptions = 'DENY',
    this.referrerPolicy = 'strict-origin-when-cross-origin',
    this.permissionsPolicy = 'geolocation=(), microphone=(), camera=()',
    this.crossOriginOpenerPolicy = 'same-origin',
    this.crossOriginResourcePolicy = 'same-origin',
    this.enableHsts = true,
    this.hstsMaxAge = 31536000,
    this.hstsIncludeSubDomains = true,
  });

  @override
  MiddlewareHandler get handler => (req, res, next) async {
    // Prevent MIME type sniffing
    res.header('X-Content-Type-Options', 'nosniff');

    // Prevent clickjacking
    res.header('X-Frame-Options', frameOptions);

    // OWASP recommends disabling legacy XSS auditor to avoid filter-induced XSS
    res.header('X-XSS-Protection', '0');

    // Enforce HTTPS (HSTS)
    if (enableHsts) {
      final hstsValue = hstsIncludeSubDomains
          ? 'max-age=$hstsMaxAge; includeSubDomains'
          : 'max-age=$hstsMaxAge';
      res.header('Strict-Transport-Security', hstsValue);
    }

    // Referrer & Permissions policies
    res.header('Referrer-Policy', referrerPolicy);
    res.header('Permissions-Policy', permissionsPolicy);

    // Cross-origin isolation defaults
    res.header('Cross-Origin-Opener-Policy', crossOriginOpenerPolicy);
    res.header('Cross-Origin-Resource-Policy', crossOriginResourcePolicy);

    if (contentSecurityPolicy != null && contentSecurityPolicy!.isNotEmpty) {
      res.header('Content-Security-Policy', contentSecurityPolicy!);
    }

    await next();
  };

  @override
  String get name => 'SecurityHeaders';

  @override
  MiddlewarePriority get priority => MiddlewarePriority.global;
}
