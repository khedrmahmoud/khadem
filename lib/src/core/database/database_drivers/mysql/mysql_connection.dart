import 'package:khadem/contracts.dart'
    show
        DatabaseConnection,
        DatabaseResponse,
        QueryBuilderInterface,
        SavepointConnection,
        SchemaBuilder;
import 'package:khadem/support.dart' show Log, DatabaseException;
import 'package:mysql1/mysql1.dart';

import '../../query/grammars/mysql_grammar.dart';
import '../../query/query_builder.dart';
import '../../utils/database_identifier.dart';
import 'mysql_schema_builder.dart';

/// Concrete implementation of [DatabaseConnection] for MySQL using `mysql1` package.
class MySQLConnection implements SavepointConnection {
  final Map<String, dynamic> _config;
  MySqlConnection? _connection;
  int _transactionDepth = 0;

  MySQLConnection(this._config);

  // ===========================================================================
  // Connection Management
  // ===========================================================================

  @override
  bool get isConnected => _connection != null;

  @override
  Future<void> connect() async {
    final settings = ConnectionSettings(
      host: _config['host'] ?? 'localhost',
      port: _config['port'] ?? 3306,
      user: _config['username'] ?? 'root',
      password: _config['password']?.toString().isEmpty == true
          ? null
          : _config['password'],
      useSSL: _config['ssl'] ?? false,
      timeout: _config['timeout'] != null
          ? Duration(milliseconds: _config['timeout'])
          : const Duration(seconds: 30),
    );

    _connection = await MySqlConnection.connect(settings);
    await _ensureDatabaseSelected(_config['database']);
  }

  @override
  Future<void> disconnect() async {
    await _connection?.close();
    _connection = null;
    _transactionDepth = 0;
  }

