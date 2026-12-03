import 'dart:typed_data';

import 'package:khadem/contracts.dart';
import 'package:khadem/database/drivers.dart';
import 'package:khadem/database/migrations.dart';
import 'package:khadem/database/schema.dart';
import 'package:postgres/postgres.dart' as pg;
import 'package:test/test.dart';

class _InMemoryConfig implements ConfigInterface {
  final Map<String, dynamic> _data;

  _InMemoryConfig(this._data);

  @override
  T? get<T>(String key, [T? defaultValue]) {
    if (_data.containsKey(key)) return _data[key] as T?;
    dynamic current = _data;
    for (final part in key.split('.')) {
      if (current is Map && current.containsKey(part)) {
        current = current[part];
      } else {
        return defaultValue;
      }
    }
    return current as T? ?? defaultValue;
  }

  @override
  void set(String key, dynamic value) => _data[key] = value;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordedPgCall {
  final String sql;
  final List<dynamic> bindings;
  final bool simple;

  const _RecordedPgCall(this.sql, this.bindings, this.simple);
}

class _FakePostgreSQLClient implements PostgreSQLClient {
  bool open = true;
  int closeCount = 0;
  final List<_RecordedPgCall> calls = [];
  Future<PostgreSQLRawResult> Function(String sql, List<dynamic> bindings)?
  onExecute;

  @override
  bool get isOpen => open;

  @override
  Future<PostgreSQLRawResult> execute(
    String sql, {
    List<dynamic> bindings = const [],
    bool simple = false,
    Duration? timeout,
  }) async {
    calls.add(_RecordedPgCall(sql, List<dynamic>.from(bindings), simple));
    if (onExecute != null) {
      return onExecute!(sql, bindings);
    }
    return const PostgreSQLRawResult();
  }

