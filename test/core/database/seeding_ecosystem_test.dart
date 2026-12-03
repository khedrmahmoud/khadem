import 'package:khadem/contracts.dart';
import 'package:khadem/database/drivers.dart';
import 'package:khadem/database/orm.dart';
import 'package:khadem/database/seeding.dart';
import 'package:khadem/logging.dart';
import 'package:khadem/src/application/khadem.dart';
import 'package:khadem/src/core/container/service_container.dart';
import 'package:test/test.dart';

class _InMemoryConfig implements ConfigInterface {
  final Map<String, dynamic> _data = {};

  void setAll(Map<String, dynamic> values) => _data.addAll(values);

  @override
  T? get<T>(String key, [T? defaultValue]) {
    if (_data.containsKey(key)) return _data[key] as T?;
    return defaultValue;
  }

  @override
  void set(String key, dynamic value) => _data[key] = value;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestUser extends KhademModel<_TestUser> {
  @override
  String get table => 'users';

  @override
  _TestUser newFactory(Map<String, dynamic> data) {
    final model = _TestUser();
    model.fromJson(data);
    return model;
  }
}

class _UserFactory extends ModelFactory<_TestUser> {
  @override
  _TestUser newModel(Map<String, dynamic> attributes) {
    final model = _TestUser();
    model.fromJson(attributes);
    return model;
  }

  @override
  Map<String, FactoryStateModifier> get states => {
    'admin': (attrs, _, _) => {...attrs, 'role': 'admin'},
  };

  @override
  Map<String, dynamic> definition(FakeData fake, int index) {
    return <String, dynamic>{
      'name': fake.fullName(),
      'email': fake.unique.email(),
      'role': 'member',
    };
  }
}

class _PermissionSeeder extends Seeder {
  final List<String> trace;
  _PermissionSeeder(this.trace);

  @override
  int get priority => 10;

  @override
  Future<void> run() async => trace.add(name);
}

class _RoleSeeder extends Seeder {
  final List<String> trace;
  _RoleSeeder(this.trace);

  @override
  List<Type> get dependsOn => [_PermissionSeeder];

  @override
  int get priority => 20;

  @override
  Future<void> run() async => trace.add(name);
}

class _UserSeeder extends Seeder {
  final List<String> trace;
  _UserSeeder(this.trace);

  @override
  List<Type> get dependsOn => [_RoleSeeder];

  @override
  Future<void> run() async => trace.add(name);
}

class _CycleASeeder extends Seeder {
  @override
  List<Type> get dependsOn => [_CycleBSeeder];

  @override
  Future<void> run() async {}
}

class _CycleBSeeder extends Seeder {
  @override
  List<Type> get dependsOn => [_CycleASeeder];

  @override
  Future<void> run() async {}
}

class _MissingDepSeeder extends Seeder {
  @override
  List<Type> get dependsOn => [_PermissionSeeder];

  @override
  Future<void> run() async {}
}

class _DevOnlySeeder extends Seeder {
  final List<String> trace;
  _DevOnlySeeder(this.trace);

  @override
  List<String> get environments => const ['development', 'testing'];

  @override
  Future<void> run() async => trace.add('dev-only');
}

class _GuardedSeeder extends Seeder {
  final bool allow;
  final List<String> trace;

  _GuardedSeeder(this.allow, this.trace);

  @override
  Future<bool> shouldRun() async => allow;

  @override
  Future<void> run() async => trace.add('guarded');
}

class _RunOnceUserBatchSeeder extends Seeder {
  int invocations = 0;

  @override
  bool get runOnce => true;

