import 'dart:io';
import 'dart:mirrors';

import 'package:path/path.dart' as p;

import '../../application/khadem.dart';
import '../../contracts/cli/command.dart';
import '../../contracts/database/seeder.dart';
import '../../core/database/migration/seeder.dart';
import '../../support/providers/cli_service_provider.dart';

/// CLI command to execute, inspect, or preview registered database seeders
/// (`khadem db:seed`).
class DbSeedCommand extends KhademCommand {
  final SeederManager? _seederManagerOverride;

  @override
  String get name => 'db:seed';

  @override
  String get description =>
      'Run registered database seeders in topological dependency order.';

  /// Creates a [DbSeedCommand].
  ///
  /// An optional [seederManager] may be supplied for isolated testing.
  DbSeedCommand({required super.logger, SeederManager? seederManager})
    : _seederManagerOverride = seederManager {
    argParser
      ..addOption(
        'class',
        abbr: 'c',
        help: 'Run only the specified seeder class (and its dependencies).',
      )
      ..addOption(
        'env',
        abbr: 'e',
        help: 'Override target environment (e.g. development, production).',
      )
      ..addOption(
        'path',
        abbr: 'p',
        defaultsTo: '.',
        help: 'Project root containing lib/database/seeders/seeders.dart.',
      )
      ..addFlag(
        'force',
        abbr: 'f',
        negatable: false,
        help:
            'Force execution even in production or for already-ran runOnce seeders.',
      )
      ..addFlag(
        'fresh',
        negatable: false,
        help: 'Clear seeder execution tracking history before seeding.',
      )
      ..addFlag(
        'dry-run',
        negatable: false,
        help: 'Preview seeder execution plan without writing to the database.',
      )
      ..addFlag(
        'status',
        negatable: false,
        help: 'Print registered seeders, dependencies, and tracking status.',
      )
      ..addFlag(
        'deps',
        defaultsTo: true,
        help: 'Include transitive dependsOn prerequisites when using --class.',
      );
  }

  @override
  Future<void> handle(List<String> args) async {
    final parsed = argResults ?? argParser.parse(args);
    final className = parsed['class'] as String?;
    final envOverride = parsed['env'] as String?;
    final projectPath = parsed['path'] as String? ?? '.';
    final force = parsed['force'] as bool? ?? false;
    final fresh = parsed['fresh'] as bool? ?? false;
    final dryRun = parsed['dry-run'] as bool? ?? false;
    final showStatus = parsed['status'] as bool? ?? false;
    final withDependencies = parsed['deps'] as bool? ?? true;

    final resolvedRoot = projectPath == '.'
        ? Directory.current.path
        : projectPath;

    final usingOverride = _seederManagerOverride != null;
    if (!usingOverride) {
      await _ensureCliServicesBooted();
    }

    final manager = _seederManagerOverride ?? Khadem.seeder;

    if (!usingOverride && manager.registeredSeeders.isEmpty) {
      await _discoverProjectSeeders(resolvedRoot, manager);
    }

    try {
      if (manager.registeredSeeders.isEmpty) {
        logger.warning(
          '⚠️ No seeders registered. Create one with: khadem make:seeder --name=UserSeeder',
        );
        succeed();
        return;
      }

      if (showStatus) {
        await _printStatus(manager);
        succeed();
        return;
      }

      final report = (className != null && className.trim().isNotEmpty)
          ? await manager.run(
              className.trim(),
              environment: envOverride,
              force: force,
              dryRun: dryRun,
              fresh: fresh,
              withDependencies: withDependencies,
            )
          : await manager.runAll(
              environment: envOverride,
              force: force,
              dryRun: dryRun,
              fresh: fresh,
            );

      _printReport(report);
      succeed();
    } on SeederException catch (e) {
      fail('❌ ${e.message}');
    } catch (e) {
      fail('❌ Seeding failed: $e');
    } finally {
      if (!usingOverride) {
        await _closeDatabaseSafely();
      }
    }
  }

  Future<void> _ensureCliServicesBooted() async {
    if (!Khadem.container.has<SeederManager>()) {
      Khadem.register([CliServiceProvider()]);
      await Khadem.boot();
    }
  }

  Future<void> _discoverProjectSeeders(
    String projectRoot,
    SeederManager manager,
  ) async {
    final registryFile = File(
      p.join(projectRoot, 'lib', 'database', 'seeders', 'seeders.dart'),
    );
    if (!registryFile.existsSync()) {
      return;
    }

    final lib = await currentMirrorSystem().isolate.loadUri(
      registryFile.absolute.uri,
    );
    const symbol = Symbol('seedersList');
    if (!lib.declarations.containsKey(symbol)) {
      return;
    }

    final value = lib.getField(symbol).reflectee;
    if (value is List) {
      final discovered = value.whereType<Seeder>().toList();
      if (discovered.isNotEmpty) {
        manager.registerAll(discovered);
      }
    }
  }

  Future<void> _printStatus(SeederManager manager) async {
    final items = await manager.status();
    logger.info('📋 Seeder Registry (${items.length} registered):');
    for (final item in items) {
      final envLabel = item.environments.isEmpty
          ? 'all'
          : item.environments.join(',');
      final depsLabel = item.dependencies.isEmpty
          ? 'none'
          : item.dependencies.join(', ');
      final stateLabel = item.hasRun
          ? 'seeded (batch ${item.lastBatch ?? '-'}, env: ${item.lastEnvironment ?? '-'})'
          : 'pending';
      logger.info(
        ' - ${item.name} | state: $stateLabel | runOnce: ${item.runOnce} | '
        'envs: [$envLabel] | deps: [$depsLabel]',
      );
    }
  }

  void _printReport(SeederReport report) {
    if (report.dryRun) {
      logger.info(
        '🔍 Dry-run summary (${report.environment}): '
        '${report.planned.length} planned, ${report.skipped.length} skipped.',
      );
      return;
    }

    logger.info(
      '🌱 Seeding summary (${report.environment}, batch ${report.batch}): '
      '${report.executed.length} executed, ${report.skipped.length} skipped '
      'in ${report.totalDuration.inMilliseconds}ms.',
    );
  }

  Future<void> _closeDatabaseSafely() async {
    try {
      await Khadem.db.close();
    } catch (e) {
      logger.warning('⚠️ Failed to close database connections cleanly: $e');
    }
  }
}
