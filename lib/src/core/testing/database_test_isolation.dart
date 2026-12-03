import 'dart:async';

import '../../contracts/config/config_contract.dart';
import '../../contracts/database/database_connection.dart';
import '../../contracts/database/query_builder_interface.dart';
import '../../contracts/database/seeder.dart';
import '../database/database.dart';
import '../database/database_drivers/sqlite/sqlite_connection.dart';
import '../database/migration/seeder.dart';

class _InMemoryTestConfig implements ConfigInterface {
  final Map<String, dynamic> _values = <String, dynamic>{};

  @override
  Map<String, dynamic> all() => Map<String, dynamic>.unmodifiable(_values);

  @override
  T? get<T>(String key, [T? defaultValue]) {
    final value = _values[key];
    if (value is T) {
      return value;
    }
    return defaultValue;
  }

  @override
  T getOrFail<T>(String key) {
    final value = get<T>(key);
    if (value == null) {
      throw StateError('Missing configuration key: $key');
    }
    return value;
  }

  @override
  bool has(String key) => _values.containsKey(key);

  @override
  void loadFromRegistry(Map<String, Map<String, dynamic>> registry) {
    registry.forEach((sectionName, sectionValues) {
      sectionValues.forEach((k, v) {
        _values['$sectionName.$k'] = v;
      });
    });
  }

  @override
  void pop(String key) {}

  @override
  void push(String key, dynamic value) => _values[key] = value;

  @override
  void reload() {}

  @override
  Map<String, dynamic>? section(String name) => null;

  @override
  void set(String key, dynamic value) => _values[key] = value;
}

class _SingleConnectionDatabaseManager extends DatabaseManager {
  final DatabaseConnection _conn;

  _SingleConnectionDatabaseManager(this._conn) : super(_InMemoryTestConfig());

  @override
  Future<String> init() async {
    if (!_conn.isConnected) {
      await _conn.connect();
    }
    return 'test';
  }

  @override
  DatabaseConnection connection([String? name]) => _conn;

  @override
  DatabaseConnection readConnection([String? name]) => _conn;

  @override
  DatabaseConnection writeConnection([String? name]) => _conn;

  @override
  QueryBuilderInterface<T> table<T>(
    String tableName, {
    T Function(Map<String, dynamic>)? modelFactory,
    String? connectionName,
  }) => _conn.queryBuilder<T>(tableName, modelFactory: modelFactory);

  @override
  QueryBuilderInterface<T> readTable<T>(
    String tableName, {
    T Function(Map<String, dynamic>)? modelFactory,
    String? connectionName,
  }) => _conn.queryBuilder<T>(tableName, modelFactory: modelFactory);

  @override
  QueryBuilderInterface<T> writeTable<T>(
    String tableName, {
    T Function(Map<String, dynamic>)? modelFactory,
    String? connectionName,
  }) => _conn.queryBuilder<T>(tableName, modelFactory: modelFactory);
}

/// Isolates database tests by wrapping execution in a transaction that rolls back
/// automatically once the test finishes.
class DatabaseTestTransaction {
  /// Target database connection isolated by this transaction wrapper.
  final DatabaseConnection connection;
  bool _active = false;

  /// Creates a [DatabaseTestTransaction] around [connection].
  DatabaseTestTransaction(this.connection);

  /// Whether a test isolation transaction is currently active.
  bool get isActive => _active;

  /// Begins the test isolation transaction (connects first if needed).
  Future<void> begin() async {
    if (_active) return;
    if (!connection.isConnected) {
      await connection.connect();
    }
    await connection.beginTransaction();
    _active = true;
  }

  /// Rolls back all changes made since [begin] was called.
  Future<void> rollback() async {
    if (!_active) return;
    try {
      await connection.rollBack();
    } finally {
      _active = false;
    }
  }

  /// Executes [body] inside a transaction and always rolls it back afterward.
  Future<T> run<T>(Future<T> Function() body) async {
    await begin();
    try {
      return await body();
    } finally {
      await rollback();
    }
  }

  /// One-shot helper running [body] inside an automatically rolled-back transaction.
  static Future<T> isolated<T>(
    DatabaseConnection connection,
    Future<T> Function() body,
  ) {
    return DatabaseTestTransaction(connection).run(body);
  }

  /// Creates and connects a clean in-memory [SQLiteConnection], optionally
  /// applying schema [migrate] hooks and executing [seeders].
  static Future<SQLiteConnection> sqliteMemory({
    FutureOr<void> Function(SQLiteConnection db)? migrate,
    List<Seeder> seeders = const <Seeder>[],
    String environment = 'testing',
  }) async {
    final db = SQLiteConnection(<String, dynamic>{'database': ':memory:'});
    await db.connect();

    if (migrate != null) {
      await migrate(db);
    }

    if (seeders.isNotEmpty) {
      await runSeeders(db, seeders, environment: environment);
    }

    return db;
  }

  /// Executes [seeders] against [connection] and returns the structured [SeederReport].
  static Future<SeederReport> runSeeders(
    DatabaseConnection connection,
    List<Seeder> seeders, {
    String environment = 'testing',
    bool force = true,
  }) async {
    final manager = SeederManager(
      database: _SingleConnectionDatabaseManager(connection),
      environment: environment,
    )..registerAll(seeders);

    return manager.runAll(environment: environment, force: force);
  }
}