  @override
  Future<void> close({bool force = false}) async {
    open = false;
    closeCount++;
  }
}

void main() {
  group('PostgreSQLGrammar', () {
    final grammar = PostgreSQLGrammar();

    test(
      'toIndexedSql converts positional ? placeholders while ignoring strings and comments',
      () {
        const sql =
            'SELECT "col?1", \'?literal?\' FROM "users" -- comment ? ignored\n'
            'WHERE "email" = ? /* block ? comment */ AND "status" = ?';

        expect(
          PostgreSQLGrammar.toIndexedSql(sql),
          'SELECT "col?1", \'?literal?\' FROM "users" -- comment ? ignored\n'
          'WHERE "email" = \$1 /* block ? comment */ AND "status" = \$2',
        );
      },
    );

    test(
      'compiles SELECT with PostgreSQL date, jsonb, full-text, lock, and union clauses',
      () {
        final sql = grammar.compileSelect({
          'table': 'orders',
          'columns': ['orders.id', 'orders.total'],
          'distinct': true,
          'joins': <Map<String, dynamic>>[
            {
              'type': 'INNER',
              'table': 'users',
              'first': 'users.id',
              'operator': '=',
              'second': 'orders.user_id',
            },
          ],
          'wheres': <Map<String, dynamic>>[
            {
              'type': 'Year',
              'column': 'orders.created_at',
              'operator': '=',
              'boolean': 'AND',
            },
            {
              'type': 'JsonContains',
              'column': 'orders.meta',
              'value': '{"vip":true}',
              'path': null,
              'boolean': 'AND',
            },
            {
              'type': 'JsonLength',
              'column': 'orders.items',
              'operator': '>=',
              'boolean': 'AND',
            },
            {
              'type': 'FullText',
              'columns': ['orders.notes'],
              'boolean': 'AND',
            },
            {
              'type': 'In',
              'column': 'orders.id',
              'values': [],
              'boolean': 'AND',
            },
          ],
          'orders': <Map<String, dynamic>>[
            {'column': 'orders.id', 'direction': 'DESC'},
          ],
          'limit': 25,
          'offset': 50,
          'lock': 'FOR UPDATE',
        });

        expect(
          sql,
          'SELECT DISTINCT "orders"."id", "orders"."total" FROM "orders" '
          'INNER JOIN "users" ON "users"."id" = "orders"."user_id" '
          'WHERE EXTRACT(YEAR FROM "orders"."created_at") = ? '
          'AND "orders"."meta"::jsonb @> ?::jsonb '
          'AND jsonb_array_length(COALESCE("orders"."items"::jsonb, \'[]\'::jsonb)) >= ? '
          'AND to_tsvector(\'english\', coalesce("orders"."notes"::text, \'\')) @@ plainto_tsquery(\'english\', ?) '
          'AND 0 = 1 ORDER BY "orders"."id" DESC LIMIT 25 OFFSET 50 FOR UPDATE',
        );
      },
    );

    test('compiles INSERT RETURNING *, INSERT MANY, and ON CONFLICT upsert', () {
      expect(
        grammar.compileInsert({'table': 'users'}, {'name': 'Omar', 'age': 30}),
        'INSERT INTO "users" ("name", "age") VALUES (?, ?) RETURNING *',
      );
      expect(
        grammar.compileInsert({'table': 'users'}, {}),
        'INSERT INTO "users" DEFAULT VALUES RETURNING *',
      );
      expect(
        grammar.compileInsertMany(
          {'table': 'users'},
          [
            {'name': 'A', 'email': 'a@test.com'},
            {'name': 'B', 'email': 'b@test.com'},
          ],
        ),
        'INSERT INTO "users" ("name", "email") VALUES (?, ?), (?, ?) RETURNING *',
      );
      expect(
        grammar.compileUpsert(
          {'table': 'users'},
          [
            {'email': 'a@test.com', 'name': 'A', 'role': 'admin'},
          ],
          ['email'],
          ['name'],
        ),
        'INSERT INTO "users" ("email", "name", "role") VALUES (?, ?, ?) '
        'ON CONFLICT ("email") DO UPDATE SET "name" = EXCLUDED."name"',
      );
      expect(
        grammar.compileUpsert(
          {'table': 'tags'},
          [
            {'slug': 'dart'},
          ],
          ['slug'],
        ),
        'INSERT INTO "tags" ("slug") VALUES (?) ON CONFLICT ("slug") DO NOTHING',
      );
    });
  });

  group('PostgreSQLSchemaBuilder', () {
    test(
      'compiles CREATE TABLE and ALTER TABLE with PostgreSQL native types',
      () {
        final schema = PostgreSQLSchemaBuilder();

        schema.createIfNotExists('accounts', (table) {
          table.id();
          table.uuid('external_id').unique();
          table.string('name', length: 120);
          table.boolean('is_active').defaultsTo(true);
          table.decimal('balance', total: 12, places: 2).defaultsTo(0);
          table.json('metadata').nullable();
          table
              .enumColumn('status', ['pending', 'verified'])
              .defaultsTo('pending');
          table.integer('org_id').foreign('orgs').onDelete('cascade');
          table.index(['name']);
        });

        final createSql = schema.queries.first;
        expect(createSql, contains('CREATE TABLE IF NOT EXISTS "accounts"'));
        expect(createSql, contains('"id" BIGSERIAL PRIMARY KEY'));
        expect(createSql, contains('"external_id" CHAR(36) NOT NULL UNIQUE'));
        expect(createSql, contains('"name" VARCHAR(120) NOT NULL'));
        expect(
          createSql,
          contains('"is_active" BOOLEAN NOT NULL DEFAULT TRUE'),
        );
        expect(
          createSql,
          contains('"balance" NUMERIC(12, 2) NOT NULL DEFAULT 0'),
        );
        expect(createSql, contains('"metadata" JSONB NULL'));
        expect(
          createSql,
          contains(
            '"status" VARCHAR(255) NOT NULL DEFAULT \'pending\' CHECK ("status" IN (\'pending\', \'verified\'))',
          ),
        );
        expect(
          createSql,
          contains(
            'FOREIGN KEY ("org_id") REFERENCES "orgs" ("id") ON DELETE CASCADE',
          ),
        );

        schema.clear();
        schema.table('accounts', (table) {
          table.text('bio').nullable();
          table.string('name', length: 160).nullable().change();
          table.dropColumn('legacy_col');
          table.renameColumn('old_code', 'code');
        });

        expect(
          schema.queries,
          equals([
            'ALTER TABLE "accounts" ADD COLUMN "bio" TEXT NULL;',
            'ALTER TABLE "accounts" ALTER COLUMN "name" TYPE VARCHAR(160);',
            'ALTER TABLE "accounts" ALTER COLUMN "name" DROP NOT NULL;',
            'ALTER TABLE "accounts" DROP COLUMN "legacy_col";',
            'ALTER TABLE "accounts" RENAME COLUMN "old_code" TO "code";',
          ]),
        );
      },
    );
  });

  group('PostgreSQLConnection & QueryBuilder Integration', () {
    test(
      'maps typed bindings, sets search_path, and handles nested savepoint transactions',
      () async {
        final client = _FakePostgreSQLClient();
        var aliveResult = true;
        client.onExecute = (sql, bindings) async {
          if (sql == 'SELECT 1 AS alive') {
            return PostgreSQLRawResult(
              rows: aliveResult
                  ? [
                      {'alive': 1},
                    ]
                  : [],
            );
          }
          return const PostgreSQLRawResult();
        };

        final conn = PostgreSQLConnection({
          'host': 'localhost',
          'database': 'app_db',
          'schema': 'tenant_a',
        }, clientFactory: (_) async => client);

        await conn.connect();
        expect(conn.isConnected, isTrue);
        expect(client.calls.first.sql, 'SET search_path TO "tenant_a"');

        expect(await conn.ping(), isTrue);
        aliveResult = false;
        expect(await conn.ping(), isFalse);

        // Verify typed mapping
        final mapped = PostgreSQLConnection.mapTypedParameters([
          true,
          DateTime.utc(2026, 12, 3),
          Uint8List.fromList([1, 2, 3]),
          {'k': 'v'},
          12.5,
          42,
          'text',
          null,
        ]);
        expect(mapped[0].type, pg.Type.boolean);
        expect(mapped[1].type, pg.Type.timestampWithTimezone);
        expect(mapped[2].type, pg.Type.byteArray);
        expect(mapped[3].type, pg.Type.jsonb);
        expect(mapped[4].type, pg.Type.double);
        expect(mapped[5].type, pg.Type.unspecified);

        // Nested transactions with isolation level and savepoint rollback
        await conn.transaction(() async {
          expect(conn.transactionDepth, 1);
          await expectLater(
            () => conn.transaction(() async {
              expect(conn.transactionDepth, 2);
              throw StateError('inner rollback');
            }),
            throwsStateError,
          );
          expect(conn.transactionDepth, 1);
        }, isolationLevel: 'serializable');
        expect(conn.transactionDepth, 0);

        final txSqls = client.calls.map((c) => c.sql).toList();
        expect(
          txSqls,
          containsAllInOrder([
            'BEGIN',
            'SET TRANSACTION ISOLATION LEVEL SERIALIZABLE',
            'SAVEPOINT khadem_sp_1',
            'ROLLBACK TO SAVEPOINT khadem_sp_1',
            'RELEASE SAVEPOINT khadem_sp_1',
            'COMMIT',
          ]),
        );

        await conn.disconnect();
        expect(client.closeCount, 1);
      },
    );

    test(
      'QueryBuilder preserves native bool/DateTime bindings, extracts RETURNING ids, and avoids extra upsert bindings',
      () async {
        final client = _FakePostgreSQLClient();
        client.onExecute = (sql, bindings) async {
          if (sql ==
              'INSERT INTO "items" ("name") VALUES (?), (?) RETURNING *') {
            return const PostgreSQLRawResult(
              rows: [
                {'id': 101, 'name': 'A'},
                {'id': 102, 'name': 'B'},
              ],
              affectedRows: 2,
            );
          }
          return const PostgreSQLRawResult(affectedRows: 1);
        };

        final conn = PostgreSQLConnection({
          'database': 'test',
        }, clientFactory: (_) async => client);
        await conn.connect();

        final qb = conn.queryBuilder<Map<String, dynamic>>('items');
        final insertedIds = await qb.insertMany([
          {'name': 'A'},
          {'name': 'B'},
        ]);
        expect(insertedIds, [101, 102]);

        final now = DateTime(2026, 5, 1, 10, 30);
        await conn
            .queryBuilder<Map<String, dynamic>>('items')
            .upsert(
              [
                {'id': 1, 'name': 'Updated', 'active': true, 'updated_at': now},
              ],
              uniqueBy: ['id'],
              update: ['name', 'active'],
            );

        final upsertCall = client.calls.last;
        expect(upsertCall.sql, contains('ON CONFLICT ("id") DO UPDATE SET'));
        // Exact 4 bindings matching (?, ?, ?, ?) with native bool & UTC DateTime preserved
        expect(upsertCall.bindings, hasLength(4));
        expect(upsertCall.bindings[2], isTrue);
        expect(upsertCall.bindings[3], equals(now.toUtc()));
      },
    );

    test('retries once on dropped connection outside a transaction', () async {
      var attempts = 0;
      final client1 = _FakePostgreSQLClient()
        ..onExecute = (_, _) async {
          attempts++;
          throw Exception('Socket connection closed unexpectedly');
        };
      final client2 = _FakePostgreSQLClient()
        ..onExecute = (_, _) async {
          attempts++;
          return const PostgreSQLRawResult(
            rows: [
              {'ok': true},
            ],
          );
        };

      var factoryCalls = 0;
      final conn = PostgreSQLConnection(
        {'database': 'test'},
        clientFactory: (_) async {
          factoryCalls++;
          return factoryCalls == 1 ? client1 : client2;
        },
      );

      final result = await conn.execute('SELECT 1');
      expect(factoryCalls, 2);
      expect(attempts, 2);
      expect(result.data, [
        {'ok': true},
      ]);
    });
  });

  group('PostgreSQL Ecosystem Integration', () {
    test('DatabaseManager resolves postgres driver aliases', () async {
      final config = _InMemoryConfig({
        'database': {
          'default': 'pg_main',
          'connections': {
            'pg_main': {'driver': 'postgres', 'database': 'khadem'},
            'pg_alt': {'driver': 'postgresql', 'database': 'khadem'},
            'pg_short': {'driver': 'pgsql', 'database': 'khadem'},
          },
        },
      });
      final manager = DatabaseManager(config);

      expect(manager.connection('pg_main'), isA<PostgreSQLConnection>());
      expect(manager.connection('pg_alt'), isA<PostgreSQLConnection>());
      expect(manager.connection('pg_short'), isA<PostgreSQLConnection>());

      await manager.close();
    });

    test(
      'MigrationLock uses pg_try_advisory_lock / pg_advisory_unlock',
      () async {
        final client = _FakePostgreSQLClient();
        var acquired = false;
        client.onExecute = (sql, bindings) async {
          if (sql.contains('pg_try_advisory_lock')) {
            return PostgreSQLRawResult(
              rows: [
                {'acquired': acquired},
              ],
            );
          }
          return const PostgreSQLRawResult(
            rows: [
              {'released': true},
            ],
          );
        };

        final conn = PostgreSQLConnection({
          'database': 'test',
        }, clientFactory: (_) async => client);
        await conn.connect();

        final failingLock = MigrationLock(
          conn,
          lockName: 'pg_migrate',
          timeout: const Duration(milliseconds: 50),
          retryInterval: const Duration(milliseconds: 15),
        );
        await expectLater(
          () => failingLock.acquire(),
          throwsA(isA<AdvisoryLockException>()),
        );

        acquired = true;
        final lock = MigrationLock(conn, lockName: 'pg_migrate');
        await lock.runLocked(() async {
          expect(lock.isHeld, isTrue);
        });
        expect(lock.isHeld, isFalse);

        expect(
          client.calls.any(
            (c) =>
                c.sql.contains('pg_advisory_unlock') &&
                c.bindings.first == 'pg_migrate',
          ),
          isTrue,
        );
      },
    );

    test('SchemaInspector introspects PostgreSQL tables and columns', () async {
      final client = _FakePostgreSQLClient();
      client.onExecute = (sql, bindings) async {
        if (sql.contains('information_schema.tables')) {
          return PostgreSQLRawResult(
            rows: bindings.first == 'users'
                ? [
                    {'table_name': 'users'},
                  ]
                : [],
          );
        }
        if (sql.contains('information_schema.columns')) {
          return const PostgreSQLRawResult(
            rows: [
              {
                'column_name': 'id',
                'data_type': 'bigint',
                'is_nullable': 'NO',
                'column_default': "nextval('users_id_seq'::regclass)",
                'is_primary': true,
              },
              {
                'column_name': 'email',
                'data_type': 'character varying',
                'is_nullable': 'NO',
                'column_default': null,
                'is_primary': false,
              },
            ],
          );
        }
        return const PostgreSQLRawResult();
      };

      final conn = PostgreSQLConnection({
        'database': 'test',
      }, clientFactory: (_) async => client);
      await conn.connect();

      final inspector = SchemaInspector(conn);
      expect(await inspector.hasTable('users'), isTrue);
      expect(await inspector.hasTable('missing'), isFalse);

      final cols = await inspector.getTableColumns('users');
      expect(cols, hasLength(2));
      expect(cols.first.name, 'id');
      expect(cols.first.isPrimaryKey, isTrue);
      expect(cols.first.isAutoIncrement, isTrue);
      expect(cols[1].name, 'email');
      expect(cols[1].isNullable, isFalse);
      expect(await inspector.hasColumn('users', 'email'), isTrue);
    });

    test(
      'DefaultSeederContext truncates PostgreSQL tables with RESTART IDENTITY CASCADE',
      () async {
        final client = _FakePostgreSQLClient();
        final pgConn = PostgreSQLConnection({
          'database': 'test',
        }, clientFactory: (_) async => client);
        await pgConn.connect();

        final manager = _SingleConnectionManager(pgConn);
        final ctx = DefaultSeederContext(
          database: manager,
          environment: 'testing',
          onCall: (_) async {},
          onCallByType: (_) async {},
          logInfo: (_) {},
          logWarning: (_) {},
        );
        await ctx.truncate('users');
        expect(
          client.calls.last.sql,
          'TRUNCATE TABLE "users" RESTART IDENTITY CASCADE',
        );
        await manager.close();
      },
    );
  });
}

class _SingleConnectionManager extends DatabaseManager {
  final DatabaseConnection _conn;

  _SingleConnectionManager(this._conn) : super(_InMemoryConfig({}));

  @override
  DatabaseConnection connection([String? name]) => _conn;
}
