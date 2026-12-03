import '../../../contracts/database/database_connection.dart';
import '../database_drivers/postgres/postgres_driver.dart';
import '../database_drivers/sqlite/sqlite_connection.dart';
import '../utils/database_identifier.dart';

/// Metadata describing an existing database column.
class TableColumnMeta {
  final String name;
  final String type;
  final bool isNullable;
  final dynamic defaultValue;
  final bool isPrimaryKey;
  final bool isAutoIncrement;

  const TableColumnMeta({
    required this.name,
    required this.type,
    this.isNullable = false,
    this.defaultValue,
    this.isPrimaryKey = false,
    this.isAutoIncrement = false,
  });

  @override
  String toString() =>
      'TableColumnMeta(name: $name, type: $type, nullable: $isNullable, default: $defaultValue)';
}

/// Utility for introspecting live database schemas across MySQL and SQLite.
class SchemaInspector {
  final DatabaseConnection connection;

  SchemaInspector(this.connection);

  /// Checks if [tableName] exists in the active database.
  Future<bool> hasTable(String tableName) async {
    try {
      if (connection is SQLiteConnection) {
        final res = await connection.execute(
          "SELECT name FROM sqlite_master WHERE type='table' AND name = ?",
          [tableName],
        );
        return res.data != null && res.data!.isNotEmpty;
      }

      if (connection is PostgreSQLConnection) {
        final res = await connection.execute(
          'SELECT table_name FROM information_schema.tables '
          'WHERE table_schema = CURRENT_SCHEMA() AND table_name = ?',
          [tableName],
        );
        return res.data != null && (res.data as List).isNotEmpty;
      }

      // MySQL
      final res = await connection.execute(
        'SELECT TABLE_NAME FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ?',
        [tableName],
      );
      if (res.data != null && res.data!.isNotEmpty) {
        return true;
      }

      // Fallback for MySQL environments where information_schema has permission quirks
      final safeName = DatabaseIdentifier.escapeIdentifier(tableName);
      final showRes = await connection.execute("SHOW TABLES LIKE '$safeName'");
      return showRes.data != null && showRes.data!.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Returns column metadata for [tableName].
  Future<List<TableColumnMeta>> getTableColumns(String tableName) async {
    final columns = <TableColumnMeta>[];

    try {
      if (connection is SQLiteConnection) {
        final safeName = DatabaseIdentifier.escapeIdentifier(tableName);
        final res = await connection.execute('PRAGMA table_info("$safeName")');
        for (final row in res.data ?? []) {
          final name = row['name']?.toString() ?? '';
          final type = row['type']?.toString().toUpperCase() ?? '';
          final notNull = row['notnull'] == 1 || row['notnull'] == '1';
          final pk = row['pk'] == 1 || row['pk'] == '1';
          final dflt = row['dflt_value'];

          columns.add(
            TableColumnMeta(
              name: name,
              type: type,
              isNullable: !pk && !notNull,
              defaultValue: dflt,
              isPrimaryKey: pk,
            ),
          );
        }
        return columns;
      }

      if (connection is PostgreSQLConnection) {
        final res = await connection.execute(
          'SELECT c.column_name, c.data_type, c.is_nullable, c.column_default, '
          'EXISTS ('
          '  SELECT 1 FROM information_schema.table_constraints tc '
          '  JOIN information_schema.key_column_usage kcu '
          '    ON tc.constraint_name = kcu.constraint_name '
          '   AND tc.table_schema = kcu.table_schema '
          '  WHERE tc.table_schema = c.table_schema '
          '    AND tc.table_name = c.table_name '
          '    AND kcu.column_name = c.column_name '
          "    AND tc.constraint_type = 'PRIMARY KEY'"
          ') AS is_primary '
          'FROM information_schema.columns c '
          'WHERE c.table_schema = CURRENT_SCHEMA() AND c.table_name = ? '
          'ORDER BY c.ordinal_position',
          [tableName],
        );

        for (final row in (res.data as List?) ?? []) {
          final name = row['column_name']?.toString() ?? '';
          final type = row['data_type']?.toString().toUpperCase() ?? '';
          final isNull = row['is_nullable']?.toString().toUpperCase() == 'YES';
          final dflt = row['column_default'];
          final isPri = row['is_primary'] == true || row['is_primary'] == 1;
          final isAutoInc =
              dflt?.toString().toLowerCase().contains('nextval(') ?? false;

          columns.add(
            TableColumnMeta(
              name: name,
              type: type,
              isNullable: isNull,
              defaultValue: dflt,
              isPrimaryKey: isPri,
              isAutoIncrement: isAutoInc,
            ),
          );
        }
        return columns;
      }

      // MySQL
      final safeName = DatabaseIdentifier.escapeIdentifier(tableName);
      final res = await connection.execute('SHOW COLUMNS FROM `$safeName`');

      for (final row in res.data ?? []) {
        final name = row['Field']?.toString() ?? '';
        final type = row['Type']?.toString().toUpperCase() ?? '';
        final isNull = row['Null']?.toString().toUpperCase() == 'YES';
        final isPri = row['Key']?.toString().toUpperCase() == 'PRI';
        final extra = row['Extra']?.toString().toLowerCase() ?? '';
        final dflt = row['Default'];

        columns.add(
          TableColumnMeta(
            name: name,
            type: type,
            isNullable: isNull,
            defaultValue: dflt,
            isPrimaryKey: isPri,
            isAutoIncrement: extra.contains('auto_increment'),
          ),
        );
      }
    } catch (e) {
      // Table may not exist or cannot be introspected
    }

    return columns;
  }

  /// Checks if [columnName] exists in [tableName].
  Future<bool> hasColumn(String tableName, String columnName) async {
    final cols = await getTableColumns(tableName);
    return cols.any(
      (c) => c.name.toLowerCase() == columnName.trim().toLowerCase(),
    );
  }
}
