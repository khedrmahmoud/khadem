import '../../../../contracts/database/schema_builder.dart';
import '../../schema/blueprint.dart';
import '../../schema/column_definition.dart';

class SQLiteSchemaBuilder implements SchemaBuilder {
  final List<String> _queries = [];

  @override
  List<String> get queries => _queries;

  @override
  void create(String tableName, void Function(Blueprint table) callback) {
    final blueprint = Blueprint(tableName);
    callback(blueprint);

    final columnSQLs = blueprint.columns.map(_columnToSQL).toList();
    final constraints = _generateTableConstraints(blueprint, tableName);

    final fullSQL = [...columnSQLs, ...constraints].join(', ');

    _queries.add('CREATE TABLE "$tableName" ($fullSQL);');

    // Add Indexes
    for (final column in blueprint.columns) {
      if (column.isIndexed) {
        _queries.add(
          'CREATE INDEX "${tableName}_${column.name}_index" ON "$tableName" ("${column.name}");',
        );
      }
    }

    for (final idx in blueprint.indexes) {
      final name = idx.name ?? '${tableName}_${idx.columns.join('_')}_index';
      final cols = idx.columns.map((c) => '"$c"').join(', ');
      _queries.add('CREATE INDEX "$name" ON "$tableName" ($cols);');
    }
  }

  @override
  void createIfNotExists(
    String tableName,
    void Function(Blueprint table) callback,
  ) {
    final blueprint = Blueprint(tableName);
    callback(blueprint);

    final columnSQLs = blueprint.columns.map(_columnToSQL).toList();
    final constraints = _generateTableConstraints(blueprint, tableName);

    final fullSQL = [...columnSQLs, ...constraints].join(', ');

    _queries.add('CREATE TABLE IF NOT EXISTS "$tableName" ($fullSQL);');

    // Add Indexes
    for (final column in blueprint.columns) {
      if (column.isIndexed) {
        _queries.add(
          'CREATE INDEX IF NOT EXISTS "${tableName}_${column.name}_index" ON "$tableName" ("${column.name}");',
        );
      }
    }

    for (final idx in blueprint.indexes) {
      final name = idx.name ?? '${tableName}_${idx.columns.join('_')}_index';
      final cols = idx.columns.map((c) => '"$c"').join(', ');
      _queries.add(
        'CREATE INDEX IF NOT EXISTS "$name" ON "$tableName" ($cols);',
      );
    }
  }

  @override
  void drop(String tableName) {
    _queries.add('DROP TABLE "$tableName";');
  }

  @override
  void dropIfExists(String tableName) {
    _queries.add('DROP TABLE IF EXISTS "$tableName";');
  }

  @override
  void clear() {
    _queries.clear();
  }

  @override
  void table(String tableName, void Function(Blueprint table) callback) {
    final blueprint = Blueprint(tableName)..isAlter = true;
    callback(blueprint);
    compileAlter(blueprint);
  }

  @override
  void alter(String tableName, void Function(Blueprint table) callback) =>
      table(tableName, callback);

  /// Compiles alterations from [blueprint] into SQLite ALTER TABLE statements.
  void compileAlter(Blueprint blueprint) {
    final tableName = blueprint.table;

    // 1. Add columns
    for (final col in blueprint.columns) {
      if (col.isChange) {
        // SQLite ALTER TABLE does not support modifying column definitions in-place.
        continue;
      }
      final colSql = _columnToSQL(col);
      _queries.add('ALTER TABLE "$tableName" ADD COLUMN $colSql;');
    }

    // 2. Drop columns (supported in SQLite 3.35.0+)
    for (final col in blueprint.dropColumns) {
      _queries.add('ALTER TABLE "$tableName" DROP COLUMN "$col";');
    }

    // 3. Rename columns (supported in SQLite 3.25.0+)
    for (final entry in blueprint.renameColumns.entries) {
      _queries.add(
        'ALTER TABLE "$tableName" RENAME COLUMN "${entry.key}" TO "${entry.value}";',
      );
    }

    // 4. Drop indexes
    for (final idx in blueprint.dropIndexes) {
      _queries.add('DROP INDEX IF EXISTS "$idx";');
    }

    // 5. Add indexes
    for (final idx in blueprint.indexes) {
      final name = idx.name ?? '${tableName}_${idx.columns.join('_')}_index';
      final cols = idx.columns.map((c) => '"$c"').join(', ');
      _queries.add(
        'CREATE INDEX IF NOT EXISTS "$name" ON "$tableName" ($cols);',
      );
    }
  }

  @override
  void dropColumn(String tableName, String column) {
    _queries.add('ALTER TABLE "$tableName" DROP COLUMN "$column";');
  }

  @override
  void dropColumns(String tableName, List<String> columns) {
    for (final col in columns) {
      dropColumn(tableName, col);
    }
  }

  @override
  void renameColumn(String tableName, String from, String to) {
    _queries.add('ALTER TABLE "$tableName" RENAME COLUMN "$from" TO "$to";');
  }

  // ===========================================================================
  // Column Compilation
  // ===========================================================================

