import '../../application/khadem.dart';
import '../../contracts/database/database_connection.dart';
import '../../contracts/database/query_builder_interface.dart';
import '../../contracts/database/schema_builder.dart';
import '../../core/database/connection_pool.dart';
import '../../core/database/database.dart';
import '../../core/database/utils/database_identifier.dart';

/// Facade for the database system.
///
/// Provides quick access to database connections, query builders and
/// transaction helpers via static methods, e.g. `DB.table('users')`.
class DB {
  DB._();

  /// Gets the database manager instance.
  static DatabaseManager get _manager => Khadem.make<DatabaseManager>();

  /// Gets the current connection.
  static DatabaseConnection connection([String? name]) {
    return _manager.connection(name);
  }

  /// Gets a connection routed to a read replica (or primary if sticky/unconfigured).
  static DatabaseConnection readConnection([String? name]) {
    return _manager.readConnection(name);
  }

  /// Gets a connection pinned to the write/primary pool.
  static DatabaseConnection writeConnection([String? name]) {
    return _manager.writeConnection(name);
  }

  /// Begins a new query against a table.
  static QueryBuilderInterface<dynamic> table(String table) {
    return _manager.table(table);
  }

  /// Begins a read-only query routed to read replicas when configured.
  static QueryBuilderInterface<dynamic> readTable(String table) {
    return _manager.readTable(table);
  }

  /// Begins a query pinned to the primary write connection.
  static QueryBuilderInterface<dynamic> writeTable(String table) {
    return _manager.writeTable(table);
  }

  /// Executes [action] with a pooled connection and automatically releases it.
  static Future<T> withConnection<T>(
    Future<T> Function(DatabaseConnection connection) action, {
    String? name,
    bool readOnly = false,
  }) {
    return _manager.withConnection(action, name: name, readOnly: readOnly);
  }

  /// Returns current connection pool statistics for [name].
  static ConnectionPoolStats? poolStats([String? name]) {
    return _manager.poolStats(name);
  }

  /// Executes a raw SQL query.
  static Future<dynamic> select(
    String query, [
    List<dynamic> bindings = const [],
  ]) {
    return connection().execute(query, bindings);
  }

  /// Executes an insert statement.
  static Future<dynamic> insert(
    String query, [
    List<dynamic> bindings = const [],
  ]) {
    return connection().execute(query, bindings);
  }

  /// Executes an update statement.
  static Future<dynamic> update(
    String query, [
    List<dynamic> bindings = const [],
  ]) {
    return connection().execute(query, bindings);
  }

  /// Executes a delete statement.
  static Future<dynamic> delete(
    String query, [
    List<dynamic> bindings = const [],
  ]) {
    return connection().execute(query, bindings);
  }

  /// Executes a general statement.
  static Future<dynamic> statement(
    String query, [
    List<dynamic> bindings = const [],
  ]) {
    return connection().execute(query, bindings);
  }

  /// Runs a transaction (nested calls automatically use savepoints).
  static Future<T> transaction<T>(
    Future<T> Function() callback, {
    Duration retryDelay = const Duration(milliseconds: 100),
    Future<void> Function(T result)? onSuccess,
    Future<void> Function(dynamic error)? onFailure,
    Future<void> Function()? onFinally,
    String? isolationLevel,
  }) {
    return connection().transaction(
      callback,
      retryDelay: retryDelay,
      onSuccess: onSuccess,
      onFailure: onFailure,
      onFinally: onFinally,
      isolationLevel: isolationLevel,
    );
  }

  /// Creates a named transaction savepoint on the active connection.
  static Future<void> savepoint(String name, [String? connectionName]) async {
    final conn = connection(connectionName);
    if (conn is SavepointConnection) {
      return conn.savepoint(name);
    }
    final safeName = DatabaseIdentifier.validateSavepointName(name);
    await conn.unprepared('SAVEPOINT $safeName');
  }

  /// Rolls back the active transaction to the named savepoint [name].
  static Future<void> rollbackToSavepoint(
    String name, [
    String? connectionName,
  ]) async {
    final conn = connection(connectionName);
    if (conn is SavepointConnection) {
      return conn.rollbackToSavepoint(name);
    }
    final safeName = DatabaseIdentifier.validateSavepointName(name);
    await conn.unprepared('ROLLBACK TO SAVEPOINT $safeName');
  }

  /// Releases (commits) the named savepoint [name].
  static Future<void> releaseSavepoint(
    String name, [
    String? connectionName,
  ]) async {
    final conn = connection(connectionName);
    if (conn is SavepointConnection) {
      return conn.releaseSavepoint(name);
    }
    final safeName = DatabaseIdentifier.validateSavepointName(name);
    await conn.unprepared('RELEASE SAVEPOINT $safeName');
  }

  /// Gets the schema builder.
  static SchemaBuilder get schema => _manager.schemaBuilder;
}
