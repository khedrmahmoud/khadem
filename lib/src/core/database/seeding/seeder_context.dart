import 'dart:async';

import '../../../contracts/database/database_connection.dart';
import '../../../contracts/database/query_builder_interface.dart';
import '../../../contracts/database/seeder.dart';
import '../../../support/exceptions/database_exception.dart';
import '../database.dart';
import '../database_drivers/postgres/postgres_driver.dart';
import '../database_drivers/sqlite/sqlite_connection.dart';
import '../utils/database_identifier.dart';
import 'seeder_exceptions.dart';

/// Callback used by [DefaultSeederContext] when invoking child seeders.
typedef ChildSeederExecutor = Future<void> Function(Seeder child);

/// Callback used by [DefaultSeederContext] to invoke a registered seeder by type.
typedef TypedSeederExecutor = Future<void> Function(Type seederType);

/// Default [SeederExecutionContext] backed by [DatabaseManager].
class DefaultSeederContext implements SeederExecutionContext {
  @override
  final String environment;

  final DatabaseManager? _database;
  final void Function(String message) _logInfo;
  final void Function(String message) _logWarning;
  final ChildSeederExecutor _onCall;
  final TypedSeederExecutor _onCallByType;

  /// Creates a [DefaultSeederContext].
  DefaultSeederContext({
    required this.environment,
    required ChildSeederExecutor onCall,
    required TypedSeederExecutor onCallByType,
    required void Function(String message) logInfo,
    required void Function(String message) logWarning,
    DatabaseManager? database,
  }) : _database = database,
       _onCall = onCall,
       _onCallByType = onCallByType,
       _logInfo = logInfo,
       _logWarning = logWarning;

  @override
  DatabaseConnection? get connection => _database?.connection();

  @override
  QueryBuilderInterface<Map<String, dynamic>> table(
    String tableName, {
    String? connectionName,
  }) {
    final db = _requireDatabase();
    return db.table<Map<String, dynamic>>(
      _validateTableName(tableName),
      connectionName: connectionName,
    );
  }

  @override
  Future<void> call(Seeder seeder) => _onCall(seeder);

  @override
  Future<void> callAll(List<Seeder> seeders) async {
    for (final child in seeders) {
      await _onCall(child);
    }
  }

  @override
  Future<void> callByType<T extends Seeder>() => _onCallByType(T);

  @override
  Future<int> insertBatch(
    String tableName,
    List<Map<String, dynamic>> rows, {
    int chunkSize = 500,
  }) async {
    if (rows.isEmpty) {
      return 0;
    }
    if (chunkSize <= 0) {
      throw ArgumentError.value(chunkSize, 'chunkSize', 'Must be positive.');
    }

    final validatedTable = _validateTableName(tableName);
    final db = _requireDatabase();

    for (var start = 0; start < rows.length; start += chunkSize) {
      final end = (start + chunkSize).clamp(0, rows.length);
      final chunk = rows.sublist(start, end);
      await db.table<Map<String, dynamic>>(validatedTable).insertMany(chunk);
    }

    return rows.length;
  }

  @override
  Future<int> upsertBatch(
    String tableName,
    List<Map<String, dynamic>> rows, {
    required List<String> uniqueBy,
    List<String>? update,
    int chunkSize = 500,
  }) async {
    if (rows.isEmpty) {
      return 0;
    }
    if (chunkSize <= 0) {
      throw ArgumentError.value(chunkSize, 'chunkSize', 'Must be positive.');
    }

    final validatedTable = _validateTableName(tableName);
    final db = _requireDatabase();
    var affected = 0;

    for (var start = 0; start < rows.length; start += chunkSize) {
      final end = (start + chunkSize).clamp(0, rows.length);
      final chunk = rows.sublist(start, end);
      affected += await db
          .table<Map<String, dynamic>>(validatedTable)
          .upsert(chunk, uniqueBy: uniqueBy, update: update);
    }

    return affected;
  }

  @override
  Future<void> truncate(
    String tableName, {
    bool resetAutoIncrement = true,
  }) async {
    final validatedTable = _validateTableName(tableName);
    final conn = _requireDatabase().connection();

    if (conn is SQLiteConnection) {
      final quoted = '"${validatedTable.replaceAll('"', '""')}"';
      await conn.execute('DELETE FROM $quoted');
      if (resetAutoIncrement) {
        final seqCheck = await conn.execute(
          "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'sqlite_sequence'",
        );
        if (seqCheck.data != null && seqCheck.data!.isNotEmpty) {
          await conn.execute('DELETE FROM sqlite_sequence WHERE name = ?', [
            validatedTable,
          ]);
        }
      }
      return;
    }

    if (conn is PostgreSQLConnection) {
      final quoted = '"${validatedTable.replaceAll('"', '""')}"';
      if (resetAutoIncrement) {
        await conn.execute('TRUNCATE TABLE $quoted RESTART IDENTITY CASCADE');
      } else {
        await conn.execute('DELETE FROM $quoted');
      }
      return;
    }

    final quoted = DatabaseIdentifier.quoteMySqlIdentifier(validatedTable);
    if (resetAutoIncrement) {
      await conn.execute('TRUNCATE TABLE $quoted');
    } else {
      await conn.execute('DELETE FROM $quoted');
    }
  }

  @override
  Future<bool> isTableEmpty(String tableName) async {
    final hasAnyRow = await table(tableName).exists();
    return !hasAnyRow;
  }

  @override
  Future<void> seedIfEmpty(
    String tableName,
    Future<void> Function() action,
  ) async {
    if (await isTableEmpty(tableName)) {
      await action();
    }
  }

  @override
  void logInfo(String message) => _logInfo(message);

  @override
  void logWarning(String message) => _logWarning(message);

  DatabaseManager _requireDatabase() {
    final db = _database;
    if (db == null) {
      throw SeederException(
        'No DatabaseManager is attached to SeederManager. '
        'Boot DatabaseServiceProvider or pass database to SeederManager.',
      );
    }
    return db;
  }

  String _validateTableName(String tableName) {
    try {
      return DatabaseIdentifier.validateMySqlDatabaseName(tableName);
    } on DatabaseException catch (e) {
      throw SeederException(
        'Invalid table name "$tableName": ${e.message}',
        details: {'table': tableName},
      );
    }
  }
}
