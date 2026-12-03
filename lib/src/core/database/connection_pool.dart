import 'dart:async';
import 'dart:collection';
import 'dart:math';

import '../../contracts/database/database_connection.dart';
import '../../support/exceptions/database_exception.dart';

/// Configuration options for a [DatabaseConnectionPool].
class ConnectionPoolConfig {
  /// Minimum number of connections retained in the pool.
  final int minSize;

  /// Maximum number of concurrent connections allowed in the pool.
  final int maxSize;

  /// Duration after which idle connections above [minSize] may be evicted.
  final Duration idleTimeout;

  /// Maximum duration [DatabaseConnectionPool.acquire] waits for a free slot.
  final Duration acquireTimeout;

  /// Optional execution timeout applied by [DatabaseConnectionPool.withConnection].
  final Duration? queryTimeout;

  /// Creates a [ConnectionPoolConfig].
  const ConnectionPoolConfig({
    this.minSize = 1,
    this.maxSize = 1,
    this.idleTimeout = const Duration(minutes: 5),
    this.acquireTimeout = const Duration(seconds: 10),
    this.queryTimeout,
  });

  /// Parses pool settings from a connection configuration map.
  ///
  /// Supports both legacy flat keys (`pool_size` / `poolSize`) and a nested
  /// `pool` map containing `min_size`, `max_size`, `idle_timeout_ms`,
  /// `acquire_timeout_ms`, and `query_timeout_ms`.
  factory ConnectionPoolConfig.fromConfig(Map<String, dynamic> config) {
    final poolMap = config['pool'] is Map
        ? Map<String, dynamic>.from(config['pool'] as Map)
        : const <String, dynamic>{};

    final legacySize = _parsePositiveInt(
      config['pool_size'] ?? config['poolSize'],
    );
    final configuredMax = _parsePositiveInt(
      poolMap['max_size'] ?? poolMap['maxSize'],
    );
    final configuredMin = _parsePositiveInt(
      poolMap['min_size'] ?? poolMap['minSize'],
    );

    final maxSize = configuredMax ?? legacySize ?? configuredMin ?? 1;
    final minSize = min(configuredMin ?? maxSize, maxSize);

    final idleMs = _parsePositiveInt(
      poolMap['idle_timeout_ms'] ?? poolMap['idleTimeoutMs'],
    );
    final acquireMs = _parsePositiveInt(
      poolMap['acquire_timeout_ms'] ?? poolMap['acquireTimeoutMs'],
    );
    final queryMs = _parsePositiveInt(
      poolMap['query_timeout_ms'] ?? poolMap['queryTimeoutMs'],
    );

    return ConnectionPoolConfig(
      minSize: max(1, minSize),
      maxSize: max(1, maxSize),
      idleTimeout: idleMs != null
          ? Duration(milliseconds: idleMs)
          : const Duration(minutes: 5),
      acquireTimeout: acquireMs != null
          ? Duration(milliseconds: acquireMs)
          : const Duration(seconds: 10),
      queryTimeout: queryMs != null ? Duration(milliseconds: queryMs) : null,
    );
  }

  static int? _parsePositiveInt(dynamic raw) {
    if (raw is int && raw > 0) return raw;
    if (raw is String) {
      final parsed = int.tryParse(raw.trim());
      if (parsed != null && parsed > 0) return parsed;
    }
    return null;
  }
}

/// Snapshot metrics describing the runtime state of a [DatabaseConnectionPool].
class ConnectionPoolStats {
  /// Pool identifier (e.g. `mysql` or `mysql:read`).
  final String name;

  /// Configured minimum pool size.
  final int minSize;

  /// Configured maximum pool size.
  final int maxSize;

  /// Total managed connection slots currently allocated.
  final int totalConnections;

  /// Connections currently leased via [DatabaseConnectionPool.acquire].
  final int activeConnections;

  /// Connections currently idle in the pool.
  final int idleConnections;

  /// Cumulative number of successful acquisitions.
  final int totalAcquired;

  /// Cumulative number of connection releases.
  final int totalReleased;

  /// Cumulative number of acquisition timeouts.
  final int totalTimeouts;

  /// Cumulative number of unhealthy connections evicted during health checks.
  final int unhealthyEvicted;

  /// Cumulative number of idle connections evicted past [ConnectionPoolConfig.idleTimeout].
  final int idleEvicted;

  /// Timestamp of the last completed health check, if any.
  final DateTime? lastHealthCheckAt;

