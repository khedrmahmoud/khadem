import 'dart:async';
import 'dart:typed_data';

import 'package:postgres/postgres.dart' as pg;

import '../../../../contracts/database/database_connection.dart';
import '../../../../contracts/database/database_response.dart';
import '../../../../contracts/database/query_builder_interface.dart';
import '../../../../contracts/database/schema_builder.dart';
import '../../../../support/exceptions/database_exception.dart';
import '../../../../support/facades/log.dart';
import '../../query/grammars/postgres_grammar.dart';
import '../../query/query_builder.dart';
import '../../utils/database_identifier.dart';
import 'postgres_schema_builder.dart';

/// Raw query execution result returned by a [PostgreSQLClient] transport.
class PostgreSQLRawResult {
  /// Returned rows mapped by column name.
  final List<Map<String, dynamic>> rows;

  /// Number of affected rows reported by PostgreSQL.
  final int affectedRows;

  /// Creates a [PostgreSQLRawResult].
  const PostgreSQLRawResult({this.rows = const [], this.affectedRows = 0});
}

/// Transport abstraction wrapping a PostgreSQL wire session.
///
/// Allows unit tests to inject a deterministic in-memory transport while
/// production uses [_PackagePostgreSQLClient] backed by `package:postgres`.
abstract class PostgreSQLClient {
  /// Whether the underlying session is currently open.
  bool get isOpen;

  /// Executes [sql] with positional `?` [bindings] (or raw multi-statement
  /// mode when [simple] is `true`).
  Future<PostgreSQLRawResult> execute(
    String sql, {
    List<dynamic> bindings = const [],
    bool simple = false,
    Duration? timeout,
  });

  /// Closes the underlying connection.
  Future<void> close({bool force = false});
}

/// Factory function that establishes a [PostgreSQLClient] connection.
typedef PostgreSQLClientFactory =
    Future<PostgreSQLClient> Function(Map<String, dynamic> config);

class _PackagePostgreSQLClient implements PostgreSQLClient {
  final pg.Connection _connection;

  _PackagePostgreSQLClient(this._connection);

  static Future<PostgreSQLClient> connect(Map<String, dynamic> config) async {
    final connectionString = (config['url'] ?? config['uri'])?.toString();
    if (connectionString != null && connectionString.trim().isNotEmpty) {
      final conn = await pg.Connection.openFromUrl(connectionString.trim());
      return _PackagePostgreSQLClient(conn);
    }

    final endpoint = pg.Endpoint(
      host: config['host']?.toString() ?? 'localhost',
      port: _parsePort(config['port']) ?? 5432,
      database: config['database']?.toString() ?? 'postgres',
      username:
          (config['username'] ?? config['user'])?.toString() ?? 'postgres',
      password: config['password']?.toString().isEmpty == true
          ? null
          : config['password']?.toString(),
    );

    final settings = pg.ConnectionSettings(
      applicationName: config['application_name']?.toString() ?? 'khadem',
      sslMode: _parseSslMode(config),
      connectTimeout: _parseDurationMs(
        config['connect_timeout_ms'] ?? config['timeout'],
      ),
      queryTimeout: _parseDurationMs(config['query_timeout_ms']),
      timeZone: config['timezone']?.toString(),
    );

    final conn = await pg.Connection.open(endpoint, settings: settings);
    return _PackagePostgreSQLClient(conn);
  }

  static int? _parsePort(dynamic raw) {
    if (raw is int) return raw;
    if (raw is String) return int.tryParse(raw.trim());
    return null;
  }

  static Duration? _parseDurationMs(dynamic raw) {
    if (raw is int && raw > 0) return Duration(milliseconds: raw);
    if (raw is String) {
      final ms = int.tryParse(raw.trim());
      if (ms != null && ms > 0) return Duration(milliseconds: ms);
    }
    return null;
  }

