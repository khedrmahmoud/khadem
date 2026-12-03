import '../grammar.dart';

/// PostgreSQL specific query grammar implementation.
class PostgreSQLGrammar extends Grammar {
  @override
  String wrap(String value) {
    if (value == '*') return value;
    if (value.startsWith('(')) return value;

    if (value.contains('.')) {
      return value
          .split('.')
          .map((part) {
            if (part == '*') return part;
            return '"${part.replaceAll('"', '""')}"';
          })
          .join('.');
    }
    return '"${value.replaceAll('"', '""')}"';
  }

  /// Converts `?` positional placeholders (outside quoted strings, quoted
  /// identifiers, and SQL comments) into PostgreSQL `$1, $2, ...` syntax.
  static String toIndexedSql(String sql) {
    final buffer = StringBuffer();
    var index = 1;
    var inSingleQuote = false;
    var inDoubleQuote = false;
    var inLineComment = false;
    var inBlockComment = false;

    for (var i = 0; i < sql.length; i++) {
      final char = sql[i];
      final next = i + 1 < sql.length ? sql[i + 1] : '';

      if (inLineComment) {
        buffer.write(char);
        if (char == '\n') inLineComment = false;
        continue;
      }

      if (inBlockComment) {
        buffer.write(char);
        if (char == '*' && next == '/') {
          buffer.write('/');
          i++;
          inBlockComment = false;
        }
        continue;
      }

      if (inSingleQuote) {
        buffer.write(char);
        if (char == '\'' && next == '\'') {
          buffer.write(next);
          i++;
        } else if (char == '\'') {
          inSingleQuote = false;
        }
        continue;
      }

      if (inDoubleQuote) {
        buffer.write(char);
        if (char == '"' && next == '"') {
          buffer.write(next);
          i++;
        } else if (char == '"') {
          inDoubleQuote = false;
        }
        continue;
      }

      if (char == '-' && next == '-') {
        buffer.write('--');
        i++;
        inLineComment = true;
        continue;
      }

      if (char == '/' && next == '*') {
        buffer.write('/*');
        i++;
        inBlockComment = true;
        continue;
      }

      if (char == '\'') {
        inSingleQuote = true;
        buffer.write(char);
        continue;
      }

      if (char == '"') {
        inDoubleQuote = true;
        buffer.write(char);
        continue;
      }

      if (char == '?') {
        buffer.write('\$${index++}');
      } else {
        buffer.write(char);
      }
    }

    return buffer.toString();
  }

