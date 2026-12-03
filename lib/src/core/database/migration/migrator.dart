import 'dart:convert';

import '../../../application/khadem.dart';
import '../../../contracts/database/migration_file.dart';
import '../../../contracts/database/schema_builder.dart';
import '../../../support/exceptions/database_exception.dart';
import '../database.dart';
import '../database_drivers/postgres/postgres_driver.dart';
import '../database_drivers/sqlite/sqlite_connection.dart';
import '../schema/blueprint.dart';
import '../schema/recording_schema_builder.dart';
import '../schema/schema_inspector.dart';
import '../schema/table_diff.dart';
import '../utils/database_identifier.dart';
import 'migration_lock.dart';

class Migrator {
  final DatabaseManager manager;
  final List<MigrationFile> _migrations = [];
  late final SchemaBuilder _schemaBuilder;
  final bool useLock;
  final Duration lockTimeout;
  final Duration lockLease;
  final String lockName;
  MigrationLock? _lock;

  SchemaBuilder get schemaBuilder => _schemaBuilder;

  Migrator(
    this.manager, {
    this.useLock = true,
    this.lockTimeout = const Duration(seconds: 10),
    this.lockLease = const Duration(minutes: 5),
    this.lockName = 'khadem_migrations',
  }) {
    _schemaBuilder = manager.schemaBuilder;
  }

  /// Acquires an advisory migration lock (when [useLock] is true) and executes [action].
  Future<R> _runLocked<R>(Future<R> Function() action) async {
    if (!useLock) {
      return action();
    }
    _lock ??= MigrationLock(
      manager.connection(),
      lockName: lockName,
      timeout: lockTimeout,
      leaseDuration: lockLease,
    );
    return _lock!.runLocked(action);
  }

  void registerAll(List<MigrationFile> migrations) {
    _migrations.addAll(migrations);
  }

  /// Run pending migrations, and synchronize in-place schema changes for previously ran migrations.
  Future<void> upAll({bool step = false}) async {
    await _runLocked(() async {
      await _ensureDatabaseExists();
      await _ensureMigrationTable();

      final inspector = SchemaInspector(manager.connection());
      final ran = await _ranMigrations();
      final batch = await _getNextBatchNumber();

      Khadem.logger.info('🚀 Starting migration process (Batch $batch)...');

      // -------------------------------------------------------------------------
      // Phase 1: In-Place Migration Synchronization (Way 1)
      // If the developer modified an already-ran migration file, detect schema diffs
      // and alter the database table directly.
      // -------------------------------------------------------------------------
      int inPlaceUpdated = 0;
      for (final migration in _migrations) {
        if (!ran.contains(migration.name)) continue;

        final recorder = RecordingSchemaBuilder();
        await migration.up(recorder);

        bool tableAltered = false;
        final targetBlueprints = [
          ...recorder.createdTables,
          ...recorder.alteredTables,
        ];

        for (final blueprint in targetBlueprints) {
          final tableName = blueprint.table;
          if (!await inspector.hasTable(tableName)) continue;

          final actualCols = await inspector.getTableColumns(tableName);
          final diff = TableDiff.calculate(blueprint, actualCols);

          if (diff.hasChanges) {
            Khadem.logger.info(
              '🔄 In-place schema changes detected in [${migration.name}] for table "$tableName"',
            );
            _applyTableDiff(tableName, diff);
            await _executeSchemaQueries();
            tableAltered = true;
          }
        }

        if (tableAltered) {
          await manager
              .table('migrations')
              .where('name', '=', migration.name)
              .update({'migrated_at': DateTime.now().toUtc()});
          Khadem.logger.info(
            '✅ Synchronized table with modified migration: ${migration.name}',
          );
          inPlaceUpdated++;
        }
      }

      // -------------------------------------------------------------------------
      // Phase 2: Pending Migrations Execution (Way 2 & Standard)
      // If a new migration file targets an existing table, auto-convert CREATE to ALTER.
      // -------------------------------------------------------------------------
      int count = 0;
      for (final migration in _migrations) {
        if (ran.contains(migration.name)) {
          continue;
        }

        Khadem.logger.info('⚙️ Migrating: ${migration.name}');
        final startTime = DateTime.now();

        try {
          final recorder = RecordingSchemaBuilder();
          await migration.up(recorder);

          final alteredMeta = <String, Map<String, dynamic>>{};

          // 1. Process tables defined via builder.create()
          for (final blueprint in recorder.createdTables) {
            final tableName = blueprint.table;
            if (await inspector.hasTable(tableName)) {
              // Table already exists! Convert CREATE to ALTER TABLE
              Khadem.logger.info(
                'ℹ️ Table "$tableName" already exists. Converting CREATE to ALTER TABLE for [${migration.name}].',
              );
              final actualCols = await inspector.getTableColumns(tableName);
              final diff = TableDiff.calculate(blueprint, actualCols);
              _applyTableDiff(tableName, diff);

              final addedNames = diff.addedColumns.map((c) => c.name).toList();
              alteredMeta[tableName] = {
                'added_columns': addedNames,
                'is_auto_alter': true,
              };
            } else {
              // Normal table creation
              schemaBuilder.create(tableName, (table) {
                _copyBlueprint(blueprint, table);
              });
            }
          }

          // 2. Process tables defined via builder.table() / builder.alter()
          for (final blueprint in recorder.alteredTables) {
            final tableName = blueprint.table;
            schemaBuilder.table(tableName, (table) {
              _copyBlueprint(blueprint, table);
            });

            final addedNames = blueprint.columns.map((c) => c.name).toList();
            alteredMeta[tableName] = {
              'added_columns': addedNames,
              'is_auto_alter': false,
            };
          }

          // 3. Process dropped tables
          for (final tableName in recorder.droppedTables) {
            schemaBuilder.drop(tableName);
          }

          await _executeSchemaQueries();

          final metaJson = alteredMeta.isNotEmpty
              ? jsonEncode({'altered_tables': alteredMeta})
              : null;
          await _markAsRan(migration.name, batch, meta: metaJson);

          final duration = DateTime.now().difference(startTime).inMilliseconds;
          Khadem.logger.info('✅ Migrated:  ${migration.name} (${duration}ms)');
          count++;

          if (step) break;
        } catch (e) {
          Khadem.logger.error('❌ Migration failed: ${migration.name}');
          Khadem.logger.error(e.toString());
          rethrow;
        }
      }

      if (count == 0 && inPlaceUpdated == 0) {
        Khadem.logger.info('✨ Nothing to migrate.');
      } else {
        Khadem.logger.info(
          '🎉 Migration complete: $count new migration(s) ran, $inPlaceUpdated in-place schema(s) updated.',
        );
      }
    });
  }