  String _columnToSQL(ColumnDefinition column) {
    final parts = <String>[];

    // 1. Name
    parts.add('"${column.name}"');

    // 2. Type
    parts.add(_getType(column));

    // 3. Primary Key & Auto Increment
    // In SQLite, AUTOINCREMENT is only allowed on INTEGER PRIMARY KEY
    if (column.isPrimary && column.isAutoIncrement && _isInteger(column)) {
      parts.add('PRIMARY KEY AUTOINCREMENT');
    } else if (column.isPrimary) {
      parts.add('PRIMARY KEY');
    }

    // 4. Nullability
    if (!column.isNullable && !column.isPrimary) {
      parts.add('NOT NULL');
    } else if (column.isNullable) {
      parts.add('NULL');
    }

    // 5. Default Value
    if (column.defaultValue != null || column.isDefaultRaw) {
      parts.add(_compileDefault(column));
    }

    // 6. Unique (Inline)
    if (column.isUnique && !column.isPrimary) {
      parts.add('UNIQUE');
    }

    // 7. Check Constraints
    if (column.checkConstraint != null) {
      parts.add('CHECK (${column.checkConstraint})');
    }

    // 8. Collation
    if (column.collationValue != null) {
      parts.add('COLLATE ${column.collationValue}');
    }

    // 9. Generated Columns (SQLite 3.31+)
    if (column.generatedExpression != null) {
      parts.add('GENERATED ALWAYS AS (${column.generatedExpression})');
      parts.add(column.isStoredGenerated ? 'STORED' : 'VIRTUAL');
    }

    return parts.join(' ');
  }

  String _getType(ColumnDefinition column) {
    final type = column.type.toUpperCase();

    switch (type) {
      case 'INT':
      case 'INTEGER':
      case 'TINYINT':
      case 'SMALLINT':
      case 'MEDIUMINT':
      case 'BIGINT':
      case 'BOOLEAN':
      case 'BOOL':
        return 'INTEGER';

      case 'FLOAT':
      case 'DOUBLE':
      case 'REAL':
        return 'REAL';

      case 'DECIMAL':
      case 'NUMERIC':
        if (column.precisionValue != null && column.scaleValue != null) {
          return 'DECIMAL(${column.precisionValue}, ${column.scaleValue})';
        }
        return 'NUMERIC';

      case 'DATE':
      case 'DATETIME':
      case 'TIMESTAMP':
      case 'TIME':
        // SQLite doesn't have a dedicated date/time type.
        // TEXT, REAL, or INTEGER are used. We default to TEXT (ISO8601).
        return 'TEXT';

      case 'BLOB':
      case 'BINARY':
      case 'VARBINARY':
      case 'LONGBLOB':
        return 'BLOB';

      case 'JSON':
      case 'JSONB':
      case 'ARRAY':
        // JSON is stored as TEXT
        return 'TEXT';

      case 'VARCHAR':
      case 'CHAR':
      case 'TEXT':
      case 'TINYTEXT':
      case 'MEDIUMTEXT':
      case 'LONGTEXT':
      case 'ENUM':
        return 'TEXT';

      default:
        return type;
    }
  }

  bool _isInteger(ColumnDefinition column) {
    final type = column.type.toUpperCase();
    return [
      'INT',
      'INTEGER',
      'BIGINT',
      'TINYINT',
      'SMALLINT',
      'MEDIUMINT',
    ].contains(type);
  }

  String _compileDefault(ColumnDefinition column) {
    if (column.isDefaultRaw) {
      return 'DEFAULT ${column.defaultValue}';
    }

    final value = column.defaultValue;

    if (value == null) {
      return 'DEFAULT NULL';
    }

    if (value is bool) {
      return 'DEFAULT ${value ? 1 : 0}';
    }

    if (value is num) {
      return 'DEFAULT $value';
    }

    if (value is String) {
      if (value.toUpperCase() == 'CURRENT_TIMESTAMP') {
        return 'DEFAULT CURRENT_TIMESTAMP';
      }
      return "DEFAULT '$value'";
    }

    return "DEFAULT '$value'";
  }

  // ===========================================================================
  // Table Constraints
  // ===========================================================================

  List<String> _generateTableConstraints(
    Blueprint blueprint,
    String tableName,
  ) {
    final constraints = <String>[];

    for (final column in blueprint.columns) {
      // Foreign Keys
      if (column.foreignTable != null && column.foreignKey != null) {
        final onDelete = column.onDeleteAction != null
            ? ' ON DELETE ${column.onDeleteAction!.toUpperCase()}'
            : '';
        final onUpdate = column.onUpdateAction != null
            ? ' ON UPDATE ${column.onUpdateAction!.toUpperCase()}'
            : '';

        constraints.add(
          'FOREIGN KEY ("${column.name}") REFERENCES "${column.foreignTable}" ("${column.foreignKey}")$onDelete$onUpdate',
        );
      }
    }

    if (blueprint.primaryKey != null) {
      final cols = blueprint.primaryKey!.columns.map((c) => '"$c"').join(', ');
      constraints.add('PRIMARY KEY ($cols)');
    }

    for (final idx in blueprint.uniques) {
      final cols = idx.columns.map((c) => '"$c"').join(', ');
      constraints.add('UNIQUE ($cols)');
    }

    return constraints;
  }
}