  @override
  String compileSelect(Map<String, dynamic> query) {
    final components = <String>[];

    final columns = query['columns'] as List<dynamic>?;
    final distinct = query['distinct'] as bool? ?? false;
    final select = distinct ? 'SELECT DISTINCT' : 'SELECT';

    if (columns == null || columns.isEmpty) {
      components.add('$select *');
    } else {
      components.add(
        '$select ${columns.map((c) {
          if (c is Map && c['type'] == 'Raw') return c['sql'];
          return wrap(c.toString());
        }).join(', ')}',
      );
    }

    if (query['table'] != null) {
      components.add(compileFrom(query['table'] as String));
    }

    if (query['joins'] != null) {
      final joins = compileJoins(query['joins'] as List<Map<String, dynamic>>);
      if (joins.isNotEmpty) components.add(joins);
    }

    if (query['wheres'] != null) {
      final wheres = compileWheres(
        query['wheres'] as List<Map<String, dynamic>>,
      );
      if (wheres.isNotEmpty) components.add(wheres);
    }

    if (query['groups'] != null) {
      final groups = compileGroups(query['groups'] as List<String>);
      if (groups.isNotEmpty) components.add(groups);
    }

    if (query['havings'] != null) {
      final havings = compileHavings(
        query['havings'] as List<Map<String, dynamic>>,
      );
      if (havings.isNotEmpty) components.add(havings);
    }

    if (query['orders'] != null) {
      final orders = compileOrders(
        query['orders'] as List<Map<String, dynamic>>,
      );
      if (orders.isNotEmpty) components.add(orders);
    }

    if (query['limit'] != null) {
      components.add(compileLimit(query['limit'] as int));
    }

    if (query['offset'] != null) {
      components.add(compileOffset(query['offset'] as int));
    }

    if (query['lock'] != null) {
      components.add(query['lock'] as String);
    }

    if (query['unions'] != null && (query['unions'] as List).isNotEmpty) {
      components.add(
        compileUnions(query['unions'] as List<Map<String, dynamic>>),
      );
    }

    return components.join(' ');
  }

  /// Compiles UNION / UNION ALL clauses.
  String compileUnions(List<Map<String, dynamic>> unions) {
    final buffer = StringBuffer();
    for (final union in unions) {
      final joiner = (union['all'] as bool? ?? false)
          ? ' UNION ALL '
          : ' UNION ';
      buffer.write('$joiner${(union['query'] as dynamic).toSql()}');
    }
    return buffer.toString();
  }

  @override
  String compileHavings(List<Map<String, dynamic>> havings) {
    if (havings.isEmpty) return '';

    final sql = havings
        .map((having) {
          final boolean = (having['boolean'] as String?) ?? 'AND';
          return '$boolean ${wrap(having['column'] as String)} ${having['operator']} ?';
        })
        .join(' ');

    return 'HAVING ${sql.replaceFirst(RegExp(r'^(AND|OR) '), '')}';
  }

  @override
  String compileWheres(List<Map<String, dynamic>> wheres) {
    if (wheres.isEmpty) return '';

    final lines = <String>[];
    for (final where in wheres) {
      final type = where['type'] as String;
      final boolean = where['boolean'] as String;

      String sql;
      switch (type) {
        case 'Raw':
          sql = where['sql'] as String;
          break;
        case 'Basic':
          sql = '${wrap(where['column'] as String)} ${where['operator']} ?';
          break;
        case 'In':
          final values = where['values'] as List;
          if (values.isEmpty) {
            sql = '0 = 1';
          } else {
            final placeholders = List.filled(values.length, '?').join(', ');
            sql = '${wrap(where['column'] as String)} IN ($placeholders)';
          }
          break;
        case 'NotIn':
          final values = where['values'] as List;
          if (values.isEmpty) {
            sql = '1 = 1';
          } else {
            final placeholders = List.filled(values.length, '?').join(', ');
            sql = '${wrap(where['column'] as String)} NOT IN ($placeholders)';
          }
          break;
        case 'Null':
          sql = '${wrap(where['column'] as String)} IS NULL';
          break;
        case 'NotNull':
          sql = '${wrap(where['column'] as String)} IS NOT NULL';
          break;
        case 'Between':
          sql = '${wrap(where['column'] as String)} BETWEEN ? AND ?';
          break;
        case 'NotBetween':
          sql = '${wrap(where['column'] as String)} NOT BETWEEN ? AND ?';
          break;
        case 'Date':
          sql =
              'CAST(${wrap(where['column'] as String)} AS DATE) ${where['operator']} ?';
          break;
        case 'Time':
          sql =
              'CAST(${wrap(where['column'] as String)} AS TIME) ${where['operator']} ?';
          break;
        case 'Year':
          sql =
              'EXTRACT(YEAR FROM ${wrap(where['column'] as String)}) ${where['operator']} ?';
          break;
        case 'Month':
          sql =
              'EXTRACT(MONTH FROM ${wrap(where['column'] as String)}) ${where['operator']} ?';
          break;
        case 'Day':
          sql =
              'EXTRACT(DAY FROM ${wrap(where['column'] as String)}) ${where['operator']} ?';
          break;
        case 'Column':
          sql =
              '${wrap(where['first'] as String)} ${where['operator']} ${wrap(where['second'] as String)}';
          break;
        case 'Nested':
          final nestedQuery = where['query'];
          final nestedWheres =
              (nestedQuery as dynamic).wheres as List<Map<String, dynamic>>;

          final nestedSql = compileWheres(nestedWheres);
          if (nestedSql.isEmpty) continue;

          var cleanSql = nestedSql.replaceFirst('WHERE ', '');
          cleanSql = cleanSql.replaceFirst(RegExp(r'^(AND|OR)\s+'), '');
          sql = '($cleanSql)';
          break;
        case 'InSub':
          final subquery = (where['query'] as dynamic).toSql();
          sql = '${wrap(where['column'] as String)} IN ($subquery)';
          break;
        case 'NotInSub':
          final subquery = (where['query'] as dynamic).toSql();
          sql = '${wrap(where['column'] as String)} NOT IN ($subquery)';
          break;
        case 'Exists':
          final subquery = (where['query'] as dynamic).toSql();
          sql = 'EXISTS ($subquery)';
          break;
        case 'NotExists':
          final subquery = (where['query'] as dynamic).toSql();
          sql = 'NOT EXISTS ($subquery)';
          break;
        case 'FullText':
          final columns = (where['columns'] as List<String>)
              .map((c) => "coalesce(${wrap(c)}::text, '')")
              .join(" || ' ' || ");
          sql =
              "to_tsvector('english', $columns) @@ plainto_tsquery('english', ?)";
          break;
        case 'BetweenColumns':
          sql =
              '${wrap(where['column'] as String)} BETWEEN ${wrap(where['start'] as String)} AND ${wrap(where['end'] as String)}';
          break;
        case 'NotBetweenColumns':
          sql =
              '${wrap(where['column'] as String)} NOT BETWEEN ${wrap(where['start'] as String)} AND ${wrap(where['end'] as String)}';
          break;
        case 'JsonContains':
          final col = wrap(where['column'] as String);
          if (where['path'] != null) {
            sql = 'jsonb_extract_path($col::jsonb, ?)::jsonb @> ?::jsonb';
          } else {
            sql = '$col::jsonb @> ?::jsonb';
          }
          break;
        case 'JsonContainsKey':
          sql = 'jsonb_exists(${wrap(where['column'] as String)}::jsonb, ?)';
          break;
        case 'JsonDoesntContain':
          final col = wrap(where['column'] as String);
          if (where['path'] != null) {
            sql = 'NOT (jsonb_extract_path($col::jsonb, ?)::jsonb @> ?::jsonb)';
          } else {
            sql = 'NOT ($col::jsonb @> ?::jsonb)';
          }
          break;
        case 'JsonLength':
          final col = wrap(where['column'] as String);
          sql =
              "jsonb_array_length(COALESCE($col::jsonb, '[]'::jsonb)) ${where['operator']} ?";
          break;
        default:
          continue;
      }

      if (lines.isNotEmpty) {
        sql = '$boolean $sql';
      }
      lines.add(sql);
    }

    if (lines.isEmpty) return '';
    return 'WHERE ${lines.join(' ')}';
  }

  @override
  String compileInsert(
    Map<String, dynamic> query,
    Map<String, dynamic> values,
  ) {
    final table = wrapTable(query['table'] as String);
    if (values.isEmpty) {
      return 'INSERT INTO $table DEFAULT VALUES RETURNING *';
    }
    final columns = values.keys.map(wrap).join(', ');
    final placeholders = values.keys.map((_) => '?').join(', ');

    return 'INSERT INTO $table ($columns) VALUES ($placeholders) RETURNING *';
  }

  @override
  String compileInsertMany(
    Map<String, dynamic> query,
    List<Map<String, dynamic>> values,
  ) {
    final table = wrapTable(query['table'] as String);
    final columns = values.first.keys.map(wrap).join(', ');
    final rowPlaceholders =
        '(${List.filled(values.first.length, '?').join(', ')})';
    final placeholders = List.filled(values.length, rowPlaceholders).join(', ');

    return 'INSERT INTO $table ($columns) VALUES $placeholders RETURNING *';
  }

  @override
  String compileUpsert(
    Map<String, dynamic> query,
    List<Map<String, dynamic>> values,
    List<String> uniqueBy, [
    List<String>? update,
  ]) {
    final table = wrapTable(query['table'] as String);
    final columns = values.first.keys.map(wrap).join(', ');
    final rowPlaceholders =
        '(${List.filled(values.first.length, '?').join(', ')})';
    final placeholders = List.filled(values.length, rowPlaceholders).join(', ');

    final conflictCols = uniqueBy.map(wrap).join(', ');
    final updateCols =
        update ??
        values.first.keys.where((k) => !uniqueBy.contains(k)).toList();

    if (updateCols.isEmpty) {
      return 'INSERT INTO $table ($columns) VALUES $placeholders ON CONFLICT ($conflictCols) DO NOTHING';
    }

    final updateSql = updateCols
        .map((col) {
          final wrapped = wrap(col);
          return '$wrapped = EXCLUDED.$wrapped';
        })
        .join(', ');

    return 'INSERT INTO $table ($columns) VALUES $placeholders ON CONFLICT ($conflictCols) DO UPDATE SET $updateSql';
  }

  /// Compiles an `INSERT ... ON CONFLICT DO NOTHING` statement.
  String compileInsertOrIgnore(
    Map<String, dynamic> query,
    Map<String, dynamic> values,
  ) {
    final table = wrapTable(query['table'] as String);
    final columns = values.keys.map(wrap).join(', ');
    final placeholders = values.keys.map((_) => '?').join(', ');

    return 'INSERT INTO $table ($columns) VALUES ($placeholders) ON CONFLICT DO NOTHING';
  }

  @override
  String compileUpdate(
    Map<String, dynamic> query,
    Map<String, dynamic> values,
  ) {
    final table = wrapTable(query['table'] as String);
    final columns = values.keys.map((key) => '${wrap(key)} = ?').join(', ');
    final wheres = compileWheres(
      (query['wheres'] as List<Map<String, dynamic>>?) ?? const [],
    );

    return 'UPDATE $table SET $columns $wheres'.trim();
  }

  @override
  String compileDelete(Map<String, dynamic> query) {
    final table = wrapTable(query['table'] as String);
    final wheres = compileWheres(
      (query['wheres'] as List<Map<String, dynamic>>?) ?? const [],
    );

    return 'DELETE FROM $table $wheres'.trim();
  }

  @override
  String compileIncrement(
    Map<String, dynamic> query,
    String column,
    int amount,
  ) {
    final table = wrapTable(query['table'] as String);
    final wrappedCol = wrap(column);
    final wheres = compileWheres(
      (query['wheres'] as List<Map<String, dynamic>>?) ?? const [],
    );

    final sign = amount >= 0 ? '+' : '-';
    final absAmount = amount.abs();

    return 'UPDATE $table SET $wrappedCol = $wrappedCol $sign $absAmount $wheres'
        .trim();
  }

  @override
  String compileIncrementEach(
    Map<String, dynamic> query,
    Map<String, int> columns,
    Map<String, dynamic> extras,
  ) {
    final table = wrapTable(query['table'] as String);
    final wheres = compileWheres(
      (query['wheres'] as List<Map<String, dynamic>>?) ?? const [],
    );

    final updates = <String>[];
    columns.forEach((col, amount) {
      final wrapped = wrap(col);
      final sign = amount >= 0 ? '+' : '-';
      updates.add('$wrapped = $wrapped $sign ${amount.abs()}');
    });

    extras.forEach((col, _) {
      updates.add('${wrap(col)} = ?');
    });

    return 'UPDATE $table SET ${updates.join(', ')} $wheres'.trim();
  }
}