  /// Rollback the last migration operation.
  Future<void> rollback({int steps = 0}) async {
    await _runLocked(() async {
      final ran = await _getMigrationsToRollback(steps);

      if (ran.isEmpty) {
        Khadem.logger.info('✨ Nothing to rollback.');
        return;
      }

      Khadem.logger.info('Rolling back migrations...');

      for (final migrationRecord in ran) {
        await _rollbackSingleRecord(migrationRecord);
      }
    });
  }

  /// Reset all migrations in reverse order.
  Future<void> reset() async {
    await _runLocked(() async {
      Khadem.logger.warning('⚠️ Resetting all migrations...');
      final ran = await _getMigrationsToRollback(0);

      for (final migrationRecord in ran) {
        await _rollbackSingleRecord(migrationRecord);
      }

      Khadem.logger.info('✅ Database reset completed.');
    });
  }

  /// Helper to safely rollback a single migration record.
  Future<void> _rollbackSingleRecord(
    Map<String, dynamic> migrationRecord,
  ) async {
    final name = migrationRecord['name'] as String;
    final migration = _findMigration(name);

    Khadem.logger.info('⚙️ Rolling back: $name');
    final startTime = DateTime.now();

    try {
      final metaRaw = migrationRecord['meta'];
      final meta = metaRaw != null && metaRaw.toString().isNotEmpty
          ? (jsonDecode(metaRaw.toString()) as Map<String, dynamic>)
          : null;
      final alteredTables = meta?['altered_tables'] as Map<String, dynamic>?;

      final recorder = RecordingSchemaBuilder();
      await migration.down(recorder);

      // 1. Process dropped tables in down()
      for (final tableName in recorder.droppedTables) {
        if (alteredTables != null && alteredTables.containsKey(tableName)) {
          // This was an alter migration on an existing table.
          // DO NOT drop table! Safely drop only the columns that were added.
          final addedCols = List<String>.from(
            alteredTables[tableName]['added_columns'] ?? [],
          );
          if (addedCols.isNotEmpty) {
            Khadem.logger.info(
              '🛡️ Safe rollback: Dropping added columns (${addedCols.join(', ')}) from "$tableName" instead of dropping table.',
            );
            schemaBuilder.dropColumns(tableName, addedCols);
          }
        } else {
          schemaBuilder.drop(tableName);
        }
      }

      // 2. Process explicit table alterations in down()
      for (final blueprint in recorder.alteredTables) {
        final tableName = blueprint.table;
        schemaBuilder.table(tableName, (table) {
          _copyBlueprint(blueprint, table);
        });
      }

      // 3. Fallback: If down() was empty but alteredTables has added columns, drop them
      if (alteredTables != null &&
          recorder.droppedTables.isEmpty &&
          recorder.alteredTables.isEmpty) {
        for (final entry in alteredTables.entries) {
          final tableName = entry.key;
          final addedCols = List<String>.from(
            entry.value['added_columns'] ?? [],
          );
          if (addedCols.isNotEmpty) {
            Khadem.logger.info(
              '🛡️ Safe rollback: Dropping added columns (${addedCols.join(', ')}) from "$tableName".',
            );
            schemaBuilder.dropColumns(tableName, addedCols);
          }
        }
      }

      await _executeSchemaQueries();
      await _removeFromRan(name);

      final duration = DateTime.now().difference(startTime).inMilliseconds;
      Khadem.logger.info('✅ Rolled back: $name (${duration}ms)');
    } catch (e) {
      Khadem.logger.error('❌ Rollback failed: $name');
      Khadem.logger.error(e.toString());
      rethrow;
    }
  }

