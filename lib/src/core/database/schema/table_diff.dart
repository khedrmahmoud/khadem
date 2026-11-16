import 'blueprint.dart';
import 'column_definition.dart';
import 'schema_inspector.dart';

/// Represents differences between a desired [Blueprint] schema and the live database table.
class TableDiff {
  final String tableName;
  final List<ColumnDefinition> addedColumns;
  final List<ColumnDefinition> modifiedColumns;
  final List<String> droppedColumns;
  final Map<String, String> renamedColumns;
  final List<String> dropIndexes;
  final List<String> dropForeignKeys;

  TableDiff({
    required this.tableName,
    this.addedColumns = const [],
    this.modifiedColumns = const [],
    this.droppedColumns = const [],
    this.renamedColumns = const {},
    this.dropIndexes = const [],
    this.dropForeignKeys = const [],
  });

  /// Whether there are any schema differences.
  bool get hasChanges =>
      addedColumns.isNotEmpty ||
      modifiedColumns.isNotEmpty ||
      droppedColumns.isNotEmpty ||
      renamedColumns.isNotEmpty ||
      dropIndexes.isNotEmpty ||
      dropForeignKeys.isNotEmpty;

  /// Compares the desired [blueprint] against [actualColumns] retrieved from the database.
  static TableDiff calculate(
    Blueprint blueprint,
    List<TableColumnMeta> actualColumns,
  ) {
    final actualMap = <String, TableColumnMeta>{
      for (final col in actualColumns) col.name.toLowerCase(): col,
    };

    final added = <ColumnDefinition>[];
    final modified = <ColumnDefinition>[];
    final dropped = <String>[];
    final renamed = <String, String>{};

    // 1. Check columns in blueprint
    for (final expected in blueprint.columns) {
      final nameLower = expected.name.toLowerCase();
      final actual = actualMap[nameLower];

      if (actual == null) {
        // Column does not exist in DB -> New column to add
        added.add(expected);
      } else {
        // Column already exists -> Check if modified
        if (expected.isChange || _isColumnModified(expected, actual)) {
          modified.add(expected);
        }
      }
    }

    // 2. Check explicit drop columns in blueprint
    for (final colName in blueprint.dropColumns) {
      if (actualMap.containsKey(colName.toLowerCase())) {
        dropped.add(colName);
      }
    }

    // 3. Check explicit rename columns in blueprint
    for (final entry in blueprint.renameColumns.entries) {
      if (actualMap.containsKey(entry.key.toLowerCase())) {
        renamed[entry.key] = entry.value;
      }
    }

    return TableDiff(
      tableName: blueprint.table,
      addedColumns: added,
      modifiedColumns: modified,
      droppedColumns: dropped,
      renamedColumns: renamed,
      dropIndexes: List.unmodifiable(blueprint.dropIndexes),
      dropForeignKeys: List.unmodifiable(blueprint.dropForeignKeys),
    );
  }

  /// Determines whether [expected] definition differs meaningfully from [actual].
  static bool _isColumnModified(
    ColumnDefinition expected,
    TableColumnMeta actual,
  ) {
    // 0. Primary key matching: if both are primary keys, do not treat as modified
    if ((expected.isPrimary || expected.isAutoIncrement) &&
        actual.isPrimaryKey) {
      return false;
    }

    // 1. Check nullability
    if (expected.isNullable != actual.isNullable) {
      return true;
    }

    // 2. Check type change
    final expType = _normalizeType(expected.type, expected.lengthValue);
    final actType = _normalizeType(actual.type, _typeLength(actual.type));

    if (_isIntegerType(expType) && _isIntegerType(actType)) {
      // Both are integer types (e.g. SQLite INT/INTEGER vs BIGINT/INCREMENTS)
    } else if (expType.isNotEmpty && actType.isNotEmpty) {
      final expBase = _baseType(expType);
      final actBase = _baseType(actType);
      if (expBase != actBase) {
        return true;
      }
      final expLen = _typeLength(expType);
      final actLen = _typeLength(actType);
      if (expLen != null && actLen != null && expLen != actLen) {
        return true;
      }
    }

    // 3. Check default value if explicitly set
    if (expected.defaultValue != null) {
      final expDef = _normalizeDefault(expected.defaultValue);
      final actDef = _normalizeDefault(actual.defaultValue);
      if (actDef.isNotEmpty && actDef != expDef) {
        return true;
      }
    }

    return false;
  }

  static String _normalizeDefault(Object? value) {
    if (value == null) return '';
    final text = value.toString().trim().toLowerCase();
    if (text == 'true') return '1';
    if (text == 'false') return '0';
    return text;
  }

  static bool _isIntegerType(String type) {
    return type == 'INT' || type == 'BIGINT';
  }

  static int? _typeLength(String type) {
    final match = RegExp(r'\((\d+)').firstMatch(type);
    if (match == null) return null;
    return int.tryParse(match.group(1)!);
  }

  static String _baseType(String type) {
    var base = type;
    final paren = base.indexOf('(');
    if (paren != -1) base = base.substring(0, paren);
    base = base.trim();
    const unsigned = ' UNSIGNED';
    if (base.toUpperCase().endsWith(unsigned)) {
      base = base.substring(0, base.length - unsigned.length).trim();
    }
    return base;
  }

  static String _normalizeType(String type, int? length) {
    var upper = type.toUpperCase().trim();

    // Strip size specifications like (11), (255) for base comparison unless specified
    if (upper.startsWith('TINYINT(1)') ||
        upper == 'BOOL' ||
        upper == 'BOOLEAN') {
      return 'BOOLEAN';
    }

    if (upper.contains('(')) {
      upper = upper.substring(0, upper.indexOf('(')).trim();
    }

    switch (upper) {
      case 'INT':
      case 'INTEGER':
      case 'MEDIUMINT':
      case 'SMALLINT':
      case 'TINYINT':
      case 'INCREMENTS':
        return 'INT';
      case 'BIGINT':
      case 'BIGINCREMENTS':
        return 'BIGINT';
      case 'VARCHAR':
      case 'CHAR':
        return length != null ? 'VARCHAR($length)' : 'VARCHAR';
      case 'TEXT':
      case 'LONGTEXT':
      case 'MEDIUMTEXT':
      case 'TINYTEXT':
        return 'TEXT';
      case 'FLOAT':
      case 'DOUBLE':
      case 'DECIMAL':
        return 'DECIMAL';
      case 'DATETIME':
      case 'TIMESTAMP':
        return 'TIMESTAMP';
      default:
        return upper;
    }
  }
}
