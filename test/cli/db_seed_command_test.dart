import 'dart:io';

import 'package:khadem/contracts.dart';
import 'package:khadem/database/drivers.dart';
import 'package:khadem/database/seeding.dart';
import 'package:khadem/logging.dart';
import 'package:khadem/src/cli/command_registry.dart';
import 'package:khadem/src/cli/commands/creators/make_seeder_command.dart';
import 'package:khadem/src/cli/commands/db_seed_command.dart';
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

class _SeedCountries extends Seeder {
  @override
  bool get runOnce => true;

  @override
  Future<void> run() async {
    await insertBatch('countries', [
      {'code': 'EG', 'name': 'Egypt'},
    ]);
  }
}

class _SeedCities extends Seeder {
  @override
  List<Type> get dependsOn => [_SeedCountries];

  @override
  List<String> get environments => const ['development', 'testing'];

  @override
  Future<void> run() async {
    await insertBatch('cities', [
      {'name': 'Cairo', 'country_code': 'EG'},
    ]);
  }
}

void main() {
  group('CLI Seeding Commands', () {
    test('CommandRegistry includes db:seed core command', () {
      final logger = Logger();
      final registry = CommandRegistry(logger);
      final names = registry.coreCommands.map((c) => c.name).toList();
      expect(names, contains('db:seed'));
      expect(names, contains('make:seeder'));
    });

    test('DbSeedCommand supports --status, --dry-run, --class, --fresh', () async {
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
      await db.connection().execute(
        'CREATE TABLE countries (id INTEGER PRIMARY KEY, code TEXT, name TEXT)',
      );
      await db.connection().execute(
        'CREATE TABLE cities (id INTEGER PRIMARY KEY, name TEXT, country_code TEXT)',
      );

      final logs = <String>[];
      final logger = Logger()
        ..addHandler(CallbackLogHandler((_, msg, _, _) => logs.add(msg)));

      final manager = SeederManager(
        database: db,
        logger: logger,
        environment: 'testing',
      )..registerAll([_SeedCities(), _SeedCountries()]);

      final cmd = DbSeedCommand(logger: logger, seederManager: manager);

      // 1. --status before running
      await cmd.handle(['--status']);
      expect(cmd.exitCode, equals(0));
      expect(
        logs.any((l) => l.contains('_SeedCountries | state: pending')),
        isTrue,
      );

      // 2. --dry-run executes nothing
      logs.clear();
      await cmd.handle(['--dry-run']);
      expect(cmd.exitCode, equals(0));
      expect(await db.table('countries').count(), equals(0));
      expect(logs.any((l) => l.contains('Dry-run summary')), isTrue);

      // 3. --class=_SeedCities pulls _SeedCountries automatically
      logs.clear();
      await cmd.handle(['--class=_SeedCities']);
      expect(cmd.exitCode, equals(0));
      expect(await db.table('countries').count(), equals(1));
      expect(await db.table('cities').count(), equals(1));

      // 4. Unknown --class fails cleanly
      await cmd.handle(['--class=MissingSeeder']);
      expect(cmd.exitCode, equals(1));

      await db.close();
    });

    test(
      'MakeSeederCommand scaffolds valid typed seeder and updates seeders.dart',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'khadem_make_seeder_',
        );

        try {
          final logger = Logger();
          final makeCmd = MakeSeederCommand(logger: logger);

          await makeCmd.handle([
            '--name=ProductSeeder',
            '--path=${tempDir.path}',
            '--table=products',
            '--env=development,testing',
            '--once',
          ]);

          final generatedFile = File(
            '${tempDir.path}/lib/database/seeders/product_seeder.dart',
          );
          final registryFile = File(
            '${tempDir.path}/lib/database/seeders/seeders.dart',
          );

          expect(await generatedFile.exists(), isTrue);
          expect(await registryFile.exists(), isTrue);

          final source = await generatedFile.readAsString();
          expect(source, contains('class ProductSeeder extends Seeder'));
          expect(
            source,
            contains("environments => const ['development', 'testing']"),
          );
          expect(source, contains('bool get runOnce => true;'));
          expect(source, contains("await seedIfEmpty('products'"));
          expect(source, contains('MapFactory('));
          expect(source, isNot(contains('Log.info')));

          final registrySource = await registryFile.readAsString();
          expect(registrySource, contains('ProductSeeder(),'));
        } finally {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        }
      },
    );
  });
}