  /// Refresh the database (Reset + Up).
  Future<void> refresh() async {
    await _runLocked(() async {
      Khadem.logger.warning('🔁 Refreshing database...');
      await reset();
      await upAll();
      Khadem.logger.info('✅ Database refreshed.');
    });
  }

  /// Drop all tables and re-run migrations.
  Future<void> fresh() async {
    await _runLocked(() async {
      Khadem.logger.warning(
        '🧨 Dropping all tables and re-running migrations...',
      );
      await _dropAllTables();
      await _ensureMigrationTable();
      await upAll();
      Khadem.logger.info('✅ Database fresh completed.');
    });
  }

  Future<void> status() async {
    await _ensureDatabaseExists();
    await _ensureMigrationTable();

    final ran = await _getRanMigrationsWithDetails();
    final ranNames = ran.map((m) => m['name'] as String).toSet();

    Khadem.logger.info('\n📊 Migration Status:');
    Khadem.logger.info('--------------------------------------------------');
    Khadem.logger.info(
      '| Status   | Migration Name                           | Batch |',
    );
    Khadem.logger.info('--------------------------------------------------');

    for (final migration in _migrations) {
      final isRan = ranNames.contains(migration.name);
      final status = isRan ? '✅ Ran  ' : '❌ Pending';
      final batch = isRan
          ? ran
                .firstWhere((m) => m['name'] == migration.name)['batch']
                .toString()
          : '-';

      Khadem.logger.info(
        '| $status | ${migration.name.padRight(36)} | ${batch.padRight(5)} |',
      );
    }
    Khadem.logger.info('--------------------------------------------------\n');
  }

  void _applyTableDiff(String tableName, TableDiff diff) {
    if (!diff.hasChanges) return;

    schemaBuilder.table(tableName, (table) {
      for (final col in diff.addedColumns) {
        table.raw(col);
      }
      for (final col in diff.modifiedColumns) {
        table.raw(col..change());
      }
      for (final col in diff.droppedColumns) {
        table.dropColumn(col);
      }
      for (final entry in diff.renamedColumns.entries) {
        table.renameColumn(entry.key, entry.value);
      }
      for (final idx in diff.dropIndexes) {
        table.dropIndex(idx);
      }
      for (final fk in diff.dropForeignKeys) {
        table.dropForeign(fk);
      }
    });
  }

  void _copyBlueprint(Blueprint source, Blueprint target) {
    target.isAlter = source.isAlter;
    for (final col in source.columns) {
      target.raw(col);
    }
    for (final col in source.dropColumns) {
      target.dropColumn(col);
    }
    for (final entry in source.renameColumns.entries) {
      target.renameColumn(entry.key, entry.value);
    }
    for (final idx in source.indexes) {
      target.indexes.add(idx);
    }
    for (final u in source.uniques) {
      target.uniques.add(u);
    }
    for (final idx in source.dropIndexes) {
      target.dropIndex(idx);
    }
    for (final fk in source.dropForeignKeys) {
      target.dropForeign(fk);
    }
    if (source.primaryKey != null) {
      target.primaryKey = source.primaryKey;
    }
  }

  MigrationFile _findMigration(String name) {
    return _migrations.firstWhere(
      (m) => m.name == name,
      orElse: () => throw DatabaseException('Migration "$name" not found.'),
    );
  }

  Future<void> _ensureMigrationTable() async {
    schemaBuilder.createIfNotExists('migrations', (table) {
      table.id();
      table.string('name');
      table.integer('batch');
      table.timestamp('migrated_at').nullable();
      table.text('meta').nullable();
    });

    await _executeSchemaQueries();

    // Ensure 'meta' column exists on existing migrations table
    try {
      final inspector = SchemaInspector(manager.connection());
      if (await inspector.hasTable('migrations')) {
        final hasMeta = await inspector.hasColumn('migrations', 'meta');
        if (!hasMeta) {
          schemaBuilder.table('migrations', (table) {
            table.text('meta').nullable();
          });
          await _executeSchemaQueries();
        }
      }
    } catch (_) {
      // Ignore if table check fails in transient environments
    }
  }

