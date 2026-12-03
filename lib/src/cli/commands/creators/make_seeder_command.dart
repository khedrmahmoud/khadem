import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../contracts/cli/command.dart';
import '../../utils/cli_naming.dart';

class MakeSeederCommand extends KhademCommand {
  MakeSeederCommand({required super.logger}) {
    argParser
      ..addOption(
        'name',
        abbr: 'n',
        help: 'Seeder name (e.g. UserSeeder or auth/UserSeeder)',
      )
      ..addOption(
        'path',
        abbr: 'p',
        defaultsTo: '.',
        help: 'Project root directory containing lib/database/seeders.',
      )
      ..addOption(
        'table',
        abbr: 't',
        help: 'Optional target table to scaffold seedIfEmpty + MapFactory.',
      )
      ..addOption(
        'env',
        abbr: 'e',
        help:
            'Comma-separated allowed environments (e.g. development,testing).',
      )
      ..addFlag(
        'once',
        negatable: false,
        help: 'Mark the generated seeder with runOnce => true.',
      );
  }

  @override
  String get name => 'make:seeder';

  @override
  String get description => 'Create a new database seeder and update registry.';

  @override
  Future<void> handle(List<String> args) async {
    final parsed = argResults ?? argParser.parse(args);
    final input = parsed['name'] as String?;
    final projectPath = parsed['path'] as String? ?? '.';
    final targetTable = parsed['table'] as String?;
    final envOption = parsed['env'] as String?;
    final runOnce = parsed['once'] as bool? ?? false;

    if (input == null || input.trim().isEmpty) {
      logger.error('❌ Usage: khadem make:seeder --name=UserSeeder');
      exitCode = 1;
      return;
    }

    final resolvedRoot = projectPath == '.'
        ? Directory.current.path
        : projectPath;

    final parts = CliNaming.splitFolderAndName(input);
    final folder = parts.folder;
    final raw = parts.name;

    final classBase = CliNaming.ensureSuffix(
      CliNaming.toPascalCase(raw),
      'Seeder',
    );
    final fileBaseRaw = CliNaming.toSnakeCase(raw);
    final fileBase = fileBaseRaw.endsWith('_seeder')
        ? fileBaseRaw
        : CliNaming.ensureSuffix(fileBaseRaw, '_seeder');

    final seederDir = folder.isEmpty
        ? p.join(resolvedRoot, 'lib', 'database', 'seeders')
        : p.join(resolvedRoot, 'lib', 'database', 'seeders', folder);

    final filePath = p.join(seederDir, '$fileBase.dart');
    final file = File(filePath);

    if (await file.exists()) {
      logger.error('❌ Seeder file already exists at $filePath');
      exitCode = 1;
      return;
    }

    await file.create(recursive: true);

    final envsList = envOption
        ?.split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    final hasTable = targetTable != null && targetTable.trim().isNotEmpty;
    final imports = StringBuffer()
      ..writeln("import 'package:khadem/contracts.dart' show Seeder;");
    if (hasTable) {
      imports.writeln(
        "import 'package:khadem/database/seeding.dart' show MapFactory;",
      );
    }

    final metadataLines = StringBuffer();
    if (envsList != null && envsList.isNotEmpty) {
      final quoted = envsList.map((e) => "'$e'").join(', ');
      metadataLines
        ..writeln()
        ..writeln('  @override')
        ..writeln('  List<String> get environments => const [$quoted];');
    }
    if (runOnce) {
      metadataLines
        ..writeln()
        ..writeln('  @override')
        ..writeln('  bool get runOnce => true;');
    }

    final runBody = hasTable
        ? '''
    await seedIfEmpty('${targetTable.trim()}', () async {
      final rows = MapFactory(
        table: '${targetTable.trim()}',
        builder: (fake, index) => <String, dynamic>{
          'name': fake.fullName(),
          'email': fake.unique.email(),
        },
      ).count(10).withSeed(42).makeMaps();

      await insertBatch('${targetTable.trim()}', rows);
      log('🌱 Seeded \${rows.length} rows into ${targetTable.trim()}.');
    });'''
        : '''
    log('🌱 Running $classBase...');
    // Implement seeding logic using table(), insertBatch(), or MapFactory.''';

    await file.writeAsString(
      '''
${imports.toString().trim()}

class $classBase extends Seeder {$metadataLines
  @override
  Future<void> run() async {
$runBody
  }
}
'''
          .trim(),
    );

    logger.info('✅ Seeder "$classBase" created successfully at $filePath');

    await _updateSeedersRegistry(resolvedRoot);
    logger.info('🔄 seeders.dart updated successfully.');

    exitCode = 0;
  }

  Future<void> _updateSeedersRegistry(String projectRoot) async {
    final dir = Directory(p.join(projectRoot, 'lib', 'database', 'seeders'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    final files =
        dir
            .listSync(recursive: true)
            .whereType<File>()
            .where(
              (f) =>
                  f.path.endsWith('.dart') && !f.path.endsWith('seeders.dart'),
            )
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));

    final buffer = StringBuffer();
    buffer.writeln("import 'package:khadem/contracts.dart' show Seeder;\n");

    final classNames = <String>[];

    for (final file in files) {
      final fileName = file.uri.pathSegments.last;
      final relative = file.path.replaceAll('\\', '/');
      final importPath = relative.split('lib/database/seeders/').last;

      // Example: user_seeder.dart => UserSeeder
      final className = CliNaming.ensureSuffix(
        CliNaming.toPascalCase(fileName.replaceAll('.dart', '')),
        'Seeder',
      );

      classNames.add(className);
      buffer.writeln("import '$importPath';");
    }

    buffer.writeln(
      '\n// Seeder registry - automatically maintained by the seeder generator',
    );
    buffer.writeln(
      "// This file is used by the 'khadem db:seed' command to discover and run seeders",
    );
    buffer.writeln('List<Seeder> seedersList = <Seeder>[');
    for (final className in classNames) {
      buffer.writeln('  $className(),');
    }
    buffer.writeln('];');

    final output = File(
      p.join(projectRoot, 'lib', 'database', 'seeders', 'seeders.dart'),
    );
    await output.writeAsString(buffer.toString());
  }
}
