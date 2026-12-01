import 'dart:convert';
import 'dart:io';

import 'package:khadem/contracts.dart';
import 'package:khadem/http.dart';
import 'package:khadem/support.dart';
import 'package:test/test.dart';

class _TestResponse implements ResponseContract {
  final Map<String, String> headers = {};
  final List<String> setCookies = [];
  int _statusCode = 200;
  bool _sent = false;
  dynamic jsonBody;
  String? textBody;

  @override
  bool get sent => _sent;

  @override
  int get statusCode => _statusCode;

  @override
  ResponseContract status(int code) {
    _statusCode = code;
    return this;
  }

  @override
  ResponseContract setStatusCode(int code) => status(code);

  @override
  ResponseContract header(String name, String value) {
    if (name.toLowerCase() == 'set-cookie') {
      setCookies.add(value);
    } else {
      headers[name] = value;
    }
    return this;
  }

  @override
  ResponseContract withHeaders(Map<String, String> newHeaders) {
    newHeaders.forEach(header);
    return this;
  }

  @override
  ResponseContract cors({
    String? allowOrigin,
    String? allowMethods,
    String? allowHeaders,
    String? exposeHeaders,
    bool allowCredentials = false,
    int? maxAge,
  }) => this;

  @override
  ResponseContract security({
    bool enableHsts = true,
    bool enableCsp = true,
    bool enableXFrameOptions = true,
    bool enableXContentTypeOptions = true,
    String? cspPolicy,
  }) => this;

  @override
  void send(String text) {
    _sent = true;
    textBody = text;
  }

  @override
  void sendJson(dynamic data) {
    _sent = true;
    jsonBody = data;
  }

  @override
  void json(dynamic data) => sendJson(data);

  @override
  void empty() {
    _sent = true;
  }

  @override
  void problem({
    required String title,
    required int status,
    String? detail,
    String? type,
    String? instance,
    Map<String, dynamic>? extensions,
  }) {
    _statusCode = status;
    _sent = true;
    jsonBody = {'title': title, 'status': status, 'detail': detail};
  }
}