  Future<int> _getNextBatchNumber() async {
    final result = await manager.table('migrations').max('batch');
    return result.toInt() + 1;
  }

  Future<void> _markAsRan(String name, int batch, {String? meta}) async {
    final data = <String, dynamic>{
      'name': name,
      'batch': batch,
      'migrated_at': DateTime.now().toUtc(),
    };
    if (meta != null) {
      data['meta'] = meta;
    }
    await manager.table('migrations').insert(data);
  }

  Future<void> _removeFromRan(String name) async {
    await manager.table('migrations').where('name', '=', name).delete();
  }

  Future<List<String>> _ranMigrations() async {
    try {
      final results = await manager.table('migrations').select(['name']).get();
      return List<String>.from(results.map((row) => row['name']));
    } catch (e) {
      return [];
    }
  }

  Future<List<Map<String, dynamic>>> _getRanMigrationsWithDetails() async {
    try {
      final results = await manager.table('migrations').orderBy('id').get();
      return results.cast<Map<String, dynamic>>();
    } catch (e) {
      return [];
    }
  }

  Future<List<Map<String, dynamic>>> _getMigrationsToRollback(int steps) async {
    final query = manager.table('migrations').orderBy('id', direction: 'DESC');

    if (steps > 0) {
      query.limit(steps);
    } else {
      final lastBatch = await manager.table('migrations').max('batch');
      query.where('batch', '=', lastBatch);
    }

    final results = await query.get();
    return results.cast<Map<String, dynamic>>();
  }

  Future<void> _dropAllTables() async {
    final dbConnection = manager.connection();

    if (dbConnection is SQLiteConnection) {
      await _dropAllTablesSQLite(dbConnection);
      return;
    }

    if (dbConnection is PostgreSQLConnection) {
      await _dropAllTablesPostgres(dbConnection);
      return;
    }

    final response = await dbConnection.execute('SHOW TABLES');
    final tables = response.data;
    if (tables == null || tables.isEmpty) return;

    final dbName = Khadem.config.get('database.database') as String;
    final key = 'Tables_in_$dbName';

    await dbConnection.execute('SET FOREIGN_KEY_CHECKS = 0');
    for (final row in tables) {
      final tableName = (row[key] ?? row.values.first).toString();
      if (tableName == MigrationLock.lockTable) {
        continue;
      }
      await dbConnection.execute('DROP TABLE IF EXISTS `$tableName`');
    }
    await dbConnection.execute('SET FOREIGN_KEY_CHECKS = 1');
  }

  Future<void> _dropAllTablesSQLite(SQLiteConnection connection) async {
    await connection.unprepared('PRAGMA foreign_keys = OFF');

    try {
      final response = await connection.execute(
        "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'",
      );

      final tables = response.data;
      if (tables != null) {
        for (final row in tables) {
          final tableName = row['name']?.toString();
          if (tableName == null || tableName == MigrationLock.lockTable) {
            continue;
          }
          await connection.execute('DROP TABLE IF EXISTS "$tableName"');
        }
      }
    } finally {
      await connection.unprepared('PRAGMA foreign_keys = ON');
    }
  }

  Future<void> _dropAllTablesPostgres(PostgreSQLConnection connection) async {
    final response = await connection.execute(
      'SELECT tablename FROM pg_tables WHERE schemaname = CURRENT_SCHEMA()',
    );
    final tables = response.data;
    if (tables == null) return;

    for (final row in tables as List) {
      final tableName = (row as Map)['tablename']?.toString();
      if (tableName == null || tableName == MigrationLock.lockTable) {
        continue;
      }
      final safe = tableName.replaceAll('"', '""');
      await connection.execute('DROP TABLE IF EXISTS "$safe" CASCADE');
    }
  }

  Future<void> _executeSchemaQueries() async {
    final queries = List<String>.from(schemaBuilder.queries);
    schemaBuilder.queries.clear();

    for (final sql in queries) {
      await manager.connection().execute(sql);
    }
  }

  Future<void> _ensureDatabaseExists() async {
    final dbConnection = manager.connection();

    if (dbConnection is SQLiteConnection ||
        dbConnection is PostgreSQLConnection) {
      return;
    }

    final configuredName = Khadem.config.get('database.database') as String;
    final dbName = DatabaseIdentifier.validateMySqlDatabaseName(configuredName);
    final quotedDbName = DatabaseIdentifier.quoteMySqlIdentifier(dbName);

    try {
      await dbConnection.execute('USE $quotedDbName');
    } catch (_) {
      Khadem.logger.info('🔧 Auto-creating database "$dbName"...');
      await dbConnection.execute('CREATE DATABASE IF NOT EXISTS $quotedDbName');
      Khadem.logger.info('✅ Database "$dbName" created.');
      await dbConnection.execute('USE $quotedDbName');
    }
  }
}
