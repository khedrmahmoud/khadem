import 'package:khadem/contracts.dart';
import 'package:khadem/database/drivers.dart';
import 'package:khadem/database/migrations.dart';
import 'package:khadem/database/schema.dart';
import 'package:khadem/logging.dart';
import 'package:khadem/src/application/khadem.dart';
import 'package:khadem/src/core/container/service_container.dart';
import 'package:test/test.dart';

// -----------------------------------------------------------------------------
// Sample Migrations for Testing
// -----------------------------------------------------------------------------

class InitialUsersMigration extends MigrationFile {
  final bool includePhone;

  InitialUsersMigration({this.includePhone = false});

  @override
  String get name => '01_create_users_table';

  @override
  Future<void> up(SchemaBuilder builder) async {
    builder.create('users', (table) {
      table.id();
      table.string('name');
      table.string('email').unique();
      if (includePhone) {
        table.string('phone').nullable();
      }
    });
  }

  @override
  Future<void> down(SchemaBuilder builder) async {
    builder.drop('users');
  }
}

class NewMigrationOnExistingTableWithCreate extends MigrationFile {
  @override
  String get name => '02_add_age_with_create';

  @override
  Future<void> up(SchemaBuilder builder) async {
    // Deliberately or mistakenly uses builder.create() on existing table
    builder.create('users', (table) {
      table.integer('age').defaultsTo(21);
    });
  }

  @override
  Future<void> down(SchemaBuilder builder) async {
    // Deliberately uses builder.drop()
    builder.drop('users');
  }
}

class NewMigrationOnExistingTableWithTable extends MigrationFile {
  @override
  String get name => '03_add_bio_with_table';

  @override
  Future<void> up(SchemaBuilder builder) async {
    builder.table('users', (table) {
      table.string('bio').nullable();
    });
  }

  @override
  Future<void> down(SchemaBuilder builder) async {
    builder.table('users', (table) {
      table.dropColumn('bio');
    });
  }
}

class MemoryConfig implements ConfigInterface {
  final Map<String, dynamic> _data = {};

  @override
  T? get<T>(String key, [T? defaultValue]) {
    if (_data.containsKey(key)) {
      return _data[key] as T?;
    }
    return defaultValue;
  }

  @override
  T getOrFail<T>(String key) {
    if (_data.containsKey(key)) {
      return _data[key] as T;
    }
    throw StateError('Missing key: $key');
  }

  @override
  void set(String key, dynamic value) {
    _data[key] = value;
  }

  @override
  bool has(String key) => _data.containsKey(key);

