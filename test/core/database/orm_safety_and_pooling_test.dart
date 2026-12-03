import 'dart:async';

import 'package:khadem/contracts.dart';
import 'package:khadem/database/drivers.dart';
import 'package:khadem/database/migrations.dart';
import 'package:khadem/database/orm.dart';
import 'package:khadem/database/schema.dart';
import 'package:khadem/logging.dart';
import 'package:khadem/src/application/khadem.dart';
import 'package:khadem/src/core/container/service_container.dart';
import 'package:khadem/src/core/events/event_dispatcher.dart';
import 'package:khadem/support.dart';
import 'package:test/test.dart';

class _InMemoryConfig implements ConfigInterface {
  final Map<String, dynamic> _data;

  _InMemoryConfig([Map<String, dynamic>? initial])
    : _data = Map<String, dynamic>.from(initial ?? {});

  @override
  T? get<T>(String key, [T? defaultValue]) {
    if (_data.containsKey(key)) {
      return _data[key] as T?;
    }
    final parts = key.split('.');
    dynamic current = _data;
    for (final part in parts) {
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
  bool has(String key) => get<dynamic>(key) != null;

  @override
  Map<String, dynamic>? section(String name) => get<Map<String, dynamic>>(name);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingLogger extends Logger {
  final List<String> warnings = [];

  @override
  void info(
    String message, {
    Map<String, dynamic>? context,
    StackTrace? stackTrace,
    String? channel,
  }) {}

  @override
  void warning(
    String message, {
    Map<String, dynamic>? context,
    StackTrace? stackTrace,
    String? channel,
  }) {
    warnings.add(message);
  }

  @override
  void error(
    String message, {
    dynamic error,
    Map<String, dynamic>? context,
    StackTrace? stackTrace,
    String? channel,
  }) {}
}

class _Article extends KhademModel<_Article>
    with
        SoftDeletes<_Article>,
        OptimisticLocking<_Article>,
        Timestamps<_Article> {
  @override
  String get table => 'articles';

  String? get title => getAttribute('title') as String?;
  set title(String? value) => setAttribute('title', value);

  @override
  _Article newFactory(Map<String, dynamic> data) => _Article()..fromJson(data);
}

class _Author extends KhademModel<_Author> {
  @override
  String get table => 'authors';

  String? get name => getAttribute('name') as String?;
  set name(String? value) => setAttribute('name', value);

  @override
  Map<String, RelationDefinition> get definedRelations => {
    'books': hasMany<_Book>(
      foreignKey: 'author_id',
      relatedTable: 'books',
      factory: _Book.new,
    ),
  };

  @override
  _Author newFactory(Map<String, dynamic> data) => _Author()..fromJson(data);
}

class _Book extends KhademModel<_Book> {
  @override
  String get table => 'books';

  String? get title => getAttribute('title') as String?;
  set title(String? value) => setAttribute('title', value);

  int? get authorId => getAttribute('author_id') as int?;
  set authorId(int? value) => setAttribute('author_id', value);

  @override
  _Book newFactory(Map<String, dynamic> data) => _Book()..fromJson(data);
}

class _CreateItemsMigration extends MigrationFile {
  @override
  String get name => '2026_01_01_000001_create_items';

  @override
  Future<void> up(SchemaBuilder builder) async {
    builder.create('items', (table) {
      table.id();
      table.string('name');
    });
  }

  @override
  Future<void> down(SchemaBuilder builder) async {
    builder.drop('items');
  }
}

class _FakePooledConnection implements DatabaseConnection {
  bool connected = false;
  bool healthy = true;
  int pingCount = 0;

  @override
  bool get isConnected => connected;

  @override
  Future<void> connect() async {
    connected = true;
  }

  @override
  Future<void> disconnect() async {
    connected = false;
  }

  @override
  Future<DatabaseResponse> execute(
    String sql, [
    List<dynamic> bindings = const [],
  ]) async {
    return DatabaseResponse(data: []);
  }

  @override
  Future<bool> ping() async {
    pingCount++;
    return healthy;
  }

  @override
  QueryBuilderInterface<T> queryBuilder<T>(
    String table, {
    T Function(Map<String, dynamic>)? modelFactory,
  }) => throw UnimplementedError();

  @override
  SchemaBuilder getSchemaBuilder() => throw UnimplementedError();

  @override
  Future<T> transaction<T>(
    Future<T> Function() callback, {
    Duration retryDelay = const Duration(milliseconds: 100),
    Future<void> Function(T result)? onSuccess,
    Future<void> Function(dynamic error)? onFailure,
    Future<void> Function()? onFinally,
    String? isolationLevel,
  }) => callback();

  @override
  Future<void> beginTransaction() async {}

  @override
  Future<void> commit() async {}

  @override
  Future<void> rollBack() async {}

  @override
  Future<void> unprepared(String sql) async {}
}

void main() {
  late ServiceContainer container;
  late _RecordingLogger logger;
  DatabaseManager? activeManager;

  setUp(() async {
    container = ServiceContainer();
    logger = _RecordingLogger();
    container.singleton<Logger>((_) => logger);
    container.singleton<Dispatcher>((c) => EventDispatcher(c));
    await Khadem.use(container);
  });

  tearDown(() async {
    NPlusOneDetector.reset();
    await activeManager?.close();
    activeManager = null;
  });

  DatabaseManager createSqliteManager() {
    final config = _InMemoryConfig({
      'database': {
        'default': 'sqlite',
        'connections': {
          'sqlite': {'driver': 'sqlite', 'database': ':memory:'},
        },
      },
    });
    final manager = DatabaseManager(config);
    activeManager = manager;
    container.singleton<ConfigInterface>((_) => config);
    container.singleton<DatabaseManager>((_) => manager);
    return manager;
  }

  group('Transaction Savepoints', () {
    test(
      'nested transactions roll back inner savepoint while preserving outer writes',
      () async {
        final manager = createSqliteManager();
        final conn = manager.connection() as SQLiteConnection;
        await conn.connect();
        await conn.execute(
          'CREATE TABLE ledger (id INTEGER PRIMARY KEY AUTOINCREMENT, note TEXT)',
        );

        expect(conn.inTransaction, isFalse);
        expect(conn.transactionDepth, 0);

        await conn.transaction(() async {
          expect(conn.inTransaction, isTrue);
          expect(conn.transactionDepth, 1);

          await conn.execute('INSERT INTO ledger (note) VALUES (?)', [
            'outer-1',
          ]);

          await expectLater(
            () => conn.transaction(() async {
              expect(conn.transactionDepth, 2);
              await conn.execute('INSERT INTO ledger (note) VALUES (?)', [
                'inner-bad',
              ]);
              throw StateError('inner failure');
            }),
            throwsStateError,
          );

          expect(conn.transactionDepth, 1);
          await conn.execute('INSERT INTO ledger (note) VALUES (?)', [
            'outer-2',
          ]);
        });

        expect(conn.inTransaction, isFalse);
        expect(conn.transactionDepth, 0);

        final rows = await conn.execute('SELECT note FROM ledger ORDER BY id');
        expect(rows.data.map((r) => r['note']).toList(), [
          'outer-1',
          'outer-2',
        ]);
      },
    );

    test(
      'explicit DB.savepoint / DB.rollbackToSavepoint / DB.releaseSavepoint work cleanly',
      () async {
        final manager = createSqliteManager();
        final conn = manager.connection();
        await conn.connect();
        await conn.execute(
          'CREATE TABLE notes (id INTEGER PRIMARY KEY AUTOINCREMENT, body TEXT)',
        );

        await conn.transaction(() async {
          await conn.execute('INSERT INTO notes (body) VALUES (?)', ['keep']);
          await DB.savepoint('sp_edit');
          await conn.execute('INSERT INTO notes (body) VALUES (?)', [
            'discard',
          ]);
          await DB.rollbackToSavepoint('sp_edit');
          await DB.releaseSavepoint('sp_edit');
        });

        final rows = await conn.execute('SELECT body FROM notes');
        expect(rows.data.map((r) => r['body']).toList(), ['keep']);

        expect(
          () => DB.savepoint('bad; DROP TABLE notes'),
          throwsA(isA<DatabaseException>()),
        );
      },
    );
  });

  group('Advisory Migration Locks & Migrator', () {
    test(
      'MigrationLock blocks concurrent worker with AdvisoryLockException until released',
      () async {
        final manager = createSqliteManager();
        final conn = manager.connection();
        await conn.connect();

        final lockA = MigrationLock(
          conn,
          lockName: 'test_deploy_lock',
          timeout: const Duration(milliseconds: 120),
          retryInterval: const Duration(milliseconds: 20),
        );
        final lockB = MigrationLock(
          conn,
          lockName: 'test_deploy_lock',
          timeout: const Duration(milliseconds: 120),
          retryInterval: const Duration(milliseconds: 20),
        );

        await lockA.acquire();
        expect(lockA.isHeld, isTrue);

        await expectLater(
          () => lockB.acquire(),
          throwsA(isA<AdvisoryLockException>()),
        );

        await lockA.release();
        expect(lockA.isHeld, isFalse);

        await lockB.acquire();
        expect(lockB.isHeld, isTrue);
        await lockB.release();
      },
    );

    test('MigrationLock reclaims expired stale lease automatically', () async {
      final manager = createSqliteManager();
      final conn = manager.connection();
      await conn.connect();

      final staleLock = MigrationLock(
        conn,
        lockName: 'stale_lock',
        leaseDuration: Duration.zero,
      );
      await staleLock.acquire();

      final freshLock = MigrationLock(
        conn,
        lockName: 'stale_lock',
        timeout: const Duration(milliseconds: 200),
      );
      await freshLock.acquire();
      expect(freshLock.isHeld, isTrue);
      await freshLock.release();
    });

    test(
      'Migrator supports locked upAll, refresh, and fresh without dropping active lock',
      () async {
        final manager = createSqliteManager();
        final migrator = Migrator(manager);
        migrator.registerAll([_CreateItemsMigration()]);

        await migrator.upAll();
        await manager.table('items').insert({'name': 'before_fresh'});
        await migrator.refresh();
        await migrator.fresh();

        final inspector = SchemaInspector(manager.connection());
        expect(await inspector.hasTable('items'), isTrue);
        expect(await inspector.hasTable(MigrationLock.lockTable), isTrue);

        final lockRows = await manager.connection().execute(
          'SELECT * FROM ${MigrationLock.lockTable}',
        );
        expect(lockRows.data, isEmpty);
      },
    );
  });

  group('Optimistic Locking & Soft-Delete Scopes', () {
    Future<DatabaseManager> setupArticlesDb() async {
      final manager = createSqliteManager();
      await manager.connection().connect();
      await manager.connection().execute(
        'CREATE TABLE articles ('
        'id INTEGER PRIMARY KEY AUTOINCREMENT, '
        'title TEXT NOT NULL, '
        'version INTEGER NOT NULL DEFAULT 1, '
        'created_at TEXT, '
        'updated_at TEXT, '
        'deleted_at TEXT'
        ')',
      );
      return manager;
    }

    test(
      'OptimisticLocking initializes version, increments on save, and rejects stale writes',
      () async {
        await setupArticlesDb();

        final article = _Article()..title = 'First Draft';
        await article.save();

        expect(article.exists, isTrue);
        expect(article.version, 1);

        final copyA = await _Article().findOrFail(article.id);
        final copyB = await _Article().findOrFail(article.id);

        copyA.title = 'Edited by A';
        expect(await copyA.save(), isTrue);
        expect(copyA.version, 2);

        copyB.title = 'Edited by B';
        await expectLater(
          () => copyB.save(),
          throwsA(
            isA<OptimisticLockException>()
                .having((e) => e.statusCode, 'statusCode', 409)
                .having((e) => e.expectedVersion, 'expectedVersion', 1)
                .having((e) => e.type, 'type', 'optimistic_lock_conflict'),
          ),
        );
        expect(copyB.version, 1);
      },
    );

    test(
      'SoftDeletes excludes trashed rows by default, supports withTrashed/onlyTrashed, restore, and forceDelete',
      () async {
        await setupArticlesDb();

        final a1 = _Article()..title = 'Active Post';
        final a2 = _Article()..title = 'Archived Post';
        await a1.save();
        await a2.save();

        expect(await a2.delete(), isTrue);
        expect(a2.trashed, isTrue);

        final activeRows = await _Article().query.get();
        expect(activeRows.map((a) => a.title).toList(), ['Active Post']);
        expect(await _Article().query.count(), 1);

        final allRows = await _Article().queryWithTrashed().orderBy('id').get();
        expect(allRows.map((a) => a.title).toList(), [
          'Active Post',
          'Archived Post',
        ]);

        final trashedRows = await _Article().queryOnlyTrashed().get();
        expect(trashedRows.map((a) => a.title).toList(), ['Archived Post']);

        expect(await trashedRows.first.restore(), isTrue);
        expect(await _Article().query.count(), 2);

        final reloaded = await _Article().findOrFail(a2.id);
        await reloaded.delete();
        expect(await reloaded.forceDelete(), isTrue);
        expect(await _Article().queryWithTrashed().count(), 1);
      },
    );
  });

  group('N+1 Query Detector', () {
    Future<void> setupLibraryDb() async {
      final manager = createSqliteManager();
      await manager.connection().connect();
      await manager.connection().execute(
        'CREATE TABLE authors (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT)',
      );
      await manager.connection().execute(
        'CREATE TABLE books (id INTEGER PRIMARY KEY AUTOINCREMENT, author_id INTEGER, title TEXT)',
      );

      for (var i = 1; i <= 4; i++) {
        await manager.table('authors').insert({'name': 'Author $i'});
        await manager.table('books').insert({
          'author_id': i,
          'title': 'Book $i',
        });
      }
    }

    test(
      'detects repeated lazy queries inside loop in warn mode and throws in throwError mode',
      () async {
        await setupLibraryDb();

        final report = await NPlusOneDetector.detect(() async {
          final authors = await _Author().all();
          for (final author in authors) {
            await author.relation('books').getResults();
          }
        });

        expect(report.hasViolations, isTrue);
        expect(report.violations.first.table, 'books');
        expect(report.violations.first.count, 4);
        expect(report.violations.first.suggestion, contains('.withRelations'));
        expect(logger.warnings, isNotEmpty);

        await expectLater(
          () => NPlusOneDetector.runScoped(() async {
            final authors = await _Author().all();
            for (final author in authors) {
              await author.relation('books').getResults();
            }
          }, mode: NPlusOneMode.throwError),
          throwsA(isA<NPlusOneQueryException>()),
        );
      },
    );

    test(
      'eager loading withRelations does not trigger N+1 false positives',
      () async {
        await setupLibraryDb();

        final report = await NPlusOneDetector.detect(() async {
          final authors = await _Author().query.withRelations(['books']).get();
          expect(authors.length, 4);
          for (final author in authors) {
            expect(author.getRelation('books'), hasLength(1));
          }
        }, threshold: 2);

        expect(report.hasViolations, isFalse);
      },
    );
  });

  group('Connection Pooling & Read/Write Replica Routing', () {
    test(
      'DatabaseConnectionPool handles capacity growth, waiter backpressure, timeout, and release',
      () async {
        final created = <_FakePooledConnection>[];
        final pool = DatabaseConnectionPool(
          name: 'primary',
          config: const ConnectionPoolConfig(
            maxSize: 2,
            acquireTimeout: Duration(milliseconds: 80),
          ),
          factories: [
            () {
              final conn = _FakePooledConnection();
              created.add(conn);
              return conn;
            },
          ],
        );

        expect(pool.stats.totalConnections, 1);

        final c1 = await pool.acquire();
        final c2 = await pool.acquire();
        expect(created, hasLength(2));
        expect(pool.stats.activeConnections, 2);

        await expectLater(
          () => pool.acquire(),
          throwsA(isA<DatabaseException>()),
        );
        expect(pool.stats.totalTimeouts, 1);

        final pendingFuture = pool.acquire();
        pool.release(c1);
        final c3 = await pendingFuture;
        expect(c3, same(c1));

        pool.release(c2);
        pool.release(c3);
        await pool.closeAll();
      },
    );

    test(
      'DatabaseConnectionPool enforces queryTimeout, idle eviction, and unhealthy replacement',
      () async {
        final created = <_FakePooledConnection>[];
        final pool = DatabaseConnectionPool(
          name: 'worker',
          config: const ConnectionPoolConfig(
            maxSize: 3,
            idleTimeout: Duration(milliseconds: 50),
            queryTimeout: Duration(milliseconds: 50),
          ),
          factories: [
            () {
              final conn = _FakePooledConnection();
              created.add(conn);
              return conn;
            },
          ],
        );

        final c1 = await pool.acquire();
        final c2 = await pool.acquire();
        pool.release(c1);
        pool.release(c2);
        expect(pool.stats.totalConnections, 2);

        final evicted = await pool.evictIdle(
          now: DateTime.now().toUtc().add(const Duration(seconds: 1)),
        );
        expect(evicted, 1);
        expect(pool.stats.totalConnections, 1);
        expect(pool.stats.idleEvicted, 1);

        created.first.healthy = false;
        expect(await pool.healthCheck(), isTrue);
        expect(pool.stats.unhealthyEvicted, 1);

        await expectLater(
          () => pool.withConnection((conn) async {
            await Future<void>.delayed(const Duration(milliseconds: 120));
            return 1;
          }),
          throwsA(isA<DatabaseException>()),
        );

        await pool.closeAll();
      },
    );

    test(
      'DatabaseManager routes read replicas with sticky write-after-read fallback',
      () async {
        final config = _InMemoryConfig({
          'database': {
            'default': 'sqlite_rw',
            'connections': {
              'sqlite_rw': {
                'driver': 'sqlite',
                'database': ':memory:',
                'sticky': true,
                'pool': {'min_size': 1, 'max_size': 2},
                'read': [
                  {'database': ':memory:'},
                  {'database': ':memory:'},
                ],
              },
            },
          },
        });

        final manager = DatabaseManager(config);
        activeManager = manager;
        container.singleton<ConfigInterface>((_) => config);
        container.singleton<DatabaseManager>((_) => manager);

        final readConn = manager.readConnection();
        final writeConn = manager.writeConnection();
        expect(readConn, isNot(same(writeConn)));

        final stickyRead = manager.readConnection();
        expect(stickyRead, same(writeConn));

        manager.resetStickyWrite();
        final replicaAgain = manager.readConnection();
        expect(replicaAgain, isNot(same(writeConn)));

        expect(manager.poolStats('sqlite_rw')?.maxSize, 2);
        expect(manager.readPoolStats('sqlite_rw')?.minSize, 2);
        expect(await manager.healthCheck('sqlite_rw'), isTrue);
      },
    );
  });
}
