import 'dart:async';

import 'package:khadem/src/application/khadem.dart';

import '../../../contracts/database/seeder.dart';
import '../../logging/logger.dart';
import '../database.dart';
import '../seeding/seeder_context.dart';
import '../seeding/seeder_dependency_resolver.dart';
import '../seeding/seeder_exceptions.dart';
import '../seeding/seeder_report.dart';
import '../seeding/seeder_tracker.dart';

export '../seeding/fake_data.dart';
export '../seeding/model_factory.dart';
export '../seeding/seeder_context.dart';
export '../seeding/seeder_dependency_resolver.dart';
export '../seeding/seeder_exceptions.dart';
export '../seeding/seeder_report.dart';
export '../seeding/seeder_tracker.dart';

/// Orchestrates database and application seeders with topological dependency
/// resolution, environment guards, idempotent `runOnce` tracking,
/// transactional execution, dry-run planning, and nested `call()` composition.
class SeederManager {
  final DatabaseManager? _databaseOverride;
  final Logger? _loggerOverride;
  final String? _environmentOverride;
  final List<Seeder> _seeders = [];

  /// Creates a [SeederManager].
  ///
  /// When [database], [logger], or [environment] are omitted, dependencies are
  /// resolved lazily from [Khadem] so existing container setups continue working
  /// unchanged.
  SeederManager({
    DatabaseManager? database,
    Logger? logger,
    String? environment,
  }) : _databaseOverride = database,
       _loggerOverride = logger,
       _environmentOverride = environment;

  /// Immutable snapshot of all registered seeders.
  List<Seeder> get registeredSeeders => List.unmodifiable(_seeders);

  /// Registers a single [seeder] (avoiding duplicate registration of the same
  /// runtime type).
  void register(Seeder seeder) {
    final alreadyRegistered = _seeders.any(
      (existing) => existing.runtimeType == seeder.runtimeType,
    );
    if (!alreadyRegistered) {
      _seeders.add(seeder);
    }
  }

  /// Registers all [seeders] sequentially via [register].
  void registerAll(List<Seeder> seeders) {
    for (final seeder in seeders) {
      register(seeder);
    }
  }

  /// Removes all registered seeders from this manager.
  void clearRegistered() {
    _seeders.clear();
  }

  /// Runs all registered seeders in dependency order and returns a detailed
  /// [SeederReport].
  ///
  /// - [environment] overrides the active environment name.
  /// - [force] bypasses `environments` restrictions and re-runs `runOnce`
  ///   seeders.
  /// - [dryRun] resolves the plan and evaluates guards without executing `run()`
  ///   or persisting tracking records.
  /// - [fresh] clears historical tracking records before running.
  Future<SeederReport> runAll({
    String? environment,
    bool force = false,
    bool dryRun = false,
    bool fresh = false,
  }) async {
    final ordered = SeederDependencyResolver.resolveAll(_seeders);
    return _executePlan(
      ordered,
      environment: environment,
      force: force,
      dryRun: dryRun,
      fresh: fresh,
    );
  }

  /// Runs the registered seeder matching [name] (along with its transitive
  /// dependencies unless [withDependencies] is `false`).
  ///
  /// Throws [SeederNotFoundException] when no registered seeder matches [name].
  Future<SeederReport> run(
    String name, {
    String? environment,
    bool force = false,
    bool dryRun = false,
    bool fresh = false,
    bool withDependencies = true,
  }) async {
    final target = _findByName(name);
    final plan = withDependencies
        ? SeederDependencyResolver.resolveTarget(target, _seeders)
        : <Seeder>[target];

    return _executePlan(
      plan,
      environment: environment,
      force: force,
      dryRun: dryRun,
      fresh: fresh,
    );
  }

  /// Runs a registered seeder by its Dart type [T] (along with dependencies).
  Future<SeederReport> runByType<T extends Seeder>({
    String? environment,
    bool force = false,
    bool dryRun = false,
    bool fresh = false,
    bool withDependencies = true,
  }) async {
    final index = _seeders.indexWhere((s) => s is T);
    if (index == -1) {
      throw SeederNotFoundException('$T');
    }
    final target = _seeders[index];
    final plan = withDependencies
        ? SeederDependencyResolver.resolveTarget(target, _seeders)
        : <Seeder>[target];

    return _executePlan(
      plan,
      environment: environment,
      force: force,
      dryRun: dryRun,
      fresh: fresh,
    );
  }