  @override
  Future<void> run() async {
    invocations++;
    await seedIfEmpty('users', () async {
      final rows = MapFactory(
        table: 'users',
        builder: (fake, index) => <String, dynamic>{
          'name': fake.fullName(),
          'email': fake.unique.email(),
          'role': 'member',
        },
      ).count(3).withSeed(7).makeMaps();
      await insertBatch('users', rows);
    });
  }
}

class _FailingTransactionalSeeder extends Seeder {
  @override
  Future<void> run() async {
    await insertBatch('users', [
      {'name': 'Temp', 'email': 'temp@example.com', 'role': 'member'},
    ]);
    throw StateError('Simulated seeding failure');
  }
}

class _NestedOrchestratorSeeder extends Seeder {
  final List<String> trace;
  _NestedOrchestratorSeeder(this.trace);

  @override
  Future<void> run() async {
    // UserSeeder depends on RoleSeeder -> PermissionSeeder.
    // Calling UserSeeder twice should execute each dependency only once per run.
    await callByType<_UserSeeder>();
    await call(_PermissionSeeder(trace));
  }
}

class _ChunkAndTruncateSeeder extends Seeder {
  @override
  Future<void> run() async {
    final rows = List<Map<String, dynamic>>.generate(
      120,
      (i) => {
        'name': 'User $i',
        'email': 'chunk_$i@example.com',
        'role': 'member',
      },
    );
    await insertBatch('users', rows, chunkSize: 25);
  }
}

class _BadTableSeeder extends Seeder {
  @override
  Future<void> run() async {
    await truncate('users; DROP TABLE migrations;--');
  }
}

Future<DatabaseManager> _createInMemoryDb() async {
  final config = _InMemoryConfig()
    ..setAll({
      'database.default': 'sqlite',
      'database.connections.sqlite': {
        'driver': 'sqlite',
        'database': ':memory:',
      },
    });

  final db = DatabaseManager(config);
  await db.init();
  await db.connection().execute('''
    CREATE TABLE users (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
      email TEXT NOT NULL UNIQUE,
      role TEXT NOT NULL
    )
  ''');
  return db;
}

void main() {
  group('SeederDependencyResolver', () {
    test('orders registered seeders topologically with priority tie-break', () {
      final trace = <String>[];
      final user = _UserSeeder(trace);
      final role = _RoleSeeder(trace);
      final perm = _PermissionSeeder(trace);

      final ordered = SeederDependencyResolver.resolveAll([user, role, perm]);
      expect(ordered.map((s) => s.name), [
        '_PermissionSeeder',
        '_RoleSeeder',
        '_UserSeeder',
      ]);
    });

    test('resolves minimal transitive target subgraph', () {
      final trace = <String>[];
      final perm = _PermissionSeeder(trace);
      final role = _RoleSeeder(trace);
      final user = _UserSeeder(trace);
      final unrelated = _DevOnlySeeder(trace);

      final targetOrder = SeederDependencyResolver.resolveTarget(role, [
        user,
        unrelated,
        role,
        perm,
      ]);
      expect(targetOrder.map((s) => s.name), [
        '_PermissionSeeder',
        '_RoleSeeder',
      ]);
    });

    test('detects circular dependencies with cycle details', () {
      expect(
        () => SeederDependencyResolver.resolveAll([
          _CycleASeeder(),
          _CycleBSeeder(),
        ]),
        throwsA(
          isA<SeederDependencyException>().having(
            (e) => e.message,
            'message',
            contains('Circular seeder dependency'),
          ),
        ),
      );
    });

    test('detects missing unregistered dependency', () {
      expect(
        () => SeederDependencyResolver.resolveAll([_MissingDepSeeder()]),
        throwsA(isA<SeederDependencyException>()),
      );
    });
  });

  group('SeederManager Orchestration, Guards, Tracking & Transactions', () {
    late DatabaseManager db;
    late Logger logger;

    setUp(() async {
      db = await _createInMemoryDb();
      logger = Logger();
      FactoryRegistry.clear();
    });

    tearDown(() async {
      FactoryRegistry.clear();
      await db.close();
    });

    test(
      'enforces environment filters and dynamic guards unless forced',
      () async {
        final trace = <String>[];
        final devOnly = _DevOnlySeeder(trace);
        final blocked = _GuardedSeeder(false, trace);
        final allowed = _GuardedSeeder(true, trace);

        final manager = SeederManager(
          database: db,
          logger: logger,
          environment: 'production',
        )..registerAll([devOnly, blocked]);

        final prodReport = await manager.runAll();
        expect(trace, isEmpty);
        expect(prodReport.skipped.length, equals(2));
        expect(
          prodReport.results.first.status,
          equals(SeederExecutionStatus.skippedEnvironment),
        );

        final forcedReport = await manager.runAll(force: true);
        expect(trace, equals(['dev-only']));
        expect(forcedReport.executed.length, equals(1));

        final devManager = SeederManager(
          database: db,
          logger: logger,
          environment: 'testing',
        )..register(allowed);
        final devReport = await devManager.runAll();
        expect(devReport.executed.length, equals(1));
        expect(trace, equals(['dev-only', 'guarded']));
      },
    );

    test('supports dryRun planning without executing or writing', () async {
      final seeder = _RunOnceUserBatchSeeder();
      final manager = SeederManager(
        database: db,
        logger: logger,
        environment: 'development',
      )..register(seeder);

      final report = await manager.runAll(dryRun: true);
      expect(report.dryRun, isTrue);
      expect(report.planned.length, equals(1));
      expect(seeder.invocations, equals(0));
      expect(await db.table('users').count(), equals(0));
    });

    test('tracks runOnce seeders in database and exposes status()', () async {
      final seeder = _RunOnceUserBatchSeeder();
      final manager = SeederManager(
        database: db,
        logger: logger,
        environment: 'development',
      )..register(seeder);

      final firstReport = await manager.runAll();
      expect(firstReport.executed.length, equals(1));
      expect(firstReport.batch, equals(1));
      expect(seeder.invocations, equals(1));
      expect(await db.table('users').count(), equals(3));

      // Second run should skip due to runOnce tracking.
      final secondReport = await manager.runAll();
      expect(secondReport.executed, isEmpty);
      expect(
        secondReport.results.single.status,
        equals(SeederExecutionStatus.skippedAlreadyRan),
      );
      expect(seeder.invocations, equals(1));

      final statuses = await manager.status();
      expect(statuses.single.hasRun, isTrue);
      expect(statuses.single.lastBatch, equals(1));
      expect(statuses.single.lastEnvironment, equals('development'));

      // Fresh run clears tracking and re-runs cleanly.
      final freshReport = await manager.runAll(fresh: true);
      expect(freshReport.executed.length, equals(1));
      expect(seeder.invocations, equals(2));
    });

    test('rolls back transactional seeders when an exception occurs', () async {
      final manager = SeederManager(
        database: db,
        logger: logger,
        environment: 'testing',
      )..register(_FailingTransactionalSeeder());

      await expectLater(manager.runAll(), throwsA(isA<StateError>()));
      expect(await db.table('users').count(), equals(0));
    });

    test(
      'deduplicates nested calls and resolves missing target error',
      () async {
        final trace = <String>[];
        final perm = _PermissionSeeder(trace);
        final role = _RoleSeeder(trace);
        final user = _UserSeeder(trace);
        final orchestrator = _NestedOrchestratorSeeder(trace);

        final manager = SeederManager(
          database: db,
          logger: logger,
          environment: 'testing',
        )..registerAll([orchestrator, user, role, perm]);

        await manager.run('_NestedOrchestratorSeeder', withDependencies: false);
        expect(
          trace,
          equals(['_PermissionSeeder', '_RoleSeeder', '_UserSeeder']),
        );

        await expectLater(
          manager.run('NonExistentSeeder'),
          throwsA(isA<SeederNotFoundException>()),
        );
      },
    );

    test(
      'handles chunked batch inserts, truncate reset, and SQL table guard',
      () async {
        final manager = SeederManager(
          database: db,
          logger: logger,
          environment: 'testing',
        );
        final chunkSeeder = _ChunkAndTruncateSeeder();
        manager.register(chunkSeeder);

        await manager.runAll();
        expect(await db.table('users').count(), equals(120));

        chunkSeeder.attachContext(
          DefaultSeederContext(
            environment: 'testing',
            database: db,
            onCall: (_) async {},
            onCallByType: (_) async {},
            logInfo: (_) {},
            logWarning: (_) {},
          ),
        );
        try {
          await chunkSeeder.truncate('users');
          expect(await db.table('users').count(), equals(0));

          // Verify autoincrement reset to 1 on SQLite.
          final id = await db.table('users').insert({
            'name': 'First After Reset',
            'email': 'reset@example.com',
            'role': 'admin',
          });
          expect(id, equals(1));
        } finally {
          chunkSeeder.detachContext();
        }

        manager
          ..clearRegistered()
          ..register(_BadTableSeeder());
        await expectLater(manager.runAll(), throwsA(isA<SeederException>()));
      },
    );
  });

  group('FakeData, ModelFactory, MapFactory & FactoryRegistry', () {
    late DatabaseManager db;

    setUp(() async {
      db = await _createInMemoryDb();
      final container = ServiceContainer()
        ..singleton<ConfigInterface>((_) => _InMemoryConfig())
        ..singleton<Logger>((_) => Logger())
        ..singleton<DatabaseManager>((_) => db);
      await Khadem.use(container);
      FactoryRegistry.clear();
    });

    tearDown(() async {
      FactoryRegistry.clear();
      await db.close();
      await Khadem.use(ServiceContainer());
    });

    test('FakeData with seed produces deterministic reproducible output', () {
      final a = FakeData(12345);
      final b = FakeData(12345);

      expect(a.fullName(), equals(b.fullName()));
      expect(a.unique.email(), equals(b.unique.email()));
      expect(a.uuid(), equals(b.uuid()));
      expect(a.ipv4(), equals(b.ipv4()));
    });

    test('FakeData.unique prevents duplicates and throws when exhausted', () {
      final fake = FakeData(1);
      final values = <int>{};
      for (var i = 0; i < 5; i++) {
        values.add(fake.unique.integer(min: 1, max: 5));
      }
      expect(values, equals({1, 2, 3, 4, 5}));
      expect(
        () => fake.unique.integer(min: 1, max: 5),
        throwsA(isA<SeederException>()),
      );
    });

    test(
      'ModelFactory supports states, sequence, hooks, and SQLite persistence',
      () async {
        FactoryRegistry.register<_TestUser>(_UserFactory.new);
        expect(FactoryRegistry.has<_TestUser>(), isTrue);

        final madeHooks = <String>[];
        final createdIds = <int?>[];

        final models = await FactoryRegistry.of<_TestUser>()
            .count(3)
            .withSeed(99)
            .sequence([
              {'name': 'First'},
              {'name': 'Second'},
            ])
            .namedState('admin')
            .afterMaking(
              (m) => madeHooks.add(m.getAttribute('name').toString()),
            )
            .afterCreating((m) => createdIds.add(m.id))
            .create(database: db);

        expect(models.length, equals(3));
        expect(madeHooks, equals(['First', 'Second', 'First']));
        expect(createdIds, equals([1, 2, 3]));
        expect(models.every((u) => u.getAttribute('role') == 'admin'), isTrue);
        expect(models.every((u) => u.exists), isTrue);
        expect(await db.table('users').count(), equals(3));
      },
    );

    test('MapFactory persists batches and hydrates IDs accurately', () async {
      final rows = await MapFactory(
        table: 'users',
        builder: (fake, index) => <String, dynamic>{
          'name': 'Batch $index',
          'email': fake.unique.email(),
          'role': 'viewer',
        },
      ).count(4).withSeed(77).merge({'role': 'editor'}).create(database: db);

      expect(rows.length, equals(4));
      expect(rows.map((r) => r['id']), equals([1, 2, 3, 4]));
      expect(rows.every((r) => r['role'] == 'editor'), isTrue);
    });
  });
}