Future<_TestResponse> _runMiddleware({
  required Middleware middleware,
  required String method,
  String path = '/test',
  Map<String, String> headers = const {},
  List<Cookie> cookies = const [],
  void Function(bool nextCalled)? onNext,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final testRes = _TestResponse();
  var nextCalled = false;

  server.listen((HttpRequest rawReq) async {
    final req = Request(rawReq);
    await middleware.handler(req, testRes, () async {
      nextCalled = true;
    });
    rawReq.response.statusCode = 200;
    await rawReq.response.close();
  });

  final client = HttpClient();
  try {
    final clientReq = await client.open(method, '127.0.0.1', server.port, path);
    headers.forEach(clientReq.headers.set);
    if (cookies.isNotEmpty) {
      clientReq.cookies.addAll(cookies);
    }
    final clientRes = await clientReq.close();
    await clientRes.drain<void>();
  } finally {
    client.close(force: true);
    await server.close(force: true);
  }

  onNext?.call(nextCalled);
  return testRes;
}

void main() {
  group('SecurityHeadersMiddleware', () {
    test('sets modern OWASP security headers and optional CSP', () async {
      final middleware = SecurityHeadersMiddleware(
        contentSecurityPolicy: "default-src 'self'",
      );
      var nextCalled = false;

      final res = await _runMiddleware(
        middleware: middleware,
        method: 'GET',
        onNext: (v) => nextCalled = v,
      );

      expect(nextCalled, isTrue);
      expect(res.headers['X-Content-Type-Options'], equals('nosniff'));
      expect(res.headers['X-Frame-Options'], equals('DENY'));
      expect(res.headers['X-XSS-Protection'], equals('0'));
      expect(res.headers['Permissions-Policy'], isNotEmpty);
      expect(res.headers['Cross-Origin-Opener-Policy'], equals('same-origin'));
      expect(
        res.headers['Cross-Origin-Resource-Policy'],
        equals('same-origin'),
      );
      expect(
        res.headers['Content-Security-Policy'],
        equals("default-src 'self'"),
      );
    });
  });

  group('CsrfMiddleware', () {
    test('issues XSRF-TOKEN cookie on safe GET request', () async {
      final middleware = CsrfMiddleware(secureCookie: false);
      var nextCalled = false;

      final res = await _runMiddleware(
        middleware: middleware,
        method: 'GET',
        onNext: (v) => nextCalled = v,
      );

      expect(nextCalled, isTrue);
      expect(res.setCookies, hasLength(1));
      expect(res.setCookies.first, startsWith('XSRF-TOKEN='));
      expect(res.setCookies.first, contains('SameSite=Lax'));
    });

    test('blocks POST without CSRF token with 403', () async {
      final middleware = CsrfMiddleware();
      var nextCalled = false;

      final res = await _runMiddleware(
        middleware: middleware,
        method: 'POST',
        onNext: (v) => nextCalled = v,
      );

      expect(nextCalled, isFalse);
      expect(res.statusCode, equals(403));
      expect(
        (res.jsonBody as Map<String, dynamic>)['error'],
        equals('Forbidden'),
      );
    });

    test('blocks POST with mismatched CSRF token with 403', () async {
      final middleware = CsrfMiddleware();
      var nextCalled = false;

      final res = await _runMiddleware(
        middleware: middleware,
        method: 'POST',
        cookies: [Cookie('XSRF-TOKEN', 'valid-token')],
        headers: {'X-CSRF-TOKEN': 'wrong-token'},
        onNext: (v) => nextCalled = v,
      );

      expect(nextCalled, isFalse);
      expect(res.statusCode, equals(403));
    });

    test('allows POST when cookie and header token match', () async {
      final middleware = CsrfMiddleware();
      var nextCalled = false;

      final res = await _runMiddleware(
        middleware: middleware,
        method: 'POST',
        cookies: [Cookie('XSRF-TOKEN', 'matching-secret-token')],
        headers: {'X-XSRF-TOKEN': 'matching-secret-token'},
        onNext: (v) => nextCalled = v,
      );

      expect(nextCalled, isTrue);
      expect(res.statusCode, equals(200));
    });

    test('allows POST on excludedPaths wildcard', () async {
      final middleware = CsrfMiddleware(excludedPaths: ['/api/webhooks/*']);
      var nextCalled = false;

      await _runMiddleware(
        middleware: middleware,
        method: 'POST',
        path: '/api/webhooks/stripe',
        onNext: (v) => nextCalled = v,
      );

      expect(nextCalled, isTrue);
    });
  });

  group('RateLimitMiddleware', () {
    test('enforces maxRequests and returns 429 with Retry-After', () async {
      final middleware = RateLimitMiddleware(
        maxRequests: 2,
        keyExtractor: (_) => 'fixed-client',
      );

      final res1 = await _runMiddleware(middleware: middleware, method: 'GET');
      final res2 = await _runMiddleware(middleware: middleware, method: 'GET');
      var thirdNextCalled = false;
      final res3 = await _runMiddleware(
        middleware: middleware,
        method: 'GET',
        onNext: (v) => thirdNextCalled = v,
      );

      expect(res1.statusCode, equals(200));
      expect(res1.headers['X-RateLimit-Remaining'], equals('1'));
      expect(res2.statusCode, equals(200));
      expect(res2.headers['X-RateLimit-Remaining'], equals('0'));
      expect(thirdNextCalled, isFalse);
      expect(res3.statusCode, equals(429));
      expect(res3.headers['Retry-After'], isNotEmpty);
      expect(jsonEncode(res3.jsonBody), contains('Too Many Requests'));
    });

    test('skips rate limiting when skip predicate returns true', () async {
      final middleware = RateLimitMiddleware(
        maxRequests: 1,
        skip: (req) => req.path == '/health',
      );

      for (var i = 0; i < 3; i++) {
        var nextCalled = false;
        await _runMiddleware(
          middleware: middleware,
          method: 'GET',
          path: '/health',
          onNext: (v) => nextCalled = v,
        );
        expect(nextCalled, isTrue);
      }
    });
  });
}