  /// Performs a ping to check if the database connection is alive.
  @override
  Future<bool> ping() async {
    try {
      final result = await execute('SELECT 1');
      return result.data.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<void> _ensureDatabaseSelected(String? dbName) async {
    if (dbName == null || dbName.isEmpty) return;

    final safeDbName = DatabaseIdentifier.validateMySqlDatabaseName(dbName);
    final quotedDbName = DatabaseIdentifier.quoteMySqlIdentifier(safeDbName);

    // Identifier names cannot be bound as query parameters.
    // We validate first, then safely quote as an identifier.
    try {
      await execute('USE $quotedDbName');
    } catch (_) {
      // If USE fails, try to create it
      try {
        Log.info('Database $dbName does not exist. Creating...');
        await execute(
          'CREATE DATABASE IF NOT EXISTS $quotedDbName CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci',
        );
        await execute('USE $quotedDbName');
        Log.info('Database $dbName created and selected.');
      } catch (e) {
        Log.info('ERROR: Failed to create or select database $dbName: $e');
        rethrow;
      }
    }
  }

  // ===========================================================================
  // Query Execution
  // ===========================================================================

  @override
  Future<DatabaseResponse> execute(
    String sql, [
    List<dynamic> bindings = const [],
  ]) async {
    if (_connection == null) {
      await connect();
    }

    try {
      return await _executeInternal(sql, bindings);
    } catch (e) {
      // Check if it's a connection error and retry once
      if (_isConnectionError(e)) {
        Log.warning('Database connection lost. Reconnecting...');
        try {
          await disconnect();
          await connect();
          return await _executeInternal(sql, bindings);
        } catch (reconnectError) {
          throw DatabaseException(
            'Failed to reconnect and execute query: $reconnectError',
            details: e,
            sql: sql,
            bindings: bindings,
          );
        }
      }

      Log.info('SQL Error: $e\nQuery: $sql\nBindings: $bindings');
      throw DatabaseException(
        'SQL Execution Error: $e',
        details: e,
        sql: sql,
        bindings: bindings,
      );
    }
  }

  Future<DatabaseResponse> _executeInternal(
    String sql,
    List<dynamic> bindings,
  ) async {
    final results = await _connection!.query(sql, bindings);

    return DatabaseResponse(
      insertId: results.insertId,
      affectedRows: results.affectedRows,
      data: results.map((row) => row.toColumnMap()).toList(),
    );
  }

  bool _isConnectionError(dynamic e) {
    final msg = e.toString().toLowerCase();
    return msg.contains('socket') ||
        msg.contains('closed') ||
        msg.contains('broken pipe') ||
        msg.contains('connection') ||
        msg.contains('server has gone away');
  }

  @override
  QueryBuilderInterface<T> queryBuilder<T>(
    String table, {
    T Function(Map<String, dynamic>)? modelFactory,
  }) {
    return QueryBuilder<T>(
      this,
      MySQLGrammar(),
      table,
      modelFactory: modelFactory,
    );
  }

  @override
  SchemaBuilder getSchemaBuilder() {
    return MySQLSchemaBuilder();
  }

  // ===========================================================================
  // Transactions & Savepoints
  // ===========================================================================

  @override
  bool get inTransaction => _transactionDepth > 0;

  @override
  int get transactionDepth => _transactionDepth;

  @override
  Future<void> beginTransaction() async {
    if (_transactionDepth == 0) {
      await execute('START TRANSACTION');
      _transactionDepth = 1;
      return;
    }

    final savepointName = 'khadem_sp_$_transactionDepth';
    await savepoint(savepointName);
    _transactionDepth++;
  }

  @override
  Future<void> commit() async {
    if (_transactionDepth <= 0) {
      return;
    }

    if (_transactionDepth == 1) {
      await execute('COMMIT');
      _transactionDepth = 0;
      return;
    }

    _transactionDepth--;
    final savepointName = 'khadem_sp_$_transactionDepth';
    await releaseSavepoint(savepointName);
  }

  @override
  Future<void> rollBack() async {
    if (_transactionDepth <= 0) {
      return;
    }

    if (_transactionDepth == 1) {
      await execute('ROLLBACK');
      _transactionDepth = 0;
      return;
    }

    _transactionDepth--;
    final savepointName = 'khadem_sp_$_transactionDepth';
    await rollbackToSavepoint(savepointName);
    await releaseSavepoint(savepointName);
  }

  @override
  Future<void> savepoint(String name) async {
    final safeName = DatabaseIdentifier.validateSavepointName(name);
    await execute('SAVEPOINT $safeName');
  }

  @override
  Future<void> rollbackToSavepoint(String name) async {
    final safeName = DatabaseIdentifier.validateSavepointName(name);
    await execute('ROLLBACK TO SAVEPOINT $safeName');
  }

  @override
  Future<void> releaseSavepoint(String name) async {
    final safeName = DatabaseIdentifier.validateSavepointName(name);
    await execute('RELEASE SAVEPOINT $safeName');
  }

  @override
  Future<void> unprepared(String sql) async {
    await execute(sql);
  }

  @override
  Future<T> transaction<T>(
    Future<T> Function() callback, {
    Duration retryDelay = const Duration(milliseconds: 100),
    Future<void> Function(T result)? onSuccess,
    Future<void> Function(dynamic error)? onFailure,
    Future<void> Function()? onFinally,
    String? isolationLevel,
  }) async {
    if (!isConnected) {
      await connect();
    }

    final isRoot = _transactionDepth == 0;
    try {
      if (isRoot && isolationLevel != null) {
        await execute('SET TRANSACTION ISOLATION LEVEL $isolationLevel');
      }
      await beginTransaction();
      final result = await callback();
      await commit();

      if (onSuccess != null) {
        await onSuccess(result);
      }

      return result;
    } catch (e) {
      try {
        await rollBack();
      } catch (_) {
        if (isRoot) {
          _transactionDepth = 0;
        }
      }

      if (onFailure != null) await onFailure(e);
      rethrow;
    } finally {
      if (onFinally != null) await onFinally();
    }
  }
}
