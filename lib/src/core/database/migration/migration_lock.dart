import 'dart:async';
import 'dart:math';

import '../../../contracts/database/database_connection.dart';
import '../../../support/exceptions/database_exception.dart';
import '../database_drivers/mysql/mysql_connection.dart';
import '../database_drivers/postgres/postgres_driver.dart';
import '../utils/database_identifier.dart';

/// Exception thrown when an advisory migration lock cannot be acquired in time.
class AdvisoryLockException extends DatabaseException {
  /// Name of the advisory lock that timed out or could not be acquired.
  final String lockName;

  /// Creates an [AdvisoryLockException].
  AdvisoryLockException(super.message, {required this.lockName, super.details});
}

/// Distributed/multi-process advisory lock manager for database migrations.
///
/// Uses native `GET_LOCK` / `RELEASE_LOCK` on MySQL connections and an atomic
/// lease table (`khadem_migration_locks`) with stale-lease recovery on SQLite
/// and other drivers so concurrent containers cannot corrupt schema migrations.
class MigrationLock {
  /// Default table used for lease-based fallback locks.
  static const String lockTable = 'khadem_migration_locks';

  final DatabaseConnection _connection;

  /// Validated lock identifier.
  final String lockName;

  /// Maximum duration to wait while attempting to acquire the lock.
  final Duration timeout;

  /// Lease TTL before a crashed worker's lock can be safely reclaimed.
  final Duration leaseDuration;

  /// Delay between retry attempts when contending for a lease lock.
  final Duration retryInterval;

  final String _ownerToken;
  bool _held = false;
  int _reentrantDepth = 0;

  /// Creates a [MigrationLock] bound to [_connection].
  MigrationLock(
    this._connection, {
    String lockName = 'khadem_migrations',
    this.timeout = const Duration(seconds: 10),
    this.leaseDuration = const Duration(minutes: 5),
    this.retryInterval = const Duration(milliseconds: 50),
    String? ownerToken,
  }) : lockName = DatabaseIdentifier.validateLockName(lockName),
       _ownerToken = ownerToken ?? _generateOwnerToken();

  /// Whether this lock instance currently holds the advisory lock.
  bool get isHeld => _held;

  /// Unique owner identifier for this lock instance.
  String get ownerToken => _ownerToken;

  /// Executes [action] while holding the advisory lock.
  ///
  /// Re-entrant calls within the same [MigrationLock] instance increment an
  /// internal depth counter and keep the lock held until the outermost call
  /// completes.
  Future<R> runLocked<R>(Future<R> Function() action) async {
    await acquire();
    try {
      return await action();
    } finally {
      await release();
    }
  }

  /// Acquires the advisory lock or throws [AdvisoryLockException] on timeout.
  Future<void> acquire() async {
    if (_held) {
      _reentrantDepth++;
      return;
    }

    if (!_connection.isConnected) {
      await _connection.connect();
    }

    if (_connection is MySQLConnection) {
      await _acquireMySqlLock();
      _held = true;
      _reentrantDepth = 1;
      return;
    }

    if (_connection is PostgreSQLConnection) {
      await _acquirePostgresLock();
      _held = true;
      _reentrantDepth = 1;
      return;
    }

    await _acquireTableLeaseLock();
    _held = true;
    _reentrantDepth = 1;
  }

  /// Releases the advisory lock if held by this instance.
  Future<void> release() async {
    if (!_held) {
      return;
    }

    if (_reentrantDepth > 1) {
      _reentrantDepth--;
      return;
    }

    try {
      if (_connection is MySQLConnection) {
        await _connection.execute('SELECT RELEASE_LOCK(?) AS released', [
          lockName,
        ]);
      } else if (_connection is PostgreSQLConnection) {
        await _connection.execute(
          'SELECT pg_advisory_unlock(hashtext(?)::bigint) AS released',
          [lockName],
        );
      } else {
        await _connection.execute(
          'DELETE FROM $lockTable WHERE lock_key = ? AND owner_token = ?',
          [lockName, _ownerToken],
        );
      }
    } finally {
      _held = false;
      _reentrantDepth = 0;
    }
  }

  Future<void> _acquireMySqlLock() async {
    final timeoutSeconds = max(0, timeout.inSeconds);
    final result = await _connection.execute(
      'SELECT GET_LOCK(?, ?) AS acquired',
      [lockName, timeoutSeconds],
    );

    final acquiredValue = result.data.isNotEmpty
        ? (result.data.first['acquired'] ?? result.data.first.values.first)
        : 0;

    if (acquiredValue != 1 && acquiredValue != true) {
      throw AdvisoryLockException(
        'Timed out after ${timeout.inMilliseconds}ms waiting for MySQL advisory lock "$lockName".',
        lockName: lockName,
      );
    }
  }

  Future<void> _acquirePostgresLock() async {
    final deadline = DateTime.now().toUtc().add(timeout);

    while (true) {
      final result = await _connection.execute(
        'SELECT pg_try_advisory_lock(hashtext(?)::bigint) AS acquired',
        [lockName],
      );

      final acquiredValue =
          result.data is List && (result.data as List).isNotEmpty
          ? ((result.data as List).first['acquired'] ??
                ((result.data as List).first as Map).values.first)
          : false;

      if (acquiredValue == true || acquiredValue == 1) {
        return;
      }

      if (!DateTime.now().toUtc().isBefore(deadline)) {
        throw AdvisoryLockException(
          'Timed out after ${timeout.inMilliseconds}ms waiting for PostgreSQL advisory lock "$lockName".',
          lockName: lockName,
        );
      }
      await Future<void>.delayed(retryInterval);
    }
  }

  Future<void> _acquireTableLeaseLock() async {
    await _ensureLockTable();
    final deadline = DateTime.now().toUtc().add(timeout);

    while (true) {
      final now = DateTime.now().toUtc();
      final expiresAt = now.add(leaseDuration);

      // Reclaim expired leases from crashed processes before inserting.
      await _connection.execute(
        'DELETE FROM $lockTable WHERE lock_key = ? AND expires_at < ?',
        [lockName, now.toIso8601String()],
      );

      try {
        await _connection.execute(
          'INSERT INTO $lockTable (lock_key, owner_token, acquired_at, expires_at) VALUES (?, ?, ?, ?)',
          [
            lockName,
            _ownerToken,
            now.toIso8601String(),
            expiresAt.toIso8601String(),
          ],
        );
        return;
      } catch (error) {
        if (!DateTime.now().toUtc().isBefore(deadline)) {
          throw AdvisoryLockException(
            'Timed out after ${timeout.inMilliseconds}ms waiting for migration lock "$lockName".',
            lockName: lockName,
            details: error.toString(),
          );
        }
        await Future<void>.delayed(retryInterval);
      }
    }
  }

  Future<void> _ensureLockTable() async {
    await _connection.execute(
      'CREATE TABLE IF NOT EXISTS $lockTable ('
      'lock_key VARCHAR(64) PRIMARY KEY, '
      'owner_token VARCHAR(128) NOT NULL, '
      'acquired_at VARCHAR(64) NOT NULL, '
      'expires_at VARCHAR(64) NOT NULL'
      ')',
    );
  }

  static String _generateOwnerToken() {
    final random = Random();
    final timestamp = DateTime.now().toUtc().microsecondsSinceEpoch;
    final entropy = random.nextInt(0x7fffffff);
    return 'lock_${timestamp}_$entropy';
  }
}
