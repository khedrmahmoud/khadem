/// Result of consuming a quota unit from a [RateLimitStore].
class RateLimitDecision {
  /// Whether the request is permitted under the configured quota.
  final bool allowed;

  /// Configured maximum requests per window.
  final int limit;

  /// Remaining requests in the current window (`0` when throttled).
  final int remaining;

  /// Timestamp when the current quota window resets.
  final DateTime resetAt;

  /// Recommended wait duration before retrying when [allowed] is `false`.
  final Duration retryAfter;

  /// Creates a [RateLimitDecision].
  const RateLimitDecision({
    required this.allowed,
    required this.limit,
    required this.remaining,
    required this.resetAt,
    required this.retryAfter,
  });
}

/// Contract for local or distributed rate-limiting storage backends
/// (e.g., Redis, Memcached, or bounded in-memory stores).
abstract interface class RateLimitStore {
  /// Consumes [cost] quota units for [key] within [window] capped at
  /// [maxRequests], returning the resulting [RateLimitDecision].
  Future<RateLimitDecision> consume({
    required String key,
    required int maxRequests,
    required Duration window,
    int cost = 1,
  });

  /// Clears stored rate-limit counters for [key].
  Future<void> reset(String key);
}
