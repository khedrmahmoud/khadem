import '../../../../contracts/database/schema_builder.dart';
import '../../schema/blueprint.dart';
import '../../schema/column_definition.dart';

/// PostgreSQL implementation of [SchemaBuilder].
class PostgreSQLSchemaBuilder implements SchemaBuilder {
  final List<String> _queries = [];

  @override
  List<String> get queries => _queries;

  String _wrap(String identifier) => '"${identifier.replaceAll('"', '""')}"';

  @override
  void create(String tableName, void Function(Blueprint table) callback) {
    final blueprint = Blueprint(tableName);
    callback(blueprint);

    final columnSQLs = blueprint.columns.map(_columnToSQL).toList();
    final constraints = _generateTableConstraints(blueprint);
    final fullSQL = [...columnSQLs, ...constraints].join(', ');

    _queries.add('CREATE TABLE ${_wrap(tableName)} ($fullSQL);');
    _appendIndexesAndComments(blueprint, tableName, ifNotExists: false);
  }

  @override
  void createIfNotExists(
    String tableName,
    void Function(Blueprint table) callback,
  ) {
    final blueprint = Blueprint(tableName);
    callback(blueprint);

    final columnSQLs = blueprint.columns.map(_columnToSQL).toList();
    final constraints = _generateTableConstraints(blueprint);
    final fullSQL = [...columnSQLs, ...constraints].join(', ');

    _queries.add('CREATE TABLE IF NOT EXISTS ${_wrap(tableName)} ($fullSQL);');
    _appendIndexesAndComments(blueprint, tableName, ifNotExists: true);
  }

  void _appendIndexesAndComments(
    Blueprint blueprint,
    String tableName, {
    required bool ifNotExists,
  }) {
    final clause = ifNotExists ? 'IF NOT EXISTS ' : '';
    final wrappedTable = _wrap(tableName);

    for (final column in blueprint.columns) {
      if (column.isIndexed) {
        final indexName = '${tableName}_${column.name}_index';
        _queries.add(
          'CREATE INDEX $clause${_wrap(indexName)} ON $wrappedTable (${_wrap(column.name)});',
        );
      }
      if (column.commentValue != null && column.commentValue!.isNotEmpty) {
        final escapedComment = column.commentValue!.replaceAll('\'', '\'\'');
        _queries.add(
          "COMMENT ON COLUMN $wrappedTable.${_wrap(column.name)} IS '$escapedComment';",
        );
      }
    }

    for (final idx in blueprint.indexes) {
      final name = idx.name ?? '${tableName}_${idx.columns.join('_')}_index';
      final cols = idx.columns.map(_wrap).join(', ');
      _queries.add(
        'CREATE INDEX $clause${_wrap(name)} ON $wrappedTable ($cols);',
      );
    }
  }

  @override
  void drop(String tableName) {
    _queries.add('DROP TABLE ${_wrap(tableName)};');
  }

