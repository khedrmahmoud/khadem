import '../../contracts/config/config_contract.dart';
import '../../contracts/database/database_connection.dart';
import '../../contracts/database/query_builder_interface.dart';
import '../../contracts/database/schema_builder.dart';
import '../../support/exceptions/database_exception.dart';
import 'connection_pool.dart';
import 'database_drivers/mysql/mysql_connection.dart';
import 'database_drivers/postgres/postgres_driver.dart';
import 'database_drivers/sqlite/sqlite_connection.dart';

/// Manages database connections, bounded pools, and read/write replica routing.
class DatabaseManager {
  final ConfigInterface _config;
  final Map<String, DatabaseConnectionPool> _writePools = {};
  final Map<String, DatabaseConnectionPool> _readPools = {};
  final Map<String, bool> _stickyReplicaConfig = {};
  final Set<String> _stickyWrites = {};

  DatabaseManager(this._config);

  /// Initializes the default connection.
  Future<String> init() async {
    final defaultName = _config.get('database.default', 'mysql')!;
    // Ensure default connection is created and connected
    await connection(defaultName).connect();
    return defaultName;
  }

  /// Gets a query builder for the given table.
  QueryBuilderInterface<T> table<T>(
    String tableName, {
    T Function(Map<String, dynamic>)? modelFactory,
    String? connectionName,
  }) {
    return connection(
      connectionName,
    ).queryBuilder<T>(tableName, modelFactory: modelFactory);
  }

  /// Gets a query builder routed to a healthy read replica (or primary if sticky/unconfigured).
  QueryBuilderInterface<T> readTable<T>(
    String tableName, {
    T Function(Map<String, dynamic>)? modelFactory,
    String? connectionName,
  }) {
    return readConnection(
      connectionName,
    ).queryBuilder<T>(tableName, modelFactory: modelFactory);
  }

  /// Gets a query builder pinned to the write/primary connection.
  QueryBuilderInterface<T> writeTable<T>(
    String tableName, {
    T Function(Map<String, dynamic>)? modelFactory,
    String? connectionName,
  }) {
    return writeConnection(
      connectionName,
    ).queryBuilder<T>(tableName, modelFactory: modelFactory);
  }

  /// Gets the current primary/default connection.
  DatabaseConnection connection([String? name]) {
    final connectionName = _resolveName(name);
    _ensurePoolsInitialized(connectionName);
    return _writePools[connectionName]!.nextRoundRobin();
  }

  /// Returns a connection routed for read operations (read replica if configured).
  ///
  /// When `sticky: true` is configured and a write has been recorded for [name],
  /// falls back to [writeConnection] to guarantee read-your-writes consistency.
  DatabaseConnection readConnection([String? name]) {
    final connectionName = _resolveName(name);
    _ensurePoolsInitialized(connectionName);

    final stickyEnabled = _stickyReplicaConfig[connectionName] ?? false;
    if (stickyEnabled && _stickyWrites.contains(connectionName)) {
      return _writePools[connectionName]!.nextRoundRobin();
    }

    final readPool = _readPools[connectionName];
    if (readPool != null) {
      return readPool.nextRoundRobin();
    }

    return _writePools[connectionName]!.nextRoundRobin();
  }

  /// Returns a connection pinned to the write/primary pool and records sticky state.
  DatabaseConnection writeConnection([String? name]) {
    final connectionName = _resolveName(name);
    _ensurePoolsInitialized(connectionName);
    markWriteOccurred(connectionName);
    return _writePools[connectionName]!.nextRoundRobin();
  }

  /// Marks that a write operation occurred on [name] for sticky replica routing.
  void markWriteOccurred([String? name]) {
    _stickyWrites.add(_resolveName(name));
  }

  /// Clears sticky read-after-write state for [name], or all connections if omitted.
  void resetStickyWrite([String? name]) {
    if (name == null) {
      _stickyWrites.clear();
      return;
    }
    _stickyWrites.remove(name);
  }

  /// Executes [action] using an acquired connection from the pool and releases it on completion.
  Future<T> withConnection<T>(
    Future<T> Function(DatabaseConnection connection) action, {
    String? name,
    bool readOnly = false,
  }) async {
    final connectionName = _resolveName(name);
    _ensurePoolsInitialized(connectionName);

    final stickyEnabled = _stickyReplicaConfig[connectionName] ?? false;
    final pool =
        (readOnly &&
            !(stickyEnabled && _stickyWrites.contains(connectionName)) &&
            _readPools.containsKey(connectionName))
        ? _readPools[connectionName]!
        : _writePools[connectionName]!;

    if (!readOnly) {
      markWriteOccurred(connectionName);
    }

    return pool.withConnection(action);
  }

  /// Returns pool metrics for [name], or null if not initialized yet.
  ConnectionPoolStats? poolStats([String? name]) {
    final connectionName = _resolveName(name);
    return _writePools[connectionName]?.stats;
  }

  /// Returns read replica pool metrics for [name], or null if not configured.
  ConnectionPoolStats? readPoolStats([String? name]) {
    final connectionName = _resolveName(name);
    return _readPools[connectionName]?.stats;
  }

