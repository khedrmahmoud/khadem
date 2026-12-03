import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';

import '../../contracts/cache/cache_driver.dart';
import '../../contracts/cache/cache_manager_contract.dart';
import '../../contracts/http/rate_limit_store.dart';

/// Bounded in-memory sliding-window log implementation of [RateLimitStore].
class InMemoryRateLimitStore implements RateLimitStore {
  /// Maximum distinct keys retained in memory before evicting oldest entries.
  final int maxTrackedKeys;

  final Map<String, List<DateTime>> _requests = {};
  DateTime _lastCleanup = DateTime.now();

  /// Creates an [InMemoryRateLimitStore].
  InMemoryRateLimitStore({this.maxTrackedKeys = 10000});

  @override
  Future<RateLimitDecision> consume({
    required String key,
    required int maxRequests,
    required Duration window,
    int cost = 1,
  }) async {
    final now = DateTime.now();
    _cleanupIfNeeded(now, window);

    final windowStart = now.subtract(window);
    final entries = (_requests[key] ?? <DateTime>[])
        .where((t) => t.isAfter(windowStart))
        .toList();

    final oldest = entries.isNotEmpty ? entries.first : now;
    final resetAt = oldest.add(window);

    if (entries.length + cost > maxRequests) {
      _requests[key] = entries;
      final retry = resetAt.difference(now);
      return RateLimitDecision(
        allowed: false,
        limit: maxRequests,
        remaining: 0,
        resetAt: resetAt,
        retryAfter: retry.isNegative ? Duration.zero : retry,
      );
    }

    if (!_requests.containsKey(key) &&
        _requests.length >= maxTrackedKeys &&
        _requests.isNotEmpty) {
      _requests.remove(_requests.keys.first);
    }

    for (var i = 0; i < cost; i++) {
      entries.add(now);
    }
    _requests[key] = entries;

    final remaining = math.max(0, maxRequests - entries.length);
    return RateLimitDecision(
      allowed: true,
      limit: maxRequests,
      remaining: remaining,
      resetAt: entries.first.add(window),
      retryAfter: Duration.zero,
    );
  }

  @override
  Future<void> reset(String key) async {
    _requests.remove(key);
  }

  void _cleanupIfNeeded(DateTime now, Duration window) {
    if (now.difference(_lastCleanup).inMinutes < 1) {
      return;
    }
    final windowStart = now.subtract(window);
    _requests.removeWhere((_, times) {
      times.removeWhere((t) => !t.isAfter(windowStart));
      return times.isEmpty;
    });
    _lastCleanup = now;
  }
}

/// Distributed sliding-window counter [RateLimitStore] backed by any
/// [CacheDriver] (such as `RedisCacheDriver`) or [ICacheManager].
///
/// Uses dual epoch-bucketed counters (`current` + weighted `previous`) to
/// prevent boundary-burst spikes and avoid stale keys without TTLs.
class CacheRateLimitStore implements RateLimitStore {
  final Future<dynamic> Function(String key) _get;
  final Future<bool> Function(String key, dynamic value, Duration ttl) _add;
  final Future<int> Function(String key, int amount) _increment;
  final Future<void> Function(String key) _forget;

  /// Key namespace prefix in the cache backend.
  final String keyPrefix;

  /// Optional clock override for deterministic testing.
  final DateTime Function() _now;

  /// Creates a [CacheRateLimitStore] backed by a [CacheDriver] (e.g., Redis).
  CacheRateLimitStore.driver(
    CacheDriver driver, {
    this.keyPrefix = 'khadem:rl',
    DateTime Function()? clock,
  }) : _get = driver.get,
       _add = driver.add,
       _increment = driver.increment,
       _forget = driver.forget,
       _now = clock ?? DateTime.now;

  /// Creates a [CacheRateLimitStore] backed by an [ICacheManager].
  CacheRateLimitStore.manager(
    ICacheManager manager, {
    this.keyPrefix = 'khadem:rl',
    DateTime Function()? clock,
  }) : _get = manager.get,
       _add = manager.add,
       _increment = manager.increment,
       _forget = manager.forget,
       _now = clock ?? DateTime.now;

  @override
  Future<RateLimitDecision> consume({
    required String key,
    required int maxRequests,
    required Duration window,
    int cost = 1,
  }) async {
    final now = _now().toUtc();
    final windowMs = math.max(1, window.inMilliseconds);
    final nowMs = now.millisecondsSinceEpoch;
    final currentBucket = nowMs ~/ windowMs;
    final prevBucket = currentBucket - 1;
    final elapsedMs = nowMs - (currentBucket * windowMs);
    final resetAt = DateTime.fromMillisecondsSinceEpoch(
      (currentBucket + 1) * windowMs,
      isUtc: true,
    );

    final hashedKey = _hashKey(key);
    final currentKey = '$keyPrefix:$hashedKey:$currentBucket';
    final prevKey = '$keyPrefix:$hashedKey:$prevBucket';

    // Ensure current window key exists with TTL = 2 * window so previous window
    // data remains readable during the next window for sliding estimation.
    await _add(currentKey, 0, window * 2);

    final prevRaw = await _get(prevKey);
    final prevCount = _parseCount(prevRaw);
    final prevWeight = (windowMs - elapsedMs) / windowMs;
    final weightedPrev = (prevCount * prevWeight).floor();

    final currentRaw = await _get(currentKey);
    final currentCount = _parseCount(currentRaw);

    if (weightedPrev + currentCount + cost > maxRequests) {
      final retry = resetAt.difference(now);
      return RateLimitDecision(
        allowed: false,
        limit: maxRequests,
        remaining: 0,
        resetAt: resetAt,
        retryAfter: retry.isNegative ? Duration.zero : retry,
      );
    }

    final updatedCurrent = await _increment(currentKey, cost);
    final totalEstimated = weightedPrev + updatedCurrent;

    if (totalEstimated > maxRequests) {
      final retry = resetAt.difference(now);
      return RateLimitDecision(
        allowed: false,
        limit: maxRequests,
        remaining: 0,
        resetAt: resetAt,
        retryAfter: retry.isNegative ? Duration.zero : retry,
      );
    }

    return RateLimitDecision(
      allowed: true,
      limit: maxRequests,
      remaining: math.max(0, maxRequests - totalEstimated),
      resetAt: resetAt,
      retryAfter: Duration.zero,
    );
  }

  @override
  Future<void> reset(String key) async {
    final nowMs = _now().toUtc().millisecondsSinceEpoch;
    final hashedKey = _hashKey(key);
    // Best-effort clear across common 1m/1h windows is handled by key expiry;
    // reset removes direct unbucketed key if used or current 1m bucket.
    final bucket1m = nowMs ~/ const Duration(minutes: 1).inMilliseconds;
    await _forget('$keyPrefix:$hashedKey:$bucket1m');
    await _forget('$keyPrefix:$hashedKey:${bucket1m - 1}');
  }

  static String _hashKey(String rawKey) {
    return sha256.convert(utf8.encode(rawKey)).toString().substring(0, 24);
  }

  static int _parseCount(dynamic raw) {
    if (raw == null) return 0;
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    return int.tryParse(raw.toString()) ?? 0;
  }
}
