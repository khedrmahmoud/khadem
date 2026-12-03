import 'database_connection.dart';
import 'query_builder_interface.dart';

/// Execution context injected into a [Seeder] while it runs.
///
/// Provides database access, batch insertion/upsert helpers, nested seeder
/// invocation, table cleanup utilities, and structured logging without coupling
/// the contracts layer to concrete framework implementations.
abstract interface class SeederExecutionContext {
  /// Active target environment name (e.g. `'development'`, `'production'`).
  String get environment;

  /// Active default database connection, or `null` when running without a DB.
  DatabaseConnection? get connection;

  /// Returns a query builder scoped to [tableName] on [connectionName].
  QueryBuilderInterface<Map<String, dynamic>> table(
    String tableName, {
    String? connectionName,
  });

  /// Invokes [seeder] while respecting run-level deduplication and dependencies.
  Future<void> call(Seeder seeder);

  /// Invokes a list of child [seeders] sequentially.
  Future<void> callAll(List<Seeder> seeders);

  /// Invokes a registered seeder by its runtime type [T].
  Future<void> callByType<T extends Seeder>();

  /// Inserts [rows] into [tableName] in chunks of [chunkSize].
  ///
  /// Returns the total number of rows inserted.
  Future<int> insertBatch(
    String tableName,
    List<Map<String, dynamic>> rows, {
    int chunkSize = 500,
  });

  /// Upserts [rows] into [tableName] in chunks of [chunkSize], matching by
  /// [uniqueBy] columns and optionally updating only [update] columns.
  Future<int> upsertBatch(
    String tableName,
    List<Map<String, dynamic>> rows, {
    required List<String> uniqueBy,
    List<String>? update,
    int chunkSize = 500,
  });

  /// Removes all rows from [tableName] and optionally resets auto-increment.
  Future<void> truncate(String tableName, {bool resetAutoIncrement = true});

  /// Returns `true` when [tableName] contains zero rows.
  Future<bool> isTableEmpty(String tableName);

  /// Runs [action] only if [tableName] is currently empty.
  Future<void> seedIfEmpty(String tableName, Future<void> Function() action);

  /// Emits an informational log message.
  void logInfo(String message);

  /// Emits a warning log message.
  void logWarning(String message);
}

/// Represents a single database/application data seeder.
///
/// Subclasses implement [run] and may optionally declare [dependsOn],
/// [environments], [priority], [runOnce], [transactional], and [shouldRun] to
/// participate in dependency-ordered, environment-aware seeding.
abstract class Seeder {
  SeederExecutionContext? _context;

  /// Attaches a runtime [context] before executing [run].
  void attachContext(SeederExecutionContext context) {
    _context = context;
  }

  /// Detaches the runtime context once execution finishes.
  void detachContext() {
    _context = null;
  }

  /// Active [SeederExecutionContext] provided by the seeder runner.
  ///
  /// Throws a [StateError] if accessed before the seeder is executed through
  /// a [SeederExecutionContext]-aware runner.
  SeederExecutionContext get context {
    final current = _context;
    if (current == null) {
      throw StateError(
        '$name requires an attached SeederExecutionContext. '
        'Run seeders through SeederManager to access context helpers.',
      );
    }
    return current;
  }

  /// Whether a runtime [SeederExecutionContext] is currently attached.
  bool get hasContext => _context != null;

  /// Human-readable unique identifier for this seeder.
  String get name => runtimeType.toString();

  /// Seeder types that must run before this seeder executes.
  List<Type> get dependsOn => const [];

  /// Execution priority when multiple seeders are ready at the same DAG depth.
  ///
  /// Lower values execute earlier. Defaults to `100`.
  int get priority => 100;

  /// Allowed environment names (e.g. `['development', 'testing']`).
  ///
  /// An empty list allows running in every environment.
  List<String> get environments => const [];

  /// When `true`, records completion in the `seeders` table and skips
  /// subsequent runs unless forced.
  bool get runOnce => false;

  /// When `true`, wraps [run] in a database transaction if supported.
  bool get transactional => true;

  /// Dynamic pre-flight predicate checked immediately before [run].
  Future<bool> shouldRun() async => true;

  /// Execute the seeding logic.
  Future<void> run();

  /// Active environment name from the attached [context].
  String get environment => context.environment;

  /// Executes a child [seeder] within the active run context.
  Future<void> call(Seeder seeder) => context.call(seeder);

  /// Executes child [seeders] sequentially within the active run context.
  Future<void> callAll(List<Seeder> seeders) => context.callAll(seeders);

  /// Executes a registered seeder by type [T] within the active run context.
  Future<void> callByType<T extends Seeder>() => context.callByType<T>();

  /// Returns a query builder for [tableName] using the active context.
  QueryBuilderInterface<Map<String, dynamic>> table(
    String tableName, {
    String? connectionName,
  }) => context.table(tableName, connectionName: connectionName);

  /// Inserts [rows] into [tableName] in chunks of [chunkSize].
  Future<int> insertBatch(
    String tableName,
    List<Map<String, dynamic>> rows, {
    int chunkSize = 500,
  }) => context.insertBatch(tableName, rows, chunkSize: chunkSize);

  /// Upserts [rows] into [tableName] in chunks of [chunkSize].
  Future<int> upsertBatch(
    String tableName,
    List<Map<String, dynamic>> rows, {
    required List<String> uniqueBy,
    List<String>? update,
    int chunkSize = 500,
  }) => context.upsertBatch(
    tableName,
    rows,
    uniqueBy: uniqueBy,
    update: update,
    chunkSize: chunkSize,
  );

  /// Deletes all rows in [tableName] safely.
  Future<void> truncate(String tableName, {bool resetAutoIncrement = true}) =>
      context.truncate(tableName, resetAutoIncrement: resetAutoIncrement);

  /// Returns `true` when [tableName] has no rows.
  Future<bool> isTableEmpty(String tableName) =>
      context.isTableEmpty(tableName);

  /// Executes [action] only when [tableName] is currently empty.
  Future<void> seedIfEmpty(String tableName, Future<void> Function() action) =>
      context.seedIfEmpty(tableName, action);

  /// Logs an informational seeding message.
  void log(String message) => context.logInfo(message);

  /// Logs a warning seeding message.
  void warn(String message) => context.logWarning(message);
}
