import 'dart:async';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import '../../../../contracts/database/database_connection.dart';
import '../../../../contracts/database/database_response.dart';
import '../../../../contracts/database/query_builder_interface.dart';
import '../../../../contracts/database/schema_builder.dart';
import '../../../../support/exceptions/database_exception.dart';
import '../../query/grammars/sqlite_grammar.dart';
import '../../query/query_builder.dart';
import '../../utils/database_identifier.dart';
import 'sqlite_schema_builder.dart';

/// Concrete implementation of [DatabaseConnection] for SQLite using `sqlite3` package.
class SQLiteConnection implements SavepointConnection {
  final String _path;
  Database? _db;
  int _transactionDepth = 0;

  SQLiteConnection(Map<String, dynamic> config)
    : _path = config['database'] ?? 'khadem.db';

  // ===========================================================================
  // Connection Management
  // ===========================================================================

  @override
  bool get isConnected => _db != null;

  @override
  Future<void> connect() async {
    try {
      await _ensureDatabaseFileExists(_path);
      _db = sqlite3.open(_path);
    } catch (e) {
      throw DatabaseException('Failed to open SQLite database at $_path: $e');
    }
  }

  Future<void> _ensureDatabaseFileExists(String path) async {
    // Special SQLite path that does not correspond to a file.
    if (path.trim().isEmpty || path == ':memory:') return;

    final file = File(path);
    // Ensure parent directories exist (e.g. storage/database/).
    await file.parent.create(recursive: true);

    // Create empty file if missing so sqlite3 can open it.
    if (!await file.exists()) {
      await file.create(recursive: true);
    }
  }

  @override
  Future<void> disconnect() async {
    _db?.dispose();
    _db = null;
    _transactionDepth = 0;
  }

  @override
  Future<bool> ping() async {
    try {
      if (_db == null) return false;
      _db!.select('SELECT 1');
      return true;
    } catch (_) {
      return false;
    }
  }

  // ===========================================================================
  // Execution
  // ===========================================================================

  @override
  Future<DatabaseResponse> execute(
    String sql, [
    List<dynamic> bindings = const [],
  ]) async {
    if (_db == null) await connect();

    final preparedBindings = _prepareBindings(bindings);

    try {
      final stmt = _db!.prepare(sql);

      try {
        // Simple heuristic: check if it starts with SELECT (case insensitive)
        final isSelect =
            sql.trim().toUpperCase().startsWith('SELECT') ||
            sql.trim().toUpperCase().startsWith('PRAGMA');

        if (isSelect) {
          final result = stmt.select(preparedBindings);

          final data = result
              .map((row) => Map<String, dynamic>.from(row))
              .toList();
          return DatabaseResponse(data: data);
        } else {
          stmt.execute(preparedBindings);

          return DatabaseResponse(
            data: [],
            insertId: _db!.lastInsertRowId,
            affectedRows: _db!.updatedRows,
          );
        }
      } finally {
        stmt.dispose();
      }
    } catch (e) {
      throw DatabaseException(
        'SQLite Error: $e\nQuery: $sql\nBindings: $preparedBindings',
      );
    }
  }

  List<dynamic> _prepareBindings(List<dynamic> bindings) {
    return bindings.map((value) {
      if (value is DateTime) {
        return value.toIso8601String();
      }
      return value;
    }).toList();
  }

  @override
  Future<void> unprepared(String sql) async {
    if (_db == null) await connect();
    try {
      _db!.execute(sql);
    } catch (e) {
      throw DatabaseException('SQLite Unprepared Error: $e\nQuery: $sql');
    }
  }

  // ===========================================================================
  // Builders
  // ===========================================================================

  @override
  QueryBuilderInterface<T> queryBuilder<T>(
    String table, {
    T Function(Map<String, dynamic>)? modelFactory,
  }) {
    return QueryBuilder<T>(
      this,
      SQLiteGrammar(),
      table,
      modelFactory: modelFactory,
    );
  }

  @override
  SchemaBuilder getSchemaBuilder() {
    return SQLiteSchemaBuilder();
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
      await unprepared('BEGIN TRANSACTION');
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
      await unprepared('COMMIT');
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
      await unprepared('ROLLBACK');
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
    await unprepared('SAVEPOINT $safeName');
  }

  @override
  Future<void> rollbackToSavepoint(String name) async {
    final safeName = DatabaseIdentifier.validateSavepointName(name);
    await unprepared('ROLLBACK TO SAVEPOINT $safeName');
  }

  @override
  Future<void> releaseSavepoint(String name) async {
    final safeName = DatabaseIdentifier.validateSavepointName(name);
    await unprepared('RELEASE SAVEPOINT $safeName');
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
        // SQLite handles isolation at database/WAL level; begin immediately if exclusive
        if (isolationLevel.toUpperCase() == 'SERIALIZABLE') {
          await unprepared('BEGIN EXCLUSIVE TRANSACTION');
          _transactionDepth = 1;
        } else {
          await beginTransaction();
        }
      } else {
        await beginTransaction();
      }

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