  static pg.SslMode? _parseSslMode(Map<String, dynamic> config) {
    final sslMode = (config['sslmode'] ?? config['ssl_mode'])
        ?.toString()
        .toLowerCase();
    switch (sslMode) {
      case 'disable':
        return pg.SslMode.disable;
      case 'require':
        return pg.SslMode.require;
      case 'verifyfull':
      case 'verify_full':
      case 'verify-full':
        return pg.SslMode.verifyFull;
      default:
        final ssl = config['ssl'];
        if (ssl == true) return pg.SslMode.require;
        if (ssl == false) return pg.SslMode.disable;
        return null;
    }
  }

  @override
  bool get isOpen => _connection.isOpen;

  @override
  Future<PostgreSQLRawResult> execute(
    String sql, {
    List<dynamic> bindings = const [],
    bool simple = false,
    Duration? timeout,
  }) async {
    if (simple || bindings.isEmpty) {
      final result = await _connection.execute(
        sql,
        queryMode: simple ? pg.QueryMode.simple : pg.QueryMode.extended,
        timeout: timeout,
      );
      return _mapResult(result);
    }

    final indexedQuery = pg.Sql.indexed(sql, substitution: '?');
    final typedParams = toTypedParameters(bindings);
    final result = await _connection.execute(
      indexedQuery,
      parameters: typedParams,
      timeout: timeout,
    );
    return _mapResult(result);
  }

  static PostgreSQLRawResult _mapResult(pg.Result result) {
    final rows = result.map((row) => row.toColumnMap()).toList();
    return PostgreSQLRawResult(rows: rows, affectedRows: result.affectedRows);
  }

  @override
  Future<void> close({bool force = false}) {
    return _connection.close(force: force);
  }

  /// Maps Dart runtime parameter values to [pg.TypedValue] bindings cleanly.
  static List<pg.TypedValue> toTypedParameters(List<dynamic> bindings) {
    return bindings.map<pg.TypedValue>((value) {
      if (value is pg.TypedValue) return value;
      if (value == null) return pg.TypedValue(pg.Type.unspecified, null);
      if (value is bool) return pg.TypedValue(pg.Type.boolean, value);
      if (value is DateTime) {
        return pg.TypedValue(pg.Type.timestampWithTimezone, value.toUtc());
      }
      if (value is Uint8List) return pg.TypedValue(pg.Type.byteArray, value);
      if (value is Map) return pg.TypedValue(pg.Type.jsonb, value);
      if (value is double) return pg.TypedValue(pg.Type.double, value);
      // Leave int, String, List untyped so PostgreSQL infers target OIDs seamlessly.
      return pg.TypedValue(pg.Type.unspecified, value);
    }).toList();
  }
}

/// First-party PostgreSQL [SavepointConnection] driver backed by `package:postgres`.
class PostgreSQLConnection implements SavepointConnection {
  final Map<String, dynamic> _config;
  final PostgreSQLClientFactory _clientFactory;
  PostgreSQLClient? _client;
  int _transactionDepth = 0;

  /// Creates a [PostgreSQLConnection] from configuration [config].
  PostgreSQLConnection(
    Map<String, dynamic> config, {
    PostgreSQLClientFactory? clientFactory,
  }) : _config = Map<String, dynamic>.from(config),
       _clientFactory = clientFactory ?? _PackagePostgreSQLClient.connect;

  /// Exposes Dart-to-PostgreSQL [pg.TypedValue] mapping for diagnostics and tests.
  static List<pg.TypedValue> mapTypedParameters(List<dynamic> bindings) =>
      _PackagePostgreSQLClient.toTypedParameters(bindings);

  @override
  bool get isConnected => _client != null && _client!.isOpen;

  @override
  bool get inTransaction => _transactionDepth > 0;

  @override
  int get transactionDepth => _transactionDepth;

  @override
  Future<void> connect() async {
    if (isConnected) return;

    try {
      _client = await _clientFactory(_config);

      final schema = _config['schema']?.toString().trim();
      if (schema != null && schema.isNotEmpty) {
        final safeSchema = DatabaseIdentifier.escapeIdentifier(schema);
        if (safeSchema.isNotEmpty) {
          await _client!.execute('SET search_path TO "$safeSchema"');
        }
      }
    } catch (e) {
      _client = null;
      throw DatabaseException(
        'Failed to connect to PostgreSQL: $e',
        details: e,
      );
    }
  }

