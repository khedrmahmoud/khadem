import 'dart:async';

import '../../contracts/cache/cache_manager_contract.dart';
import '../../contracts/database/database_connection.dart';

/// Health probe outcome status.
enum HealthStatus {
  /// Component or service is operating normally.
  healthy,

  /// Component is functional with warnings (still serves traffic).
  degraded,

  /// Component failed its probe (readiness fails with HTTP 503).
  unhealthy,
}

/// Target Kubernetes-style probe category for a [HealthCheck].
enum HealthProbeKind {
  /// Confirms the process event loop is alive (`/health/live`).
  liveness,

  /// Confirms external dependencies (DB, Redis, etc.) can serve requests (`/health/ready`).
  readiness,
}

/// Individual health check evaluation result.
class HealthCheckResult {
  /// Probe status.
  final HealthStatus status;

  /// Optional short status message.
  final String? message;

  /// Structured diagnostic metadata.
  final Map<String, Object?> details;

  /// Creates a [HealthCheckResult].
  const HealthCheckResult({
    required this.status,
    this.message,
    this.details = const {},
  });

  /// Creates a healthy result.
  const HealthCheckResult.healthy({
    String? message,
    Map<String, Object?> details = const {},
  }) : this(status: HealthStatus.healthy, message: message, details: details);

  /// Creates a degraded result.
  const HealthCheckResult.degraded({
    String? message,
    Map<String, Object?> details = const {},
  }) : this(status: HealthStatus.degraded, message: message, details: details);

  /// Creates an unhealthy result.
  const HealthCheckResult.unhealthy({
    String? message,
    Map<String, Object?> details = const {},
  }) : this(status: HealthStatus.unhealthy, message: message, details: details);
}

/// Recorded execution output of one named [HealthCheck].
class HealthCheckEntry {
  /// Probe name.
  final String name;

  /// Evaluated status.
  final HealthStatus status;

  /// Execution latency in milliseconds.
  final int latencyMs;

  /// Optional message.
  final String? message;

  /// Optional diagnostic details.
  final Map<String, Object?> details;

  /// Creates a [HealthCheckEntry].
  const HealthCheckEntry({
    required this.name,
    required this.status,
    required this.latencyMs,
    this.message,
    this.details = const {},
  });

  /// Serializes this entry to JSON.
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'status': status.name,
      'latency_ms': latencyMs,
      if (message != null) 'message': message,
      if (details.isNotEmpty) 'details': details,
    };
  }
}

/// Aggregate health check report for HTTP `/health`, `/health/live`, and `/health/ready`.
class HealthReport {
  /// Aggregate status (worst status across evaluated checks).
  final HealthStatus status;

  /// Evaluation timestamp in UTC.
  final DateTime timestamp;

  /// Process uptime in seconds.
  final int uptimeSeconds;

  /// Individual check results keyed by check name.
  final Map<String, HealthCheckEntry> checks;

  /// Creates a [HealthReport].
  const HealthReport({
    required this.status,
    required this.timestamp,
    required this.uptimeSeconds,
    required this.checks,
  });

  /// Whether the service should return HTTP `200` (`false` yields `503`).
  bool get isOk => status != HealthStatus.unhealthy;

  /// HTTP status code corresponding to [status].
  int get httpStatusCode => isOk ? 200 : 503;

  /// Serializes this report to JSON.
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'status': status.name,
      'timestamp': timestamp.toIso8601String(),
      'uptime_seconds': uptimeSeconds,
      'checks': <String, Object?>{
        for (final entry in checks.entries) entry.key: entry.value.toJson(),
      },
    };
  }
}

/// Pluggable health probe contract.
abstract interface class HealthCheck {
  /// Unique check identifier rendered in JSON output.
  String get name;

  /// Probe category (`liveness` or `readiness`).
  HealthProbeKind get probe;

  /// Maximum duration before marking this probe unhealthy.
  Duration get timeout;

  /// Executes the health probe and returns a [HealthCheckResult].
  Future<HealthCheckResult> check();
}

/// Callback-based custom [HealthCheck].
class CallbackHealthCheck implements HealthCheck {
  @override
  final String name;

  @override
  final HealthProbeKind probe;

  @override
  final Duration timeout;

  final FutureOr<HealthCheckResult> Function() _handler;

  /// Creates a [CallbackHealthCheck].
  const CallbackHealthCheck({
    required this.name,
    required FutureOr<HealthCheckResult> Function() check,
    this.probe = HealthProbeKind.readiness,
    this.timeout = const Duration(seconds: 3),
  }) : _handler = check;

  @override
  Future<HealthCheckResult> check() async => await _handler();
}

/// Readiness health check verifying database connectivity via [DatabaseConnection.ping].
class DatabaseHealthCheck implements HealthCheck {
  @override
  final String name;

  @override
  final HealthProbeKind probe = HealthProbeKind.readiness;

  @override
  final Duration timeout;

