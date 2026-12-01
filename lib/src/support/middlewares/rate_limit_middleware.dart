import '../../contracts/http/middleware_contract.dart';
import '../../core/http/request/request.dart';

/// Function that extracts a rate-limiting key (e.g. IP or user ID) from [req].
typedef RateLimitKeyExtractor = String Function(Request req);

/// Predicate that returns `true` to bypass rate limiting for [req].
typedef RateLimitSkipPredicate = bool Function(Request req);

/// A middleware that limits the number of requests per key (defaults to client
/// IP) within a specified sliding time window.
///
/// Includes bounded memory tracking ([maxTrackedKeys]) to protect against
/// memory-exhaustion attacks under distributed IP spoofing.
class RateLimitMiddleware implements Middleware {
  /// Maximum requests allowed per [window].
  final int maxRequests;

  /// Sliding window duration.
  final Duration window;

  /// Maximum distinct keys retained in memory before evicting oldest entries.
  final int maxTrackedKeys;

  /// Optional custom key extractor (defaults to `req.ip`).
  final RateLimitKeyExtractor? keyExtractor;

  /// Optional predicate to skip rate limiting for specific requests.
  final RateLimitSkipPredicate? skip;

  final _RateLimitStore _store;

  /// Creates a [RateLimitMiddleware].
  RateLimitMiddleware({
    this.maxRequests = 60,
    this.window = const Duration(minutes: 1),
    this.maxTrackedKeys = 10000,
    this.keyExtractor,
    this.skip,
  }) : _store = _RateLimitStore(window, maxTrackedKeys: maxTrackedKeys);

  @override
  MiddlewareHandler get handler => (req, res, next) async {
    if (skip != null && skip!(req)) {
      await next();
      return;
    }

    final key = keyExtractor != null ? keyExtractor!(req) : req.ip;

    if (_store.isRateLimited(key, maxRequests)) {
      final retryAfterSeconds = _store
          .getRetryAfter(key)
          .inSeconds
          .clamp(1, window.inSeconds);
      res.header('Retry-After', retryAfterSeconds.toString());
      res.header('X-RateLimit-Limit', maxRequests.toString());
      res.header('X-RateLimit-Remaining', '0');
      res.status(429).sendJson({
        'error': 'Too Many Requests',
        'message': 'You have exceeded the rate limit.',
        'retry_after': retryAfterSeconds,
      });
      return;
    }

    _store.increment(key);

    final remaining = (maxRequests - _store.getRequestCount(key)).clamp(
      0,
      maxRequests,
    );
    final reset = _store.getResetTime(key).millisecondsSinceEpoch ~/ 1000;

    res.header('X-RateLimit-Limit', maxRequests.toString());
    res.header('X-RateLimit-Remaining', remaining.toString());
    res.header('X-RateLimit-Reset', reset.toString());

    await next();
  };

  @override
  String get name => 'RateLimit';

  @override
  MiddlewarePriority get priority => MiddlewarePriority.global;
}

class _RateLimitStore {
  final Duration window;
  final int maxTrackedKeys;
  final Map<String, List<DateTime>> _requests = {};
  DateTime _lastCleanup = DateTime.now();

  _RateLimitStore(this.window, {this.maxTrackedKeys = 10000});

  bool isRateLimited(String key, int maxRequests) {
    _cleanupIfNeeded();

    final timestamps = _requests[key];
    if (timestamps == null) {
      return false;
    }

    final windowStart = DateTime.now().subtract(window);
    final valid = timestamps
        .where((time) => time.isAfter(windowStart))
        .toList();

    if (valid.isEmpty) {
      _requests.remove(key);
      return false;
    }

    _requests[key] = valid;
    return valid.length >= maxRequests;
  }

  void increment(String key) {
    if (!_requests.containsKey(key)) {
      if (_requests.length >= maxTrackedKeys && _requests.isNotEmpty) {
        _evictOldest();
      }
      _requests[key] = [];
    }
    _requests[key]!.add(DateTime.now());
  }

  int getRequestCount(String key) {
    return _requests[key]?.length ?? 0;
  }

  DateTime getResetTime(String key) {
    final timestamps = _requests[key];
    if (timestamps == null || timestamps.isEmpty) {
      return DateTime.now().add(window);
    }
    return timestamps.first.add(window);
  }

  Duration getRetryAfter(String key) {
    final diff = getResetTime(key).difference(DateTime.now());
    return diff.isNegative ? Duration.zero : diff;
  }

  void _evictOldest() {
    if (_requests.isEmpty) {
      return;
    }
    _requests.remove(_requests.keys.first);
  }

  void _cleanupIfNeeded() {
    final now = DateTime.now();
    if (now.difference(_lastCleanup).inMinutes >= 1) {
      final windowStart = now.subtract(window);
      _requests.removeWhere((key, times) {
        times.removeWhere((time) => !time.isAfter(windowStart));
        return times.isEmpty;
      });
      _lastCleanup = now;
    }
  }
}
