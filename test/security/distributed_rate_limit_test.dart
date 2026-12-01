import 'dart:io';

import 'package:khadem/cache.dart';
import 'package:khadem/contracts.dart';
import 'package:khadem/http.dart';
import 'package:khadem/support.dart';
import 'package:test/test.dart';

class _FailingRateLimitStore implements RateLimitStore {
  @override
  Future<RateLimitDecision> consume({
    required String key,
    required int maxRequests,
    required Duration window,
    int cost = 1,
  }) async {
    throw StateError('Redis connection lost');
  }

  @override
  Future<void> reset(String key) async {}
}

class _TestResponse implements ResponseContract {
  final Map<String, String> headers = {};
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
  ResponseContract header(String name, String value) {
    headers[name] = value;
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

Future<({_TestResponse response, bool nextCalled})> _invokeMiddleware(
  DistributedRateLimitMiddleware middleware, {
  String path = '/api/items',
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final res = _TestResponse();
  var nextCalled = false;

  server.listen((HttpRequest rawReq) async {
    final req = Request(rawReq);
    await middleware.handler(req, res, () async {
      nextCalled = true;
    });
    rawReq.response.statusCode = 200;
    await rawReq.response.close();
  });

  final client = HttpClient();
  try {
    final req = await client.get('127.0.0.1', server.port, path);
    final clientRes = await req.close();
    await clientRes.drain<void>();
  } finally {
    client.close(force: true);
    await server.close(force: true);
  }

  return (response: res, nextCalled: nextCalled);
}

void main() {
  group('InMemoryRateLimitStore', () {
    test('enforces quota, bounds tracked keys, and resets cleanly', () async {
      final store = InMemoryRateLimitStore(maxTrackedKeys: 2);
      const window = Duration(minutes: 1);

      final d1 = await store.consume(key: 'k1', maxRequests: 2, window: window);
      final d2 = await store.consume(key: 'k1', maxRequests: 2, window: window);
      final d3 = await store.consume(key: 'k1', maxRequests: 2, window: window);

      expect(d1.allowed, isTrue);
      expect(d1.remaining, equals(1));
      expect(d2.allowed, isTrue);
      expect(d2.remaining, equals(0));
      expect(d3.allowed, isFalse);

      // Exceeding maxTrackedKeys evicts oldest ('k1')
      await store.consume(key: 'k2', maxRequests: 2, window: window);
      await store.consume(key: 'k3', maxRequests: 2, window: window);

      final d1AfterEvict = await store.consume(
        key: 'k1',
        maxRequests: 2,
        window: window,
      );
      expect(d1AfterEvict.allowed, isTrue);

      await store.reset('k2');
      final k2AfterReset = await store.consume(
        key: 'k2',
        maxRequests: 2,
        window: window,
      );
      expect(k2AfterReset.remaining, equals(1));
    });
  });

  group('CacheRateLimitStore (Distributed Sliding Window)', () {
    test(
      'shares quota across multiple server instances using same backend',
      () async {
        final sharedDriver = MemoryCacheDriver();
        final now = DateTime.utc(2026, 12, 1, 10, 0, 10);

        final nodeA = CacheRateLimitStore.driver(
          sharedDriver,
          clock: () => now,
        );
        final nodeB = CacheRateLimitStore.driver(
          sharedDriver,
          clock: () => now,
        );

        const window = Duration(minutes: 1);
        final a1 = await nodeA.consume(
          key: 'user:42',
          maxRequests: 3,
          window: window,
        );
        final b1 = await nodeB.consume(
          key: 'user:42',
          maxRequests: 3,
          window: window,
        );
        final a2 = await nodeA.consume(
          key: 'user:42',
          maxRequests: 3,
          window: window,
        );
        final b2 = await nodeB.consume(
          key: 'user:42',
          maxRequests: 3,
          window: window,
        );

        expect(a1.allowed, isTrue);
        expect(b1.allowed, isTrue);
        expect(a2.allowed, isTrue);
        expect(a2.remaining, equals(0));
        expect(b2.allowed, isFalse);
      },
    );

    test('applies sliding-window weighting to prevent boundary burst', () async {
      final sharedDriver = MemoryCacheDriver();
      var now = DateTime.utc(2026, 12, 1, 10, 0, 50);
      final store = CacheRateLimitStore.driver(sharedDriver, clock: () => now);
      const window = Duration(minutes: 1);

      // Consume 8 of 10 in window [10:00:00 .. 10:01:00)
      for (var i = 0; i < 8; i++) {
        final d = await store.consume(
          key: 'burst-ip',
          maxRequests: 10,
          window: window,
        );
        expect(d.allowed, isTrue);
      }

      // Advance 15s into next window (25% elapsed => 75% weight on previous 8 = 6)
      now = DateTime.utc(2026, 12, 1, 10, 1, 15);

      // Only 4 more should be allowed (6 + 4 = 10), 5th must be blocked
      for (var i = 0; i < 4; i++) {
        final d = await store.consume(
          key: 'burst-ip',
          maxRequests: 10,
          window: window,
        );
        expect(d.allowed, isTrue);
      }
      final blocked = await store.consume(
        key: 'burst-ip',
        maxRequests: 10,
        window: window,
      );
      expect(blocked.allowed, isFalse);
    });
  });

  group('DistributedRateLimitMiddleware resilience & HTTP handling', () {
    test('enforces distributed limit and emits rate-limit headers', () async {
      final driver = MemoryCacheDriver();
      final store = CacheRateLimitStore.driver(driver);
      final middleware = DistributedRateLimitMiddleware(
        store: store,
        maxRequests: 2,
        keyExtractor: (_) => 'client-1',
      );

      final r1 = await _invokeMiddleware(middleware);
      final r2 = await _invokeMiddleware(middleware);
      final r3 = await _invokeMiddleware(middleware);

      expect(r1.nextCalled, isTrue);
      expect(r1.response.headers['X-RateLimit-Remaining'], equals('1'));
      expect(r2.nextCalled, isTrue);
      expect(r2.response.headers['X-RateLimit-Remaining'], equals('0'));
      expect(r3.nextCalled, isFalse);
      expect(r3.response.statusCode, equals(429));
      expect(r3.response.headers['Retry-After'], isNotEmpty);
    });

    test('falls back to in-memory store when primary backend fails', () async {
      final middleware = DistributedRateLimitMiddleware(
        store: _FailingRateLimitStore(),
        maxRequests: 1,
        keyExtractor: (_) => 'client-fallback',
      );

      final r1 = await _invokeMiddleware(middleware);
      final r2 = await _invokeMiddleware(middleware);

      expect(r1.nextCalled, isTrue);
      expect(r2.nextCalled, isFalse);
      expect(r2.response.statusCode, equals(429));
    });

    test('supports failClosed (503) and failOpen (bypass header)', () async {
      final failClosed = DistributedRateLimitMiddleware(
        store: _FailingRateLimitStore(),
        failureMode: RateLimitFailureMode.failClosed,
      );
      final failOpen = DistributedRateLimitMiddleware(
        store: _FailingRateLimitStore(),
        failureMode: RateLimitFailureMode.failOpen,
      );

      final closedRes = await _invokeMiddleware(failClosed);
      expect(closedRes.nextCalled, isFalse);
      expect(closedRes.response.statusCode, equals(503));

      final openRes = await _invokeMiddleware(failOpen);
      expect(openRes.nextCalled, isTrue);
      expect(
        openRes.response.headers['X-RateLimit-Bypass'],
        equals('store-unavailable'),
      );
    });
  });
}
