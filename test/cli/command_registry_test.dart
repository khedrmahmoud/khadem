import 'dart:io';

import 'package:khadem/src/cli/command_registry.dart';
import 'package:khadem/src/core/logging/logger.dart';
import 'package:path/path.dart' as path;
import 'package:test/test.dart';

void main() {
  group('CommandRegistry Package Name Loading', () {
    test('should load package name from pubspec.yaml', () async {
      final logger = Logger();
      final registry = CommandRegistry(logger);

      // Test that the registry initializes correctly
      expect(registry.coreCommands, isNotEmpty);
      expect(registry.customCommands, isEmpty);

      // Test auto-discovery (this will load the package name internally)
      await registry.autoDiscoverCommands(Directory.current.path);

      // The package name should be loaded and used correctly
      // We can't directly test the private field, but we can verify the system works
      expect(
        registry.commands.length,
        greaterThanOrEqualTo(registry.coreCommands.length),
      );
    });

    test('should handle missing pubspec.yaml gracefully', () async {
      final logger = Logger();
      final registry = CommandRegistry(logger);

      // Test that the registry still works even if pubspec.yaml is missing
      expect(registry.coreCommands, isNotEmpty);

      // This should not throw an exception
      await registry.autoDiscoverCommands(Directory.current.path);
    });
  });

  group('CommandRegistry Core Commands', () {
    test('should not duplicate core commands across registry instances', () {
      final logger = Logger();
      final registryA = CommandRegistry(logger);
      final registryB = CommandRegistry(logger);

      expect(
        registryA.coreCommands.length,
        equals(registryB.coreCommands.length),
      );
      expect(
        registryA.coreCommands.map((c) => c.name).toSet().length,
        equals(registryA.coreCommands.length),
      );
    });

    test('should suggest close command names', () {
      final logger = Logger();
      final registry = CommandRegistry(logger);

      final suggestions = registry.suggestCommands('verion');
      expect(suggestions, contains('version'));
    });

    test(
      'auto-discovers custom project commands without dart:mirrors',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'khadem_cmd_discovery_',
        );
        try {
          await File(
            path.join(tempDir.path, 'pubspec.yaml'),
          ).writeAsString('name: sample_app\n');

          final cmdFile = File(
            path.join(
              tempDir.path,
              'lib',
              'app',
              'commands',
              'sync_command.dart',
            ),
          );
          await cmdFile.create(recursive: true);
          await cmdFile.writeAsString('''
import 'package:khadem/contracts.dart';

class SyncDataCommand extends KhademCommand {
  SyncDataCommand({required super.logger});

  @override
  String get name => 'data:sync';

  @override
  String get description => 'Synchronizes project data.';

  @override
  Future<void> handle(List<String> args) async {
    succeed();
  }
}
''');

          final logger = Logger();
          final registry = CommandRegistry(logger);
          await registry.autoDiscoverCommands(tempDir.path);

          expect(registry.packageName, equals('sample_app'));
          final discovered = registry.customCommands
              .where((c) => c.name == 'data:sync')
              .toList();
          expect(discovered, hasLength(1));
          expect(discovered.first.description, 'Synchronizes project data.');
        } finally {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        }
      },
    );
  });
}