  @override
  Map<String, dynamic>? section(String name) =>
      _data[name] as Map<String, dynamic>?;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('Migrator Table Updates & Schema Alterations', () {
    late DatabaseManager manager;
    late Migrator migrator;

    setUp(() async {
      final container = ServiceContainer();
      container.singleton<Logger>((c) => Logger());
      final config = MemoryConfig()
        ..set('database.default', 'sqlite')
        ..set('database.connections.sqlite', {
          'driver': 'sqlite',
          'database': ':memory:',
        });

      container.singleton<ConfigInterface>((c) => config);
      await Khadem.use(container);

      manager = DatabaseManager(config);
      await manager.init();
      migrator = Migrator(manager);
    });

    tearDown(() async {
      await manager.close();
    });

    test(
      'Way 1: In-place migration modification adds new column to existing table',
      () async {
        // 1. Run initial migration (without phone)
        final initialMigration = InitialUsersMigration();
        migrator.registerAll([initialMigration]);
        await migrator.upAll();

        final inspector = SchemaInspector(manager.connection());
        expect(await inspector.hasTable('users'), isTrue);
        expect(await inspector.hasColumn('users', 'id'), isTrue);
        expect(await inspector.hasColumn('users', 'name'), isTrue);
        expect(await inspector.hasColumn('users', 'email'), isTrue);
        expect(await inspector.hasColumn('users', 'phone'), isFalse);

        // Insert test row into users
        await manager.table('users').insert({
          'name': 'John Doe',
          'email': 'john@example.com',
        });

        // 2. Simulate developer editing the SAME migration file to add phone column
        final updatedMigrator = Migrator(manager);
        final editedMigration = InitialUsersMigration(includePhone: true);
        updatedMigrator.registerAll([editedMigration]);

        // Running upAll should discover the in-place schema change and alter table directly
        await updatedMigrator.upAll();

        expect(await inspector.hasColumn('users', 'phone'), isTrue);

        // Verify existing data is preserved
        final rows = await manager.table('users').get();
        expect(rows.length, equals(1));
        expect(rows.first['name'], equals('John Doe'));
        expect(rows.first['email'], equals('john@example.com'));
        expect(rows.first['phone'], isNull);
      },
    );

    test(
      'Way 2: New migration file with builder.create auto-converts to ALTER TABLE and safely rolls back',
      () async {
        // 1. Create users table with initial migration
        migrator.registerAll([InitialUsersMigration()]);
        await migrator.upAll();

        final inspector = SchemaInspector(manager.connection());
        expect(await inspector.hasTable('users'), isTrue);
        expect(await inspector.hasColumn('users', 'age'), isFalse);

        // Insert data
        await manager.table('users').insert({
          'name': 'Jane Doe',
          'email': 'jane@example.com',
        });

        // 2. Add new migration that targets existing table using builder.create
        final nextMigrator = Migrator(manager);
        nextMigrator.registerAll([
          InitialUsersMigration(),
          NewMigrationOnExistingTableWithCreate(),
        ]);

        await nextMigrator.upAll();

        // Verify age was added without throwing "Table already exists"
        expect(await inspector.hasColumn('users', 'age'), isTrue);

        // 3. Rollback the second migration
        await nextMigrator.rollback(steps: 1);

        // Verify age column is dropped, but users table and Jane still exist!
        expect(await inspector.hasTable('users'), isTrue);
        expect(await inspector.hasColumn('users', 'age'), isFalse);

        final users = await manager.table('users').get();
        expect(users.length, equals(1));
        expect(users.first['name'], equals('Jane Doe'));
      },
    );

    test(
      'Way 2: New migration file with builder.table adds column and drops it in down()',
      () async {
        migrator.registerAll([InitialUsersMigration()]);
        await migrator.upAll();

        final inspector = SchemaInspector(manager.connection());

        final alterMigrator = Migrator(manager);
        alterMigrator.registerAll([
          InitialUsersMigration(),
          NewMigrationOnExistingTableWithTable(),
        ]);

        await alterMigrator.upAll();
        expect(await inspector.hasColumn('users', 'bio'), isTrue);

        await alterMigrator.rollback(steps: 1);
        expect(await inspector.hasTable('users'), isTrue);
        expect(await inspector.hasColumn('users', 'bio'), isFalse);
      },
    );

    test(
      'TableDiff accurately computes differences between blueprint and database',
      () {
        final blueprint = Blueprint('products');
        blueprint.id();
        blueprint.string('title');
        blueprint.decimal('price');
        blueprint.dropColumn('legacy_tag');
        blueprint.renameColumn('old_sku', 'sku');

        final existingColumns = [
          const TableColumnMeta(name: 'id', type: 'BIGINT', isPrimaryKey: true),
          const TableColumnMeta(name: 'title', type: 'VARCHAR(255)'),
          const TableColumnMeta(name: 'legacy_tag', type: 'VARCHAR(255)'),
          const TableColumnMeta(name: 'old_sku', type: 'VARCHAR(255)'),
        ];

        final diff = TableDiff.calculate(blueprint, existingColumns);

        expect(diff.hasChanges, isTrue);
        expect(diff.addedColumns.map((c) => c.name), contains('price'));
        expect(diff.droppedColumns, contains('legacy_tag'));
        expect(diff.renamedColumns, containsPair('old_sku', 'sku'));
      },
    );

    test('MySQLSchemaBuilder compiles ALTER TABLE statements correctly', () {
      final builder = MySQLSchemaBuilder();
      builder.table('orders', (table) {
        table.string('tracking_number').nullable();
        table.integer('status_code').change();
        table.dropColumn('legacy_status');
        table.renameColumn('shipping_addr', 'address');
      });

      final queries = builder.queries;
      expect(
        queries.any(
          (q) => q.contains(
            'ALTER TABLE `orders` ADD `tracking_number` VARCHAR(255) NULL',
          ),
        ),
        isTrue,
      );
      expect(
        queries.any(
          (q) => q.contains(
            'ALTER TABLE `orders` MODIFY COLUMN `status_code` INT NOT NULL',
          ),
        ),
        isTrue,
      );
      expect(
        queries.any(
          (q) => q.contains('ALTER TABLE `orders` DROP COLUMN `legacy_status`'),
        ),
        isTrue,
      );
      expect(
        queries.any(
          (q) => q.contains(
            'ALTER TABLE `orders` RENAME COLUMN `shipping_addr` TO `address`',
          ),
        ),
        isTrue,
      );
    });

    test('SQLiteSchemaBuilder compiles ALTER TABLE statements correctly', () {
      final builder = SQLiteSchemaBuilder();
      builder.table('orders', (table) {
        table.string('tracking_number').nullable();
        table.dropColumn('legacy_status');
        table.renameColumn('shipping_addr', 'address');
      });

      final queries = builder.queries;
      expect(
        queries.any(
          (q) => q.contains(
            'ALTER TABLE "orders" ADD COLUMN "tracking_number" TEXT',
          ),
        ),
        isTrue,
      );
      expect(
        queries.any(
          (q) => q.contains('ALTER TABLE "orders" DROP COLUMN "legacy_status"'),
        ),
        isTrue,
      );
      expect(
        queries.any(
          (q) => q.contains(
            'ALTER TABLE "orders" RENAME COLUMN "shipping_addr" TO "address"',
          ),
        ),
        isTrue,
      );
    });
  });
}
