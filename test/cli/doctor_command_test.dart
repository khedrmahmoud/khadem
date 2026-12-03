import 'dart:convert';
import 'dart:io';

import 'package:khadem/cli.dart';
import 'package:khadem/src/cli/command_registry.dart';
import 'package:khadem/src/core/logging/logger.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('khadem_doctor_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<void> seedHealthyProject(Directory root) async {
    await File(p.join(root.path, 'pubspec.yaml')).writeAsString('''
name: sample_app
version: 1.0.0
dependencies:
  khadem: ^2.3.0
''');
    await Directory(p.join(root.path, 'config')).create(recursive: true);
    await File(
      p.join(root.path, 'config', 'app.dart'),
    ).writeAsString('// app config\n');
    await Directory(
      p.join(root.path, 'storage', 'logs'),
    ).create(recursive: true);
    await Directory(
      p.join(root.path, 'storage', 'cache'),
    ).create(recursive: true);
    await File(p.join(root.path, '.gitignore')).writeAsString('.env\n');
    await File(p.join(root.path, '.env')).writeAsString('''
APP_ENV=development
APP_DEBUG=true
JWT_SECRET=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
DB_CONNECTION=sqlite
DB_DATABASE=:memory:
''');
  }

  group('DoctorService & DoctorCommand', () {
    test('registers doctor as a core CLI command', () {
      final logger = Logger();
      final registry = CommandRegistry(logger);
      expect(
        registry.coreCommands.any((command) => command.name == 'doctor'),
        isTrue,
      );
    });

    test('passes all diagnostics cleanly on a healthy project', () async {
      await seedHealthyProject(tempDir);

      final report = await DoctorService.run(
        projectPath: tempDir.path,
        dartVersionOverride: '3.10.4 (stable)',
      );

      expect(report.isHealthy, isTrue);
      expect(report.failCount, equals(0));
      expect(report.warnCount, equals(0));
      expect(report.dartVersion, equals('3.10.4'));
      expect(
        report.checks.any(
          (c) =>
              c.id == 'storage-writable' && c.status == DoctorCheckStatus.pass,
        ),
        isTrue,
      );
      expect(
        report.checks.any(
          (c) =>
              c.id == 'connectivity-checks' &&
              c.status == DoctorCheckStatus.skipped,
        ),
        isTrue,
      );
    });

    test('fails when Dart SDK version is below minimum supported', () async {
      await seedHealthyProject(tempDir);

      final report = await DoctorService.run(
        projectPath: tempDir.path,
        dartVersionOverride: '3.8.1 (stable)',
      );

      expect(report.isHealthy, isFalse);
      final sdkCheck = report.checks.firstWhere((c) => c.id == 'dart-sdk');
      expect(sdkCheck.status, equals(DoctorCheckStatus.fail));
    });

    test('probes configured DB and Redis connectivity when enabled', () async {
      await seedHealthyProject(tempDir);
      await File(p.join(tempDir.path, '.env')).writeAsString('''
APP_ENV=production
APP_DEBUG=false
APP_URL=https://api.example.com
JWT_SECRET=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
DB_CONNECTION=postgres
DB_HOST=db.internal
DB_PORT=5432
REDIS_HOST=redis.internal
REDIS_PORT=6379
REDIS_PASSWORD=super_secure_redis_password
''');

      final probedEndpoints = <String>[];
      final report = await DoctorService.run(
        projectPath: tempDir.path,
        checkConnections: true,
        dartVersionOverride: '3.10.4',
        tcpProbe: (host, port, _) async {
          probedEndpoints.add('$host:$port');
          return host == 'db.internal';
        },
      );

      expect(
        probedEndpoints,
        equals(['db.internal:5432', 'redis.internal:6379']),
      );
      final dbCheck = report.checks.firstWhere(
        (c) => c.id == 'database-connectivity',
      );
      final redisCheck = report.checks.firstWhere(
        (c) => c.id == 'redis-connectivity',
      );
      expect(dbCheck.status, equals(DoctorCheckStatus.pass));
      expect(redisCheck.status, equals(DoctorCheckStatus.fail));
      expect(report.isHealthy, isFalse);
    });

    test('DoctorCommand outputs valid JSON and honors --strict', () async {
      await seedHealthyProject(tempDir);
      await File(p.join(tempDir.path, '.env')).delete();
      await File(
        p.join(tempDir.path, '.env.example'),
      ).writeAsString('APP_ENV=local\n');

      final output = <String>[];
      final command = DoctorCommand(
        logger: Logger(),
        dartVersionOverride: '3.10.4',
        outputWriter: output.add,
      );

      await command.handle(['--path', tempDir.path, '--json']);
      expect(command.exitCode, equals(0));
      expect(output, hasLength(1));

      final decoded = jsonDecode(output.single) as Map<String, dynamic>;
      expect(decoded['healthy'], isTrue);
      expect(
        (decoded['summary'] as Map<String, dynamic>)['warn'],
        greaterThan(0),
      );

      final strictCommand = DoctorCommand(
        logger: Logger(),
        dartVersionOverride: '3.10.4',
        outputWriter: (_) {},
      );
      await strictCommand.handle([
        '--path',
        tempDir.path,
        '--strict',
        '--json',
      ]);
      expect(strictCommand.exitCode, equals(1));
    });
  });
}