  /// Creates a [ConnectionPoolStats].
  const ConnectionPoolStats({
    required this.name,
    required this.minSize,
    required this.maxSize,
    required this.totalConnections,
    required this.activeConnections,
    required this.idleConnections,
    required this.totalAcquired,
    required this.totalReleased,
    required this.totalTimeouts,
    required this.unhealthyEvicted,
    required this.idleEvicted,
    this.lastHealthCheckAt,
  });
}

class _PoolSlot {
  DatabaseConnection connection;
  bool inUse = false;
  DateTime lastUsedAt;

  _PoolSlot(this.connection) : lastUsedAt = DateTime.now().toUtc();
}

/// Bounded connection pool supporting health checks, idle eviction,
/// backpressure waiting, and query timeout enforcement.
class DatabaseConnectionPool {
  /// Pool name used for diagnostics and metrics.
  final String name;

  /// Pool sizing and timeout configuration.
  final ConnectionPoolConfig config;

  final List<DatabaseConnection Function()> _factories;
  final List<_PoolSlot> _slots = [];
  final Queue<Completer<_PoolSlot>> _waiters = Queue<Completer<_PoolSlot>>();

  int _factoryCursor = 0;
  int _roundRobinCursor = 0;
  int _totalAcquired = 0;
  int _totalReleased = 0;
  int _totalTimeouts = 0;
  int _unhealthyEvicted = 0;
  int _idleEvicted = 0;
  DateTime? _lastHealthCheckAt;

  /// Creates a [DatabaseConnectionPool] and seeds [ConnectionPoolConfig.minSize] connections.
  DatabaseConnectionPool({
    required this.name,
    required this.config,
    required List<DatabaseConnection Function()> factories,
  }) : _factories = List<DatabaseConnection Function()>.from(factories) {
    if (_factories.isEmpty) {
      throw DatabaseException(
        'Cannot create connection pool [$name] without at least one factory.',
      );
    }

    for (var i = 0; i < config.minSize; i++) {
      _slots.add(_PoolSlot(_createConnection()));
    }
  }

  /// Current pool statistics snapshot.
  ConnectionPoolStats get stats {
    final active = _slots.where((s) => s.inUse).length;
    return ConnectionPoolStats(
      name: name,
      minSize: config.minSize,
      maxSize: config.maxSize,
      totalConnections: _slots.length,
      activeConnections: active,
      idleConnections: _slots.length - active,
      totalAcquired: _totalAcquired,
      totalReleased: _totalReleased,
      totalTimeouts: _totalTimeouts,
      unhealthyEvicted: _unhealthyEvicted,
      idleEvicted: _idleEvicted,
      lastHealthCheckAt: _lastHealthCheckAt,
    );
  }

  /// Synchronously selects a connection using round-robin ordering.
  ///
  /// Preserves legacy `DatabaseManager.connection()` synchronous behavior while
  /// prioritizing idle slots when available.
  DatabaseConnection nextRoundRobin() {
    if (_slots.isEmpty) {
      _slots.add(_PoolSlot(_createConnection()));
    }

    if (_slots.length == 1) {
      _slots.first.lastUsedAt = DateTime.now().toUtc();
      return _slots.first.connection;
    }

    final slot = _slots[_roundRobinCursor % _slots.length];
    _roundRobinCursor = (_roundRobinCursor + 1) % _slots.length;
    slot.lastUsedAt = DateTime.now().toUtc();
    return slot.connection;
  }

  /// Acquires a healthy, exclusive connection slot or waits up to [ConnectionPoolConfig.acquireTimeout].
  Future<DatabaseConnection> acquire() async {
    // 1. Prefer an idle already-allocated slot (preferring connected slots first).
    final idleSlot = _findIdleSlot();
    if (idleSlot != null) {
      idleSlot.inUse = true;
      idleSlot.lastUsedAt = DateTime.now().toUtc();
      if (!idleSlot.connection.isConnected) {
        await idleSlot.connection.connect();
      }
      _totalAcquired++;
      return idleSlot.connection;
    }

    // 2. Grow pool up to maxSize if capacity remains.
    if (_slots.length < config.maxSize) {
      final slot = _PoolSlot(_createConnection())..inUse = true;
      _slots.add(slot);
      try {
        if (!slot.connection.isConnected) {
          await slot.connection.connect();
        }
        _totalAcquired++;
        return slot.connection;
      } catch (e) {
        _slots.remove(slot);
        rethrow;
      }
    }

    // 3. Wait in FIFO queue until a slot is released or acquireTimeout expires.
    final waiter = Completer<_PoolSlot>();
    _waiters.addLast(waiter);

    try {
      final slot = await waiter.future.timeout(config.acquireTimeout);
      if (!slot.connection.isConnected) {
        await slot.connection.connect();
      }
      _totalAcquired++;
      return slot.connection;
    } on TimeoutException {
      _waiters.remove(waiter);
      _totalTimeouts++;
      throw DatabaseException(
        'Timed out after ${config.acquireTimeout.inMilliseconds}ms acquiring connection from pool [$name] (maxSize=${config.maxSize}).',
      );
    }
  }