  /// Returns status metadata for every registered seeder (ordered by dependency
  /// graph) including historical tracking information when a database is
  /// available.
  Future<List<SeederStatus>> status() async {
    final ordered = SeederDependencyResolver.resolveAll(_seeders);
    final tracker = _resolveTrackerIfReady();
    final history = tracker != null
        ? await tracker.latestBySeeder()
        : const <String, SeederRecord>{};

    return ordered.map((seeder) {
      final record = history[seeder.name];
      return SeederStatus(
        name: seeder.name,
        dependencies: seeder.dependsOn.map(_typeNameFor).toList(),
        environments: List.unmodifiable(seeder.environments),
        priority: seeder.priority,
        runOnce: seeder.runOnce,
        transactional: seeder.transactional,
        hasRun: record != null,
        lastBatch: record?.batch,
        lastEnvironment: record?.environment,
        lastSeededAt: record?.seededAt,
      );
    }).toList();
  }

  /// Clears persisted execution history for [name] (or all seeders when `null`).
  Future<void> clearHistory({String? name}) async {
    final tracker = _resolveTrackerIfReady();
    if (tracker == null) {
      return;
    }
    await tracker.clear(name: name);
  }

  Future<SeederReport> _executePlan(
    List<Seeder> plan, {
    required bool force,
    required bool dryRun,
    required bool fresh,
    String? environment,
  }) async {
    final activeEnv = _resolveEnvironment(environment);
    final db = _resolveDatabaseIfReady();
    final tracker = db != null ? SeederTracker(db) : null;
    final runStopwatch = Stopwatch()..start();

    if (fresh && !dryRun && tracker != null) {
      _logInfo('🧹 Clearing seeder tracking history...');
      await tracker.clear();
    }

    final batch = (!dryRun && tracker != null)
        ? await tracker.nextBatchNumber()
        : 0;
    final history = (!dryRun && tracker != null)
        ? await tracker.latestBySeeder()
        : (tracker != null
              ? await tracker.latestBySeeder()
              : const <String, SeederRecord>{});

    final results = <SeederResult>[];
    final executedInRun = <Type>{};
    var transactionDepth = 0;

    Future<void> runSingle(
      Seeder seeder, {
      required bool recordTopLevelResult,
    }) async {
      if (executedInRun.contains(seeder.runtimeType)) {
        return;
      }

      if (!force &&
          seeder.environments.isNotEmpty &&
          !_matchesEnvironment(activeEnv, seeder.environments)) {
        if (recordTopLevelResult) {
          results.add(
            SeederResult(
              name: seeder.name,
              status: SeederExecutionStatus.skippedEnvironment,
              reason:
                  'Environment "$activeEnv" not in allowed list ${seeder.environments}.',
            ),
          );
        }
        _logInfo(
          '⏭️ Skipping ${seeder.name} (environment "$activeEnv" does not match ${seeder.environments})',
        );
        return;
      }

      if (!force && seeder.runOnce && history.containsKey(seeder.name)) {
        if (recordTopLevelResult) {
          results.add(
            SeederResult(
              name: seeder.name,
              status: SeederExecutionStatus.skippedAlreadyRan,
              reason: 'Already ran (runOnce = true).',
              batch: history[seeder.name]?.batch,
            ),
          );
        }
        _logInfo('⏭️ Skipping ${seeder.name} (already seeded)');
        return;
      }

      final context = DefaultSeederContext(
        environment: activeEnv,
        database: db,
        logInfo: _logInfo,
        logWarning: _logWarning,
        onCall: (child) => _runNestedChild(
          child,
          runSingle: runSingle,
          executedInRun: executedInRun,
        ),
        onCallByType: (type) async {
          final registered = _seeders.firstWhere(
            (s) => s.runtimeType == type,
            orElse: () => throw SeederNotFoundException('$type'),
          );
          await _runNestedChild(
            registered,
            runSingle: runSingle,
            executedInRun: executedInRun,
          );
        },
      );

      seeder.attachContext(context);
      try {
        final allowedByGuard = await seeder.shouldRun();
        if (!allowedByGuard) {
          if (recordTopLevelResult) {
            results.add(
              SeederResult(
                name: seeder.name,
                status: SeederExecutionStatus.skippedGuard,
                reason: 'shouldRun() returned false.',
              ),
            );
          }
          _logInfo('⏭️ Skipping ${seeder.name} (guard condition false)');
          return;
        }

        if (dryRun) {
          if (recordTopLevelResult) {
            results.add(
              SeederResult(
                name: seeder.name,
                status: SeederExecutionStatus.dryRun,
                reason: 'Planned execution.',
              ),
            );
          }
          _logInfo('🔍 [Dry-Run] Would execute seeder: ${seeder.name}');
          executedInRun.add(seeder.runtimeType);
          return;
        }

        _logInfo('🌱 Running seeder: ${seeder.name}');
        final sw = Stopwatch()..start();

        if (seeder.transactional && db != null && transactionDepth == 0) {
          transactionDepth++;
          try {
            await db.connection().transaction(() async {
              await seeder.run();
            });
          } finally {
            transactionDepth--;
          }
        } else {
          await seeder.run();
        }

        sw.stop();
        executedInRun.add(seeder.runtimeType);

        if (tracker != null && seeder.runOnce) {
          await tracker.recordExecution(
            name: seeder.name,
            batch: batch,
            environment: activeEnv,
            durationMs: sw.elapsedMilliseconds,
          );
        }

        if (recordTopLevelResult) {
          results.add(
            SeederResult(
              name: seeder.name,
              status: SeederExecutionStatus.executed,
              durationMs: sw.elapsedMilliseconds,
              batch: seeder.runOnce ? batch : null,
            ),
          );
        }

        _logInfo('✅ Seeded ${seeder.name} (${sw.elapsedMilliseconds}ms)');
      } finally {
        seeder.detachContext();
      }
    }

    for (final seeder in plan) {
      await runSingle(seeder, recordTopLevelResult: true);
    }

    runStopwatch.stop();
    return SeederReport(
      environment: activeEnv,
      batch: batch,
      dryRun: dryRun,
      results: results,
      totalDuration: runStopwatch.elapsed,
    );
  }