  final DatabaseConnection Function() _connectionProvider;

  /// Creates a [DatabaseHealthCheck].
  DatabaseHealthCheck({
    required DatabaseConnection Function() connection,
    this.name = 'database',
    this.timeout = const Duration(seconds: 3),
  }) : _connectionProvider = connection;

  @override
  Future<HealthCheckResult> check() async {
    final conn = _connectionProvider();
    final ok = await conn.ping();
    return ok
        ? const HealthCheckResult.healthy(message: 'Database connection alive')
        : const HealthCheckResult.unhealthy(message: 'Database ping failed');
  }
}

/// Readiness health check verifying cache driver read/write round-trip.
class CacheHealthCheck implements HealthCheck {
  @override
  final String name;

  @override
  final HealthProbeKind probe = HealthProbeKind.readiness;

  @override
  final Duration timeout;

  final ICacheManager Function() _cacheProvider;

  /// Creates a [CacheHealthCheck].
  CacheHealthCheck({
    required ICacheManager Function() cache,
    this.name = 'cache',
    this.timeout = const Duration(seconds: 3),
  }) : _cacheProvider = cache;

  @override
  Future<HealthCheckResult> check() async {
    final manager = _cacheProvider();
    final key = '__khadem_health_${DateTime.now().microsecondsSinceEpoch}';
    await manager.put(key, 'ok', const Duration(seconds: 10));
    final value = await manager.get(key);
    await manager.forget(key);
    return value == 'ok'
        ? const HealthCheckResult.healthy(message: 'Cache store responsive')
        : const HealthCheckResult.unhealthy(
            message: 'Cache store round-trip verification failed',
          );
  }
}

/// Coordinates registered liveness and readiness probes with timeout enforcement.
class HealthCheckManager {
  final List<HealthCheck> _checks = <HealthCheck>[];
  final DateTime _startedAt = DateTime.now().toUtc();

  /// Unmodifiable list of registered checks.
  List<HealthCheck> get checks => List<HealthCheck>.unmodifiable(_checks);

  /// Registers a [HealthCheck] probe.
  void register(HealthCheck check) {
    _checks.add(check);
  }

  /// Registers a callback probe shorthand.
  void registerCallback(
    String name,
    FutureOr<HealthCheckResult> Function() check, {
    HealthProbeKind probe = HealthProbeKind.readiness,
    Duration timeout = const Duration(seconds: 3),
  }) {
    register(
      CallbackHealthCheck(
        name: name,
        check: check,
        probe: probe,
        timeout: timeout,
      ),
    );
  }

  /// Evaluates liveness probes (or returns healthy process status if none registered).
  Future<HealthReport> checkLiveness() =>
      evaluate(probe: HealthProbeKind.liveness);

  /// Evaluates readiness probes.
  Future<HealthReport> checkReadiness() =>
      evaluate(probe: HealthProbeKind.readiness);

  /// Evaluates all registered probes regardless of probe category.
  Future<HealthReport> checkAll() => evaluate();

  /// Runs checks matching [probe] (or all checks when null) in parallel.
  Future<HealthReport> evaluate({HealthProbeKind? probe}) async {
    final targets = probe == null
        ? _checks
        : _checks.where((c) => c.probe == probe).toList();

    final entries = <String, HealthCheckEntry>{};
    var overall = HealthStatus.healthy;

    if (targets.isNotEmpty) {
      final results = await Future.wait(targets.map(_runSingleCheck));
      for (final entry in results) {
        entries[entry.name] = entry;
        if (entry.status == HealthStatus.unhealthy) {
          overall = HealthStatus.unhealthy;
        } else if (entry.status == HealthStatus.degraded &&
            overall == HealthStatus.healthy) {
          overall = HealthStatus.degraded;
        }
      }
    }

    final now = DateTime.now().toUtc();
    return HealthReport(
      status: overall,
      timestamp: now,
      uptimeSeconds: now.difference(_startedAt).inSeconds,
      checks: entries,
    );
  }

  Future<HealthCheckEntry> _runSingleCheck(HealthCheck check) async {
    final stopwatch = Stopwatch()..start();
    try {
      final result = await check.check().timeout(check.timeout);
      stopwatch.stop();
      return HealthCheckEntry(
        name: check.name,
        status: result.status,
        latencyMs: stopwatch.elapsedMilliseconds,
        message: result.message,
        details: result.details,
      );
    } on TimeoutException {
      stopwatch.stop();
      return HealthCheckEntry(
        name: check.name,
        status: HealthStatus.unhealthy,
        latencyMs: stopwatch.elapsedMilliseconds,
        message:
            'Health check timed out after ${check.timeout.inMilliseconds}ms',
      );
    } catch (error) {
      stopwatch.stop();
      return HealthCheckEntry(
        name: check.name,
        status: HealthStatus.unhealthy,
        latencyMs: stopwatch.elapsedMilliseconds,
        message: error.toString(),
      );
    }
  }
}