  /// Runs health checks across initialized connection pools (or just [name]).
  Future<bool> healthCheck([String? name]) async {
    if (name != null) {
      _ensurePoolsInitialized(name);
      final writeOk = await _writePools[name]!.healthCheck();
      final readOk =
          !_readPools.containsKey(name) ||
          await _readPools[name]!.healthCheck();
      return writeOk && readOk;
    }

    var allOk = true;
    for (final pool in _writePools.values) {
      if (!await pool.healthCheck()) {
        allOk = false;
      }
    }
    for (final pool in _readPools.values) {
      if (!await pool.healthCheck()) {
        allOk = false;
      }
    }
    return allOk;
  }

  /// Evicts expired idle connections from pools (or just [name]).
  Future<int> evictIdleConnections([String? name]) async {
    var evicted = 0;
    if (name != null) {
      if (_writePools.containsKey(name)) {
        evicted += await _writePools[name]!.evictIdle();
      }
      if (_readPools.containsKey(name)) {
        evicted += await _readPools[name]!.evictIdle();
      }
      return evicted;
    }

    for (final pool in _writePools.values) {
      evicted += await pool.evictIdle();
    }
    for (final pool in _readPools.values) {
      evicted += await pool.evictIdle();
    }
    return evicted;
  }

  String _resolveName([String? name]) =>
      name ?? _config.get('database.default', 'mysql')!;

  void _ensurePoolsInitialized(String name) {
    if (_writePools.containsKey(name)) {
      return;
    }

    final config = _resolveConnectionConfig(name);
    _stickyReplicaConfig[name] = config['sticky'] == true;

    final writeOverride = config['write'];
    final writeConfig = writeOverride is Map
        ? <String, dynamic>{
            ...config,
            ...Map<String, dynamic>.from(writeOverride),
          }
        : config;

    final writePoolConfig = ConnectionPoolConfig.fromConfig(writeConfig);
    final writePool = DatabaseConnectionPool(
      name: name,
      config: writePoolConfig,
      factories: [() => _buildConnection(writeConfig)],
    );

    _writePools[name] = writePool;

    final readSection = config['read'];
    final readConfigs = _extractReadConfigs(config, readSection);
    if (readConfigs.isNotEmpty) {
      final readPoolConfig = ConnectionPoolConfig.fromConfig(readConfigs.first);
      final effectivePoolConfig = ConnectionPoolConfig(
        minSize: readConfigs.length > readPoolConfig.minSize
            ? readConfigs.length
            : readPoolConfig.minSize,
        maxSize: readConfigs.length > readPoolConfig.maxSize
            ? readConfigs.length
            : readPoolConfig.maxSize,
        idleTimeout: readPoolConfig.idleTimeout,
        acquireTimeout: readPoolConfig.acquireTimeout,
        queryTimeout: readPoolConfig.queryTimeout,
      );
      _readPools[name] = DatabaseConnectionPool(
        name: '$name:read',
        config: effectivePoolConfig,
        factories: readConfigs
            .map(
              (cfg) =>
                  () => _buildConnection(cfg),
            )
            .toList(),
      );
    }
  }

  List<Map<String, dynamic>> _extractReadConfigs(
    Map<String, dynamic> baseConfig,
    dynamic readSection,
  ) {
    if (readSection is Map) {
      return [
        <String, dynamic>{
          ...baseConfig,
          ...Map<String, dynamic>.from(readSection),
        },
      ];
    }

    if (readSection is List) {
      final configs = <Map<String, dynamic>>[];
      for (final entry in readSection) {
        if (entry is Map) {
          configs.add(<String, dynamic>{
            ...baseConfig,
            ...Map<String, dynamic>.from(entry),
          });
        }
      }
      return configs;
    }

    return const [];
  }

  Map<String, dynamic> _resolveConnectionConfig(String name) {
    var config = _config.get<Map<String, dynamic>>(
      'database.connections.' + name,
    );

    // Fallback for legacy single-connection config
    if (config == null && name == _config.get('database.default', 'mysql')) {
      config = _config.section('database');
      if (config != null && config.containsKey('connections')) {
        config = null;
      }
    }

    if (config == null) {
      throw DatabaseException(
        'Database connection [' + name + '] not configured',
      );
    }

    return config;
  }

  DatabaseConnection _buildConnection(Map<String, dynamic> config) {
    final normalizedConfig = Map<String, dynamic>.from(config);

    final driver = normalizedConfig['driver'] as String?;
    if (driver == null) {
      throw DatabaseException('Driver not specified for database connection');
    }

    switch (driver) {
      case 'mysql':
        return MySQLConnection(normalizedConfig);
      case 'sqlite':
        return SQLiteConnection(normalizedConfig);
      case 'postgres':
      case 'postgresql':
      case 'pgsql':
        return PostgreSQLConnection(normalizedConfig);
      default:
        throw DatabaseException('Unsupported database driver: $driver');
    }
  }

  /// Gets the current schema builder (for default connection).
  SchemaBuilder get schemaBuilder {
    return connection().getSchemaBuilder();
  }

  /// Closes all active connections.
  Future<void> close() async {
    for (final pool in _writePools.values) {
      await pool.closeAll();
    }
    for (final pool in _readPools.values) {
      await pool.closeAll();
    }

    _writePools.clear();
    _readPools.clear();
    _stickyReplicaConfig.clear();
    _stickyWrites.clear();
  }
}
