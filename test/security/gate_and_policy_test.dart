import 'dart:io';

import 'package:khadem/auth.dart';
import 'package:khadem/contracts.dart';
import 'package:khadem/http.dart';
import 'package:khadem/support.dart';
import 'package:test/test.dart';

class _TestUser {
  final int id;
  final bool isAdmin;

  const _TestUser(this.id, {this.isAdmin = false});
}

class _Article {
  final int id;
  final int ownerId;

  const _Article(this.id, this.ownerId);
}

class _ArticlePolicy extends Policy<_Article> {
  @override
  Future<bool?> before(Object? user, String ability, _Article? resource) async {
    if (user is _TestUser && user.isAdmin) {
      return true;
    }
    return null;
  }

  @override
  Map<String, PolicyAbilityHandler<_Article>> get abilities => {
    'create': (user, _) => user is _TestUser,
    'update': (user, article) =>
        user is _TestUser && article != null && article.ownerId == user.id,
    'delete': (user, article) =>
        user is _TestUser && article != null && article.ownerId == user.id,
  };
}

class _FakeResponse implements ResponseContract {
  int _statusCode = 200;
  bool _sent = false;
  dynamic jsonBody;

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
  ResponseContract header(String name, String value) => this;

  @override
  ResponseContract withHeaders(Map<String, String> headers) => this;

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

Future<({int status, bool nextCalled})> _invokeAuthorize({
  required AuthorizeMiddleware middleware,
  Map<String, dynamic>? userMap,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final fakeRes = _FakeResponse();
  var nextCalled = false;

  server.listen((HttpRequest rawReq) async {
    final req = Request(rawReq);
    if (userMap != null) {
      req.setUser(userMap);
    }
    await middleware.handler(req, fakeRes, () async {
      nextCalled = true;
    });
    rawReq.response.statusCode = 200;
    await rawReq.response.close();
  });

  final client = HttpClient();
  try {
    final req = await client.get('127.0.0.1', server.port, '/articles/1');
    final res = await req.close();
    await res.drain<void>();
  } finally {
    client.close(force: true);
    await server.close(force: true);
  }

  return (status: fakeRes.statusCode, nextCalled: nextCalled);
}

void main() {
  group('AuthorizationGate & Policy', () {
    late AuthorizationGate gate;

    setUp(() {
      gate = AuthorizationGate();
      Gate.reset();
    });

    test('fails closed for undefined abilities', () async {
      const user = _TestUser(1);
      expect(await gate.allows(user, 'unknown.ability'), isFalse);
      expect(await gate.denies(user, 'unknown.ability'), isTrue);
      await expectLater(
        () => gate.authorize(user, 'unknown.ability'),
        throwsA(isA<ForbiddenException>()),
      );
    });

    test('evaluates defined abilities and global before hooks', () async {
      gate.define('publish', (user, [_]) => user is _TestUser && user.id == 5);
      gate.before((user, ability, [_]) {
        if (user is _TestUser && user.isAdmin) {
          return true;
        }
        return null;
      });

      expect(await gate.allows(const _TestUser(5), 'publish'), isTrue);
      expect(await gate.allows(const _TestUser(2), 'publish'), isFalse);
      expect(
        await gate.allows(const _TestUser(99, isAdmin: true), 'publish'),
        isTrue,
      );
    });

    test('before hook returning false denies even if ability allows', () async {
      gate.define('view', (user, [_]) => true);
      gate.before((user, ability, [_]) => false);

      expect(await gate.allows(const _TestUser(1), 'view'), isFalse);
    });

    test('resolves Policy by resource instance and resource Type', () async {
      gate.policy<_Article>(_ArticlePolicy());

      const owner = _TestUser(10);
      const stranger = _TestUser(20);
      const admin = _TestUser(1, isAdmin: true);
      const article = _Article(1, 10);

      expect(await gate.allows(owner, 'create', _Article), isTrue);
      expect(await gate.allows(null, 'create', _Article), isFalse);
      expect(await gate.allows(owner, 'update', article), isTrue);
      expect(await gate.allows(stranger, 'update', article), isFalse);
      expect(await gate.allows(admin, 'delete', article), isTrue);
    });

    test('Gate static facade delegates to default instance', () async {
      Gate.define('billing.view', (user, [_]) => user is _TestUser);
      expect(await Gate.allows(const _TestUser(1), 'billing.view'), isTrue);
      expect(await Gate.denies(null, 'billing.view'), isTrue);
    });
  });

  group('AuthorizeMiddleware', () {
    test(
      'returns 401 for unauthenticated requests when allowGuest is false',
      () async {
        final gate = AuthorizationGate()..define('edit', (u, [_]) => true);
        final middleware = AuthorizeMiddleware('edit', gate: gate);

        final result = await _invokeAuthorize(middleware: middleware);

        expect(result.status, equals(401));
        expect(result.nextCalled, isFalse);
      },
    );

    test('returns 403 when gate denies authenticated user', () async {
      final gate = AuthorizationGate()
        ..define('edit', (user, [res]) => res == 'allowed');
      final middleware = AuthorizeMiddleware(
        'edit',
        gate: gate,
        resourceResolver: (_) => 'denied',
      );

      final result = await _invokeAuthorize(
        middleware: middleware,
        userMap: {'id': 1, 'email': 'user@example.com'},
      );

      expect(result.status, equals(403));
      expect(result.nextCalled, isFalse);
    });

    test('calls next when gate allows authenticated user', () async {
      final gate = AuthorizationGate()
        ..define('edit', (user, [res]) => res == 'allowed');
      final middleware = AuthorizeMiddleware(
        'edit',
        gate: gate,
        resourceResolver: (_) => 'allowed',
      );

      final result = await _invokeAuthorize(
        middleware: middleware,
        userMap: {'id': 1, 'email': 'user@example.com'},
      );

      expect(result.status, equals(200));
      expect(result.nextCalled, isTrue);
    });
  });
}