  /// Releases a previously acquired [connection] back to the pool.
  void release(DatabaseConnection connection) {
    final index = _slots.indexWhere((s) => identical(s.connection, connection));
    if (index == -1) {
      return;
    }

    final slot = _slots[index];
    slot.lastUsedAt = DateTime.now().toUtc();
    _totalReleased++;

    // Wake next non-completed waiter directly if one is waiting.
    while (_waiters.isNotEmpty) {
      final waiter = _waiters.removeFirst();
      if (!waiter.isCompleted) {
        slot.inUse = true;
        waiter.complete(slot);
        return;
      }
    }

    slot.inUse = false;
  }

  /// Executes [action] with an automatically acquired and released connection.
  ///
  /// When [ConnectionPoolConfig.queryTimeout] is configured, applies it as an
  /// execution deadline to [action].
  Future<T> withConnection<T>(
    Future<T> Function(DatabaseConnection connection) action,
  ) async {
    final conn = await acquire();
    try {
      final future = action(conn);
      final timeout = config.queryTimeout;
      if (timeout != null) {
        return await future.timeout(
          timeout,
          onTimeout: () => throw DatabaseException(
            'Database operation on pool [$name] exceeded query timeout of ${timeout.inMilliseconds}ms.',
          ),
        );
      }
      return await future;
    } finally {
      release(conn);
    }
  }

  /// Evicts idle connections older than [ConnectionPoolConfig.idleTimeout] while retaining [ConnectionPoolConfig.minSize].
  Future<int> evictIdle({DateTime? now}) async {
    final referenceTime = (now ?? DateTime.now()).toUtc();
    var evicted = 0;

    for (var i = _slots.length - 1; i >= 0; i--) {
      if (_slots.length <= config.minSize) {
        break;
      }
      final slot = _slots[i];
      if (slot.inUse) {
        continue;
      }
      if (referenceTime.difference(slot.lastUsedAt) >= config.idleTimeout) {
        _slots.removeAt(i);
        _idleEvicted++;
        evicted++;
        if (slot.connection.isConnected) {
          await slot.connection.disconnect();
        }
      }
    }

    return evicted;
  }

  /// Pings idle slots in the pool and replaces any broken connections.
  ///
  /// Returns `true` if all checked connections (or their replacements) are healthy.
  Future<bool> healthCheck() async {
    _lastHealthCheckAt = DateTime.now().toUtc();
    var allHealthy = true;

    for (var i = 0; i < _slots.length; i++) {
      final slot = _slots[i];
      if (slot.inUse) {
        continue;
      }

      if (!slot.connection.isConnected) {
        try {
          await slot.connection.connect();
        } catch (_) {
          allHealthy = false;
          continue;
        }
      }

      final alive = await slot.connection.ping();
      if (!alive) {
        _unhealthyEvicted++;
        await _safeDisconnect(slot.connection);
        final replacement = _createConnection();
        try {
          await replacement.connect();
          final ok = await replacement.ping();
          slot.connection = replacement;
          slot.lastUsedAt = DateTime.now().toUtc();
          if (!ok) {
            allHealthy = false;
          }
        } catch (_) {
          allHealthy = false;
        }
      }
    }

    return allHealthy;
  }

  /// Disconnects and clears all connections managed by this pool.
  Future<void> closeAll() async {
    while (_waiters.isNotEmpty) {
      final waiter = _waiters.removeFirst();
      if (!waiter.isCompleted) {
        waiter.completeError(
          DatabaseException('Connection pool [$name] is closing.'),
        );
      }
    }

    final snapshot = List<_PoolSlot>.from(_slots);
    _slots.clear();
    for (final slot in snapshot) {
      await _safeDisconnect(slot.connection);
    }
  }

  _PoolSlot? _findIdleSlot() {
    for (final slot in _slots) {
      if (!slot.inUse && slot.connection.isConnected) {
        return slot;
      }
    }
    for (final slot in _slots) {
      if (!slot.inUse) {
        return slot;
      }
    }
    return null;
  }

  DatabaseConnection _createConnection() {
    final factory = _factories[_factoryCursor % _factories.length];
    _factoryCursor = (_factoryCursor + 1) % _factories.length;
    return factory();
  }

  Future<void> _safeDisconnect(DatabaseConnection connection) async {
    try {
      await connection.disconnect();
    } catch (_) {
      // Ignore cleanup errors during eviction or shutdown.
    }
  }
}