  Future<void> _runNestedChild(
    Seeder child, {
    required Future<void> Function(
      Seeder seeder, {
      required bool recordTopLevelResult,
    })
    runSingle,
    required Set<Type> executedInRun,
  }) async {
    for (final depType in child.dependsOn) {
      if (executedInRun.contains(depType)) continue;
      final dep = _seeders.firstWhere(
        (s) => s.runtimeType == depType,
        orElse: () => throw SeederDependencyException(
          'Nested seeder "${child.name}" depends on unregistered seeder "$depType".',
        ),
      );
      await _runNestedChild(
        dep,
        runSingle: runSingle,
        executedInRun: executedInRun,
      );
    }

    await runSingle(child, recordTopLevelResult: false);
  }

  Seeder _findByName(String name) {
    final normalized = name.trim();
    return _seeders.firstWhere(
      (s) => s.name == normalized,
      orElse: () => throw SeederNotFoundException(normalized),
    );
  }

  String _typeNameFor(Type type) {
    final match = _seeders.where((s) => s.runtimeType == type);
    return match.isNotEmpty ? match.first.name : '$type';
  }

  bool _matchesEnvironment(String activeEnv, List<String> allowed) {
    final normalizedActive = activeEnv.trim().toLowerCase();
    return allowed.any((e) => e.trim().toLowerCase() == normalizedActive);
  }

  String _resolveEnvironment(String? override) {
    if (override != null && override.trim().isNotEmpty) {
      return override.trim();
    }
    if (_environmentOverride != null &&
        _environmentOverride.trim().isNotEmpty) {
      return _environmentOverride.trim();
    }
    try {
      final envValue = Khadem.config.get<String?>('app.env');
      if (envValue != null && envValue.trim().isNotEmpty) {
        return envValue.trim();
      }
    } catch (_) {
      // Container may not have ConfigInterface registered in standalone unit tests.
    }
    try {
      return Khadem.env.getOrDefault('APP_ENV', 'development');
    } catch (_) {
      return 'development';
    }
  }

  DatabaseManager? _resolveDatabaseIfReady() {
    if (_databaseOverride != null) {
      return _databaseOverride;
    }
    try {
      final db = Khadem.db;
      // Trigger default connection resolution lazily; if unconfigured in a pure
      // in-memory seeder unit test without DB config, treat as no-DB mode.
      db.connection();
      return db;
    } catch (_) {
      return null;
    }
  }

  SeederTracker? _resolveTrackerIfReady() {
    final db = _resolveDatabaseIfReady();
    return db != null ? SeederTracker(db) : null;
  }

  void _logInfo(String message) {
    if (_loggerOverride != null) {
      _loggerOverride.info(message);
      return;
    }
    try {
      Khadem.logger.info(message);
    } catch (_) {
      // Logging is optional when running isolated unit tests without Khadem boot.
    }
  }

  void _logWarning(String message) {
    if (_loggerOverride != null) {
      _loggerOverride.warning(message);
      return;
    }
    try {
      Khadem.logger.warning(message);
    } catch (_) {
      // Logging is optional when running isolated unit tests without Khadem boot.
    }
  }
}
