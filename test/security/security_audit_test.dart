import 'dart:io';

import 'package:khadem/contracts.dart';
import 'package:khadem/src/cli/command_registry.dart';
import 'package:khadem/src/cli/commands/security_audit_command.dart';
import 'package:khadem/src/core/logging/logger.dart';
import 'package:khadem/support.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

class _InMemoryEnv implements EnvInterface {
  final Map<String, String> _values;

  _InMemoryEnv(this._values);

  @override
  String? get(String key) => _values[key];

  @override
  String getOrDefault(String key, String defaultValue) =>
      _values[key] ?? defaultValue;

  @override
  String getOrFail(String key) {
    final val = _values[key];
    if (val == null) {
      throw StateError('Missing key: $key');
    }
    return val;
  }

  @override
  bool getBool(String key, {bool defaultValue = false}) {
    final val = _values[key]?.toLowerCase();
    if (val == null) return defaultValue;
    return val == 'true' || val == '1';
  }

  @override
  int getInt(String key, {int defaultValue = 0}) =>
      int.tryParse(_values[key] ?? '') ?? defaultValue;

  @override
  double getDouble(String key, {double defaultValue = 0.0}) =>
      double.tryParse(_values[key] ?? '') ?? defaultValue;

  @override
  List<String> getList(
    String key, {
    String separator = ',',
    List<String> defaultValue = const [],
  }) => _values[key]?.split(separator) ?? defaultValue;

  @override
  void set(String key, String value) => _values[key] = value;

  @override
  bool has(String key) => _values.containsKey(key);

  @override
  Map<String, String> all() => Map.unmodifiable(_values);

  @override
  List<String> get loadedFiles => const [];

  @override
  void loadFromFile(String path) {}

  @override
  void clear() => _values.clear();

  @override
  List<String> validateRequired(List<String> requiredKeys) =>
      requiredKeys.where((k) => !_values.containsKey(k)).toList();
}

void main() {
  group('SecurityAuditService', () {
    test('reports zero findings for hardened production environment', () {
      final report = SecurityAuditService.auditEnvironment({
        'APP_ENV': 'production',
        'APP_DEBUG': 'false',
        'APP_URL': 'https://api.example.com',
        'JWT_SECRET': 'a_very_strong_random_secret_with_more_than_32_chars',
        'MAIL_DRIVER': 'smtp',
        'REDIS_HOST': 'redis.internal',
        'REDIS_PASSWORD': 'strong-redis-password',
      });

      expect(report.findings, isEmpty);
      expect(report.isProductionSafe, isTrue);
      expect(report.hasBlockingIssues, isFalse);
    });

    test('flags critical issues in unsafe production environment', () {
      final report = SecurityAuditService.auditEnvironment({
        'APP_ENV': 'production',
        'APP_DEBUG': 'true',
        'APP_URL': 'http://api.example.com',
        'JWT_SECRET': 'jwt_secret_key_here',
        'MAIL_DRIVER': 'log',
        'REDIS_HOST': 'localhost',
        'REDIS_PASSWORD': '',
      }, isGitignoreMissingEnv: true);

      expect(report.isProductionSafe, isFalse);
      expect(report.criticalCount, equals(2));
      expect(report.highCount, equals(2));
      expect(report.mediumCount, equals(2));
    });

    test(
      'assertProductionSafe throws ConfigException in unsafe production',
      () {
        final unsafeEnv = _InMemoryEnv({
          'APP_ENV': 'production',
          'APP_DEBUG': 'true',
          'JWT_SECRET': 'short',
        });

        expect(
          () => SecurityAuditService.assertProductionSafe(unsafeEnv),
          throwsA(isA<ConfigException>()),
        );
      },
    );

    test('assertProductionSafe succeeds in development or safe production', () {
      final devEnv = _InMemoryEnv({
        'APP_ENV': 'development',
        'APP_DEBUG': 'true',
        'JWT_SECRET': 'short',
      });
      final safeProdEnv = _InMemoryEnv({
        'APP_ENV': 'production',
        'APP_DEBUG': 'false',
        'JWT_SECRET': '0123456789abcdef0123456789abcdef0123456789',
      });

      expect(
        () => SecurityAuditService.assertProductionSafe(devEnv),
        returnsNormally,
      );
      expect(
        () => SecurityAuditService.assertProductionSafe(safeProdEnv),
        returnsNormally,
      );
    });
  });

  group('SecurityAuditService & SecurityAuditCommand directory checks', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('khadem_security_audit_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('registers security:audit command in CommandRegistry', () {
      final registry = CommandRegistry(Logger());
      expect(
        registry.coreCommands.any((c) => c.name == 'security:audit'),
        isTrue,
      );
    });

    test(
      'command fails with exit code 1 on critical findings and passes on clean dir',
      () async {
        File(p.join(tempDir.path, '.gitignore')).writeAsStringSync('.env\n');
        File(p.join(tempDir.path, '.env')).writeAsStringSync(
          'APP_ENV=production\nAPP_DEBUG=true\nJWT_SECRET=weak\n',
        );

        final failCmd = SecurityAuditCommand(logger: Logger());
        await failCmd.handle(['--path', tempDir.path]);
        expect(failCmd.exitCode, equals(1));

        File(p.join(tempDir.path, '.env')).writeAsStringSync(
          'APP_ENV=production\nAPP_DEBUG=false\n'
          'APP_URL=https://khadem.dev\n'
          'JWT_SECRET=super_strong_production_secret_key_with_high_entropy_64\n'
          'MAIL_DRIVER=smtp\n',
        );

        final passCmd = SecurityAuditCommand(logger: Logger());
        await passCmd.handle(['--path', tempDir.path]);
        expect(passCmd.exitCode, equals(0));
      },
    );
  });
}
