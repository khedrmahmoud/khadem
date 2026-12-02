import 'dart:async';

import '../../contracts/http/middleware_contract.dart';
import '../../contracts/http/rate_limit_store.dart';
import '../../core/http/request/request.dart';
import '../rate_limit/rate_limit_stores.dart';

/// Strategy applied when a distributed [RateLimitStore] fails (e.g., Redis
/// connection outage).
enum RateLimitFailureMode {
  /// Fall back transparently to a bounded in-memory rate-limit store.
  fallbackToMemory,

  /// Allow requests through when the backend store is unreachable.
  failOpen,

  /// Reject requests with `503 Service Unavailable` when the backend fails.
  failClosed,
}

/// Function extracting a rate-limiting key from [req].
typedef DistributedRateLimitKeyExtractor =
    FutureOr<String> Function(Request req);

/// Predicate returning `true` to bypass rate limiting for [req].
typedef DistributedRateLimitSkip = FutureOr<bool> Function(Request req);

/// Production-ready rate-limiting middleware backed by any [RateLimitStore]
/// (including Redis via `CacheRateLimitStore`) with configurable resilience
/// behavior on store outages.
class DistributedRateLimitMiddleware implements Middleware {
  /// Primary rate-limit backend store.
  final RateLimitStore store;

  /// Maximum requests allowed within [window].
  final int maxRequests;

  /// Sliding quota window duration.
  final Duration window;

  /// Optional key extractor (defaults to `req.ip`).
  final DistributedRateLimitKeyExtractor? keyExtractor;

  /// Optional predicate to bypass rate limiting.
  final DistributedRateLimitSkip? skip;

  /// Behavior when [store] throws an error.
  final RateLimitFailureMode failureMode;

  final InMemoryRateLimitStore _fallbackStore;

  /// Creates a [DistributedRateLimitMiddleware].
  DistributedRateLimitMiddleware({
    required this.store,
    this.maxRequests = 60,
    this.window = const Duration(minutes: 1),
    this.keyExtractor,
    this.skip,
    this.failureMode = RateLimitFailureMode.fallbackToMemory,
    InMemoryRateLimitStore? fallbackStore,
  }) : _fallbackStore = fallbackStore ?? InMemoryRateLimitStore();

  @override
  MiddlewareHandler get handler => (req, res, next) async {
    if (skip != null && await skip!(req)) {
      await next();
      return;
    }

    final key = keyExtractor != null ? await keyExtractor!(req) : req.ip;

    final decision = await _consumeWithPolicy(key);
    if (decision == null) {
      if (failureMode == RateLimitFailureMode.failOpen) {
        res.header('X-RateLimit-Bypass', 'store-unavailable');
        await next();
      } else {
        res.status(503).sendJson({
          'error': 'Service Unavailable',
          'message': 'Rate limiting backend unavailable.',
        });
      }
      return;
    }

    final resetEpoch = decision.resetAt.millisecondsSinceEpoch ~/ 1000;
    res.header('X-RateLimit-Limit', decision.limit.toString());
    res.header('X-RateLimit-Remaining', decision.remaining.toString());
    res.header('X-RateLimit-Reset', resetEpoch.toString());

    if (!decision.allowed) {
      final retrySeconds = decision.retryAfter.inSeconds < 1
          ? 1
          : decision.retryAfter.inSeconds;
      res.header('Retry-After', retrySeconds.toString());
      res.status(429).sendJson({
        'error': 'Too Many Requests',
        'message': 'You have exceeded the rate limit.',
        'retry_after': retrySeconds,
      });
      return;
    }

    await next();
  };

  Future<RateLimitDecision?> _consumeWithPolicy(String key) async {
    try {
      return await store.consume(
        key: key,
        maxRequests: maxRequests,
        window: window,
      );
    } on Object {
      switch (failureMode) {
        case RateLimitFailureMode.fallbackToMemory:
          return _fallbackStore.consume(
            key: key,
            maxRequests: maxRequests,
            window: window,
          );
        case RateLimitFailureMode.failOpen:
        case RateLimitFailureMode.failClosed:
          return null;
      }
    }
  }

  @override
  String get name => 'DistributedRateLimit';

  @override
  MiddlewarePriority get priority => MiddlewarePriority.global;
}