  @override
  Future<void> disconnect() async {
    await _client?.close();
    _client = null;
    _transactionDepth = 0;
  }

  @override
  Future<bool> ping() async {
    try {
      final result = await execute('SELECT 1 AS alive');
      return result.data is List && (result.data as List).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<DatabaseResponse> execute(
    String sql, [
    List<dynamic> bindings = const [],
  ]) async {
    if (!isConnected) {
      await connect();
    }

    try {
      return await _executeInternal(sql, bindings);
    } catch (e) {
      if (_transactionDepth == 0 && _isConnectionError(e)) {
        _safeWarn('PostgreSQL connection lost. Reconnecting...');
        try {
          await disconnect();
          await connect();
          return await _executeInternal(sql, bindings);
        } catch (reconnectError) {
          throw DatabaseException(
            'Failed to reconnect to PostgreSQL and execute query: $reconnectError',
            details: e,
            sql: sql,
            bindings: bindings,
          );
        }
      }

      throw DatabaseException(
        'PostgreSQL Execution Error: $e',
        details: e,
        sql: sql,
        bindings: bindings,
      );
    }
  }

  @override
  Future<void> unprepared(String sql) async {
    if (!isConnected) {
      await connect();
    }

    try {
      await _client!.execute(sql, simple: true);
    } catch (e) {
      throw DatabaseException(
        'PostgreSQL Unprepared Error: $e',
        details: e,
        sql: sql,
      );
    }
  }

  Future<DatabaseResponse> _executeInternal(
    String sql,
    List<dynamic> bindings,
  ) async {
    final result = await _client!.execute(sql, bindings: bindings);

    int? insertId;
    if (result.rows.isNotEmpty) {
      final rawId = result.rows.first['id'];
      if (rawId is int) {
        insertId = rawId;
      } else if (rawId is num) {
        insertId = rawId.toInt();
      }
    }

    return DatabaseResponse(
      data: result.rows,
      insertId: insertId,
      affectedRows: result.affectedRows,
    );
  }

  bool _isConnectionError(dynamic error) {
    final msg = error.toString().toLowerCase();
    return msg.contains('socket') ||
        msg.contains('closed') ||
        msg.contains('broken pipe') ||
        msg.contains('connection') ||
        msg.contains('terminated');
  }

  void _safeWarn(String message) {
    try {
      Log.warning(message);
    } catch (_) {
      // Logger may not be bootstrapped in isolated tests.
    }
  }

  @override
  QueryBuilderInterface<T> queryBuilder<T>(
    String table, {
    T Function(Map<String, dynamic>)? modelFactory,
  }) {
    return QueryBuilder<T>(
      this,
      PostgreSQLGrammar(),
      table,
      modelFactory: modelFactory,
    );
  }

  @override
  SchemaBuilder getSchemaBuilder() => PostgreSQLSchemaBuilder();

  // ===========================================================================
  // Transactions & Savepoints
  // ===========================================================================

  @override
  Future<void> beginTransaction() async {
    if (_transactionDepth == 0) {
      await execute('BEGIN');
      _transactionDepth = 1;
      return;
    }

    final savepointName = 'khadem_sp_$_transactionDepth';
    await savepoint(savepointName);
    _transactionDepth++;
  }

  @override
  Future<void> commit() async {
    if (_transactionDepth <= 0) return;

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
    if (_transactionDepth <= 0) return;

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
      await beginTransaction();

      if (isRoot && isolationLevel != null) {
        final safeLevel = _validateIsolationLevel(isolationLevel);
        await execute('SET TRANSACTION ISOLATION LEVEL $safeLevel');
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

  String _validateIsolationLevel(String raw) {
    final normalized = raw.trim().toUpperCase().replaceAll('_', ' ');
    const allowed = {
      'READ UNCOMMITTED',
      'READ COMMITTED',
      'REPEATABLE READ',
      'SERIALIZABLE',
    };
    if (!allowed.contains(normalized)) {
      throw DatabaseException('Invalid PostgreSQL isolation level: "$raw".');
    }
    return normalized;
  }
}
