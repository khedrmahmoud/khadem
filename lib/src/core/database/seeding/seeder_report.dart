/// Execution outcome for an individual [Seeder] run.
enum SeederExecutionStatus {
  /// Seeder executed cleanly.
  executed,

  /// Skipped because the active environment did not match `environments`.
  skippedEnvironment,

  /// Skipped because `runOnce` is true and history already records a run.
  skippedAlreadyRan,

  /// Skipped because `shouldRun()` returned `false`.
  skippedGuard,

  /// Simulated execution under `dryRun` mode without modifying data.
  dryRun,
}

/// Outcome record for one seeder evaluated during a seeding run.
class SeederResult {
  /// Seeder identifier (`seeder.name`).
  final String name;

  /// Outcome status for this seeder.
  final SeederExecutionStatus status;

  /// Execution duration in milliseconds.
  final int durationMs;

  /// Optional reason explaining why a seeder was skipped or dry-run.
  final String? reason;

  /// Batch number assigned when tracked, or `null` if untracked/skipped.
  final int? batch;

  /// Creates a [SeederResult].
  const SeederResult({
    required this.name,
    required this.status,
    this.durationMs = 0,
    this.reason,
    this.batch,
  });

  /// Whether the seeder actually ran its `run()` method.
  bool get didExecute => status == SeederExecutionStatus.executed;
}

/// Aggregated report returned by `SeederManager` orchestration calls.
class SeederReport {
  /// Environment active during this run.
  final String environment;

  /// Batch number associated with executed tracked runs.
  final int batch;

  /// Whether this run executed in simulation (`--dry-run`) mode.
  final bool dryRun;

  /// Ordered per-seeder evaluation results.
  final List<SeederResult> results;

  /// Total wall-clock duration for the entire run.
  final Duration totalDuration;

  /// Creates a [SeederReport].
  const SeederReport({
    required this.environment,
    required this.batch,
    required this.results,
    required this.totalDuration,
    this.dryRun = false,
  });

  /// Results for seeders that actually executed.
  List<SeederResult> get executed =>
      results.where((r) => r.status == SeederExecutionStatus.executed).toList();

  /// Results for seeders that were skipped for any reason.
  List<SeederResult> get skipped => results
      .where(
        (r) =>
            r.status == SeederExecutionStatus.skippedEnvironment ||
            r.status == SeederExecutionStatus.skippedAlreadyRan ||
            r.status == SeederExecutionStatus.skippedGuard,
      )
      .toList();

  /// Results simulated during a dry run.
  List<SeederResult> get planned =>
      results.where((r) => r.status == SeederExecutionStatus.dryRun).toList();
}

/// Current status snapshot of a registered seeder returned by `status()`.
class SeederStatus {
  /// Registered seeder name.
  final String name;

  /// Declared dependency names.
  final List<String> dependencies;

  /// Allowed environment names (empty means all environments).
  final List<String> environments;

  /// Priority tie-breaker.
  final int priority;

  /// Whether the seeder opts into `runOnce` tracking.
  final bool runOnce;

  /// Whether the seeder wraps execution in a transaction.
  final bool transactional;

  /// Whether at least one historical execution record exists.
  final bool hasRun;

  /// Latest batch number recorded for this seeder, if any.
  final int? lastBatch;

  /// Environment recorded during the latest run, if any.
  final String? lastEnvironment;

  /// UTC timestamp string from the latest run, if any.
  final DateTime? lastSeededAt;

  /// Creates a [SeederStatus] snapshot.
  const SeederStatus({
    required this.name,
    required this.dependencies,
    required this.environments,
    required this.priority,
    required this.runOnce,
    required this.transactional,
    required this.hasRun,
    this.lastBatch,
    this.lastEnvironment,
    this.lastSeededAt,
  });
}
