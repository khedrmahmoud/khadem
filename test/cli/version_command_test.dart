import 'dart:io';

import 'package:khadem/src/cli/commands/version_command.dart';
import 'package:khadem/src/core/logging/logger.dart';
import 'package:khadem/src/core/logging/logging_writers/callback_writer.dart';
import 'package:khadem/src/support/utils/package_metadata.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

void main() {
  group('KhademPackageMetadataLoader & VersionCommand', () {
    test(
      'metadata matches pubspec.yaml and fallback constants stay synced',
      () {
        KhademPackageMetadataLoader.clearCache();
        final pubspecYaml =
            loadYaml(File('pubspec.yaml').readAsStringSync()) as YamlMap;
        final expectedVersion = pubspecYaml['version'] as String;
        final expectedReleaseDate = pubspecYaml['release_date'] as String;
        final expectedDoc = pubspecYaml['documentation'] as String;

        final metadata = KhademPackageMetadataLoader.loadSync(
          forceReload: true,
        );

        expect(metadata.version, equals(expectedVersion));
        expect(metadata.releaseDate, equals(expectedReleaseDate));
        expect(metadata.documentation, equals(expectedDoc));
        expect(
          KhademPackageMetadataLoader.fallbackVersion,
          equals(expectedVersion),
        );
        expect(
          KhademPackageMetadataLoader.fallbackReleaseDate,
          equals(expectedReleaseDate),
        );
      },
    );

    test(
      'VersionCommand logs framework metadata and sets exitCode 0',
      () async {
        final messages = <String>[];
        final logger = Logger()
          ..addHandler(
            CallbackLogHandler((_, message, _, _) => messages.add(message)),
          );
        final command = VersionCommand(logger: logger);

        await command.handle([]);

        final metadata = KhademPackageMetadataLoader.loadSync();
        expect(command.exitCode, equals(0));
        expect(
          messages.any((m) => m.contains('Version: ${metadata.version}')),
          isTrue,
        );
        expect(
          messages.any(
            (m) => m.contains('Release Date: ${metadata.releaseDate}'),
          ),
          isTrue,
        );
        expect(messages.any((m) => m.contains(metadata.documentation)), isTrue);
      },
    );

    test(
      'CLI --version resolves real version even outside repo directory',
      timeout: const Timeout(Duration(seconds: 90)),
      () async {
        final cliScript = File('bin/khadem.dart').absolute.path;
        final packageConfig = File('.dart_tool/package_config.json').absolute;
        final args = <String>[
          if (packageConfig.existsSync()) '--packages=${packageConfig.path}',
          cliScript,
          '--version',
        ];
        final result = await Process.run(
          Platform.resolvedExecutable,
          args,
          workingDirectory: Directory.systemTemp.path,
        );

        final metadata = KhademPackageMetadataLoader.loadSync();
        expect(result.exitCode, equals(0), reason: result.stderr.toString());
        expect(
          result.stdout.toString(),
          contains('Version: ${metadata.version}'),
        );
        expect(result.stdout.toString(), isNot(contains('Version: unknown')));
        expect(
          result.stdout.toString(),
          contains('Release Date: ${metadata.releaseDate}'),
        );
      },
    );
  });
}