  @override
  void dropIfExists(String tableName) {
    _queries.add('DROP TABLE IF EXISTS ${_wrap(tableName)};');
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

  /// Compiles alterations from [blueprint] into PostgreSQL `ALTER TABLE` SQL statements.
  void compileAlter(Blueprint blueprint) {
    final tableName = blueprint.table;
    final wrappedTable = _wrap(tableName);

    for (final col in blueprint.columns) {
      if (col.isChange) {
        _queries.add(
          'ALTER TABLE $wrappedTable ALTER COLUMN ${_wrap(col.name)} TYPE ${_getType(col)};',
        );
        if (col.isNullable) {
          _queries.add(
            'ALTER TABLE $wrappedTable ALTER COLUMN ${_wrap(col.name)} DROP NOT NULL;',
          );
        } else {
          _queries.add(
            'ALTER TABLE $wrappedTable ALTER COLUMN ${_wrap(col.name)} SET NOT NULL;',
          );
        }
        continue;
      }

      _queries.add(
        'ALTER TABLE $wrappedTable ADD COLUMN ${_columnToSQL(col)};',
      );
    }

    for (final col in blueprint.dropColumns) {
      _queries.add('ALTER TABLE $wrappedTable DROP COLUMN ${_wrap(col)};');
    }

    for (final entry in blueprint.renameColumns.entries) {
      _queries.add(
        'ALTER TABLE $wrappedTable RENAME COLUMN ${_wrap(entry.key)} TO ${_wrap(entry.value)};',
      );
    }

    for (final idx in blueprint.dropIndexes) {
      _queries.add('DROP INDEX IF EXISTS ${_wrap(idx)};');
    }

    for (final fk in blueprint.dropForeignKeys) {
      _queries.add(
        'ALTER TABLE $wrappedTable DROP CONSTRAINT IF EXISTS ${_wrap(fk)};',
      );
    }

    for (final idx in blueprint.indexes) {
      final name = idx.name ?? '${tableName}_${idx.columns.join('_')}_index';
      final cols = idx.columns.map(_wrap).join(', ');
      _queries.add(
        'CREATE INDEX IF NOT EXISTS ${_wrap(name)} ON $wrappedTable ($cols);',
      );
    }
  }

  @override
  void dropColumn(String tableName, String column) {
    _queries.add(
      'ALTER TABLE ${_wrap(tableName)} DROP COLUMN ${_wrap(column)};',
    );
  }

  @override
  void dropColumns(String tableName, List<String> columns) {
    for (final col in columns) {
      dropColumn(tableName, col);
    }
  }

  @override
  void renameColumn(String tableName, String from, String to) {
    _queries.add(
      'ALTER TABLE ${_wrap(tableName)} RENAME COLUMN ${_wrap(from)} TO ${_wrap(to)};',
    );
  }

  String _columnToSQL(ColumnDefinition column) {
    final parts = <String>[_wrap(column.name)];

    if (column.isPrimary && column.isAutoIncrement) {
      final isBig = column.type.toUpperCase() == 'BIGINT';
      parts.add(isBig ? 'BIGSERIAL PRIMARY KEY' : 'SERIAL PRIMARY KEY');
      return parts.join(' ');
    }

    parts.add(_getType(column));

    if (column.isPrimary) {
      parts.add('PRIMARY KEY');
    } else if (!column.isNullable) {
      parts.add('NOT NULL');
    } else {
      parts.add('NULL');
    }

    if (column.defaultValue != null || column.isDefaultRaw) {
      parts.add(_compileDefault(column));
    }

    if (column.isUnique && !column.isPrimary) {
      parts.add('UNIQUE');
    }

    if (column.type.toUpperCase() == 'ENUM' &&
        column.enumValues != null &&
        column.enumValues!.isNotEmpty) {
      final allowed = column.enumValues!
          .map((v) => "'${v.replaceAll('\'', '\'\'')}'")
          .join(', ');
      parts.add('CHECK (${_wrap(column.name)} IN ($allowed))');
    } else if (column.checkConstraint != null) {
      parts.add('CHECK (${column.checkConstraint})');
    }

    if (column.collationValue != null) {
      parts.add('COLLATE "${column.collationValue!.replaceAll('"', '""')}"');
    }

    if (column.generatedExpression != null) {
      parts.add('GENERATED ALWAYS AS (${column.generatedExpression}) STORED');
    }

    return parts.join(' ');
  }

  String _getType(ColumnDefinition column) {
    final type = column.type.toUpperCase();

    switch (type) {
      case 'INT':
      case 'INTEGER':
        return 'INTEGER';
      case 'BIGINT':
        return 'BIGINT';
      case 'TINYINT':
      case 'SMALLINT':
        return 'SMALLINT';
      case 'MEDIUMINT':
        return 'INTEGER';
      case 'BOOL':
      case 'BOOLEAN':
        return 'BOOLEAN';
      case 'FLOAT':
      case 'REAL':
        return 'REAL';
      case 'DOUBLE':
        return 'DOUBLE PRECISION';
      case 'DECIMAL':
      case 'NUMERIC':
        if (column.precisionValue != null && column.scaleValue != null) {
          return 'NUMERIC(${column.precisionValue}, ${column.scaleValue})';
        }
        return 'NUMERIC';
      case 'VARCHAR':
      case 'STRING':
        return 'VARCHAR(${column.lengthValue ?? 255})';
      case 'CHAR':
        return 'CHAR(${column.lengthValue ?? 1})';
      case 'TEXT':
      case 'TINYTEXT':
      case 'MEDIUMTEXT':
      case 'LONGTEXT':
        return 'TEXT';
      case 'DATE':
        return 'DATE';
      case 'TIME':
        return 'TIME';
      case 'DATETIME':
      case 'TIMESTAMP':
        return 'TIMESTAMPTZ';
      case 'JSON':
      case 'JSONB':
        return 'JSONB';
      case 'UUID':
        return 'UUID';
      case 'BLOB':
      case 'BINARY':
      case 'VARBINARY':
      case 'LONGBLOB':
        return 'BYTEA';
      case 'ENUM':
        return 'VARCHAR(${column.lengthValue ?? 255})';
      default:
        return type;
    }
  }

  String _compileDefault(ColumnDefinition column) {
    if (column.isDefaultRaw) {
      return 'DEFAULT ${column.defaultValue}';
    }

    final value = column.defaultValue;
    if (value == null) return 'DEFAULT NULL';
    if (value is bool) return 'DEFAULT ${value ? 'TRUE' : 'FALSE'}';
    if (value is num) return 'DEFAULT $value';

    final str = value.toString();
    if (str.toUpperCase() == 'CURRENT_TIMESTAMP') {
      return 'DEFAULT CURRENT_TIMESTAMP';
    }
    return "DEFAULT '${str.replaceAll('\'', '\'\'')}'";
  }

  List<String> _generateTableConstraints(Blueprint blueprint) {
    final constraints = <String>[];

    for (final column in blueprint.columns) {
      if (column.foreignTable != null && column.foreignKey != null) {
        final onDelete = column.onDeleteAction != null
            ? ' ON DELETE ${column.onDeleteAction!.toUpperCase()}'
            : '';
        final onUpdate = column.onUpdateAction != null
            ? ' ON UPDATE ${column.onUpdateAction!.toUpperCase()}'
            : '';

        constraints.add(
          'FOREIGN KEY (${_wrap(column.name)}) REFERENCES ${_wrap(column.foreignTable!)} (${_wrap(column.foreignKey!)})$onDelete$onUpdate',
        );
      }
    }

    if (blueprint.primaryKey != null) {
      final cols = blueprint.primaryKey!.columns.map(_wrap).join(', ');
      constraints.add('PRIMARY KEY ($cols)');
    }

    for (final idx in blueprint.uniques) {
      final cols = idx.columns.map(_wrap).join(', ');
      constraints.add('UNIQUE ($cols)');
    }

    return constraints;
  }
}
