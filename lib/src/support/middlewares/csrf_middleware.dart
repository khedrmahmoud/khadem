import '../../contracts/http/middleware_contract.dart';
import '../../core/http/response/response.dart';
import '../utils/security_utils.dart';

/// Double-submit cookie CSRF protection middleware.
///
/// Issues a cryptographically random CSRF token cookie on safe HTTP methods
/// (`GET`, `HEAD`, `OPTIONS`, `TRACE`) if missing, and requires state-changing
/// requests (`POST`, `PUT`, `PATCH`, `DELETE`) to present a matching token in
/// the `X-CSRF-TOKEN` or `X-XSRF-TOKEN` header verified in constant time.
class CsrfMiddleware implements Middleware {
  /// Cookie name used to store the CSRF token.
  final String cookieName;

  /// Primary header name checked for the submitted CSRF token.
  final String headerName;

  /// Secondary header name checked (useful for Axios/browser XSRF conventions).
  final String fallbackHeaderName;

  /// Whether to mark the CSRF cookie with the `Secure` attribute.
  final bool secureCookie;

  /// Path prefixes or exact paths excluded from CSRF verification
  /// (for example, `['/api/webhooks/*']`).
  final List<String> excludedPaths;

  static const Set<String> _safeMethods = {'GET', 'HEAD', 'OPTIONS', 'TRACE'};

  /// Creates a [CsrfMiddleware].
  CsrfMiddleware({
    this.cookieName = 'XSRF-TOKEN',
    this.headerName = 'X-CSRF-TOKEN',
    this.fallbackHeaderName = 'X-XSRF-TOKEN',
    this.secureCookie = true,
    this.excludedPaths = const [],
  });

  @override
  MiddlewareHandler get handler => (req, res, next) async {
    final method = req.method.toUpperCase();

    if (_safeMethods.contains(method)) {
      final existingToken = req.cookie(cookieName);
      if (existingToken == null || existingToken.isEmpty) {
        final token = SecurityUtils.generateSecureToken();
        if (res is Response) {
          res.cookie(cookieName, token, httpOnly: false, secure: secureCookie);
        } else {
          final secureFlag = secureCookie ? '; Secure' : '';
          res.header(
            'Set-Cookie',
            '$cookieName=$token; Path=/; SameSite=Lax$secureFlag',
          );
        }
      }
      await next();
      return;
    }

    if (_isExcluded(req.path)) {
      await next();
      return;
    }

    final cookieToken = req.cookie(cookieName);
    final submittedToken =
        req.header(headerName) ?? req.header(fallbackHeaderName);

    if (cookieToken == null ||
        cookieToken.isEmpty ||
        submittedToken == null ||
        submittedToken.isEmpty ||
        !SecurityUtils.constantTimeEquals(cookieToken, submittedToken)) {
      res.status(403).sendJson({
        'error': 'Forbidden',
        'message': 'Invalid or missing CSRF token.',
      });
      return;
    }

    await next();
  };

  bool _isExcluded(String path) {
    for (final pattern in excludedPaths) {
      if (pattern.endsWith('/*')) {
        final prefix = pattern.substring(0, pattern.length - 1);
        if (path.startsWith(prefix)) {
          return true;
        }
      } else if (path == pattern) {
        return true;
      }
    }
    return false;
  }

  @override
  String get name => 'CsrfProtection';

  @override
  MiddlewarePriority get priority => MiddlewarePriority.auth;
}
