import '../database.dart';

/// Persisted execution metadata row from the `seeders` tracking table.
class SeederRecord {
  /// Seeder identifier.
  final String name;

  /// Execution batch number.
  final int batch;

  /// Environment name under which the run occurred.
  final String? environment;

  /// Duration of execution in milliseconds.
  final int durationMs;

  /// UTC timestamp when the seeder ran.
  final DateTime? seededAt;

  /// Creates a [SeederRecord].
  const SeederRecord({
    required this.name,
    required this.batch,
    required this.durationMs,
    this.environment,
    this.seededAt,
  });

  /// Hydrates a [SeederRecord] from a database row map.
  factory SeederRecord.fromMap(Map<String, dynamic> row) {
    final rawBatch = row['batch'];
    final batch = rawBatch is int
        ? rawBatch
        : int.tryParse(rawBatch?.toString() ?? '') ?? 0;

    final rawDuration = row['duration_ms'];
    final durationMs = rawDuration is int
        ? rawDuration
        : int.tryParse(rawDuration?.toString() ?? '') ?? 0;

    final rawSeededAt = row['seeded_at'];
    DateTime? seededAt;
    if (rawSeededAt is DateTime) {
      seededAt = rawSeededAt.toUtc();
    } else if (rawSeededAt != null) {
      seededAt = DateTime.tryParse(rawSeededAt.toString())?.toUtc();
    }

    return SeederRecord(
      name: row['name']?.toString() ?? '',
      batch: batch,
      environment: row['environment']?.toString(),
      durationMs: durationMs,
      seededAt: seededAt,
    );
  }
}

/// Manages the `seeders` tracking table across SQLite and MySQL connections.
class SeederTracker {
  /// Database table name storing historical seeder execution logs.
  static const String tableName = 'seeders';

  final DatabaseManager _db;

  /// Creates a [SeederTracker] backed by [_db].
  SeederTracker(this._db);

  /// Ensures the `seeders` history table exists.
  Future<void> ensureTable() async {
    final schema = _db.schemaBuilder;
    schema.createIfNotExists(tableName, (table) {
      table.id();
      table.string('name');
      table.integer('batch');
      table.string('environment').nullable();
      table.integer('duration_ms').defaultsTo(0);
      table.timestamp('seeded_at').nullable();
    });

    final queries = List<String>.from(schema.queries);
    schema.queries.clear();

    final conn = _db.connection();
    for (final sql in queries) {
      await conn.execute(sql);
    }
  }

  /// Computes the next sequential batch number.
  Future<int> nextBatchNumber() async {
    await ensureTable();
    final currentMax = await _db.table(tableName).max('batch');
    return currentMax.toInt() + 1;
  }

  /// Inserts an execution record for [name].
  Future<void> recordExecution({
    required String name,
    required int batch,
    required String environment,
    required int durationMs,
  }) async {
    await ensureTable();
    await _db.table(tableName).insert({
      'name': name,
      'batch': batch,
      'environment': environment,
      'duration_ms': durationMs,
      'seeded_at': DateTime.now().toUtc(),
    });
  }

  /// Returns `true` if [name] has at least one recorded execution.
  Future<bool> hasRan(String name) async {
    await ensureTable();
    return _db.table(tableName).where('name', '=', name).exists();
  }

  /// Returns the latest [SeederRecord] per seeder name.
  Future<Map<String, SeederRecord>> latestBySeeder() async {
    await ensureTable();
    final rows = await _db.table(tableName).orderBy('id').get();
    final map = <String, SeederRecord>{};
    for (final row in rows) {
      final record = SeederRecord.fromMap(row);
      if (record.name.isNotEmpty) {
        map[record.name] = record;
      }
    }
    return map;
  }

  /// Deletes history rows for [name], or clears the whole tracking table when
  /// [name] is omitted.
  Future<void> clear({String? name}) async {
    await ensureTable();
    if (name != null && name.isNotEmpty) {
      await _db.table(tableName).where('name', '=', name).delete();
    } else {
      await _db.table(tableName).delete();
    }
  }
}
