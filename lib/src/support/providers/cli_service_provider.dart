import 'dart:io';

import 'package:khadem/config.dart';
import 'package:khadem/contracts.dart'
    show ConfigInterface, ContainerInterface, EnvInterface, ServiceProvider;
import 'package:khadem/database/drivers.dart';
import 'package:khadem/database/migrations.dart';
import 'package:khadem/logging.dart';
import 'package:khadem/queue.dart' show QueueManager;

import '../utils/dart_script_runner.dart';

/// A lightweight service provider for CLI-only context.
/// Does not start servers or workers, just logging + database + migrator.
class CliServiceProvider extends ServiceProvider {
  @override
  void register(ContainerInterface container) {
    final configPath = _resolveConfigPath();

    container.lazySingleton<EnvInterface>((c) => EnvSystem());
    container.singleton<ConfigInterface>(
      (c) => ConfigSystem(
        configPath: configPath,
        environment: c.resolve<EnvInterface>().getOrDefault(
          'APP_ENV',
          'development',
        ),
      ),
    );

    container.lazySingleton<Logger>(
      (c) => Logger()..addHandler(ConsoleLogHandler()),
    );

    container.lazySingleton<DatabaseManager>(
      (c) => DatabaseManager(c.resolve<ConfigInterface>()),
    );
    container.lazySingleton<Migrator>(
      (c) => Migrator(c.resolve<DatabaseManager>()),
    );
    container.lazySingleton<SeederManager>((c) => SeederManager());
    container.lazySingleton<QueueManager>(
      (c) => QueueManager(c.resolve<ConfigInterface>()),
    );
  }

  @override
  Future<void> boot(ContainerInterface container) async {
    final envSystem = container.resolve<EnvInterface>();
    envSystem.loadFromFile('.env');

    final config = container.resolve<ConfigInterface>() as ConfigSystem;
    config.setEnvironment(envSystem.getOrDefault('APP_ENV', 'development'));

    final logger = container.resolve<Logger>();
    final queue = container.resolve<QueueManager>();

    await _loadConfigsFromAppConfig(config, logger);
    _ensureDatabaseConfigFromEnv(envSystem, config);

    try {
      queue.loadFromConfig();
    } catch (e) {
      logger.warning(
        '⚠️ Queue not configured. Queue-related commands may fail. ($e)',
      );
    }

    logger.info('✅ CLI services initialized');
  }

  void _ensureDatabaseConfigFromEnv(EnvInterface env, ConfigInterface config) {
    final driver = env.getOrDefault('DB_CONNECTION', 'mysql');

    final existing = config.get<Map<String, dynamic>>(
      'database.connections.$driver',
    );
    if (existing != null) {
      return;
    }

    config.set('database.default', driver);

    switch (driver) {
      case 'sqlite':
        final sqlitePath = env.getOrDefault(
          'DB_DATABASE',
          'storage/database.sqlite',
        );
        config.set('database.connections.sqlite', <String, dynamic>{
          'driver': 'sqlite',
          'database': sqlitePath,
          'path': sqlitePath,
        });
        return;

      case 'postgres':
      case 'postgresql':
      case 'pgsql':
        config.set('database.connections.$driver', <String, dynamic>{
          'driver': driver,
          'host': env.getOrDefault('DB_HOST', '127.0.0.1'),
          'port': env.getInt('DB_PORT', defaultValue: 5432),
          'database': env.getOrDefault('DB_DATABASE', 'khadem'),
          'username': env.getOrDefault('DB_USERNAME', 'postgres'),
          'password': env.getOrDefault('DB_PASSWORD', ''),
        });
        return;

      case 'mysql':
      default:
        config.set('database.connections.mysql', <String, dynamic>{
          'driver': 'mysql',
          'host': env.getOrDefault('DB_HOST', '127.0.0.1'),
          'port': env.getInt('DB_PORT', defaultValue: 3306),
          'database': env.getOrDefault('DB_DATABASE', 'khadem'),
          'username': env.getOrDefault('DB_USERNAME', 'root'),
          'password': env.getOrDefault('DB_PASSWORD', ''),
        });
        return;
    }
  }

  String _resolveConfigPath() {
    const primary = 'config';
    if (Directory(primary).existsSync()) {
      return primary;
    }

    const examplePath = 'example/config';
    if (Directory(examplePath).existsSync()) {
      return examplePath;
    }

    return primary;
  }

  Future<void> _loadConfigsFromAppConfig(
    ConfigSystem config,
    Logger logger,
  ) async {
    final candidates = <String>[
      'lib/config/app.dart',
      'example/lib/config/app.dart',
    ];

    for (final relative in candidates) {
      final file = File(relative);
      if (!file.existsSync()) continue;

      final source = await file.readAsString();
      if (!source.contains('class AppConfig') || !source.contains('configs')) {
        continue;
      }

      try {
        final importUri = file.absolute.uri.toString();
        final script =
            '''
import 'dart:convert';
import 'dart:isolate';
import '$importUri';

Future<void> main(List<String> args, [SendPort? replyTo]) async {
  final payload = AppConfig.configs;
  if (replyTo != null) {
    replyTo.send(payload);
  } else {
    print(jsonEncode(payload));
  }
}
''';

        final rawResult = await DartScriptRunner.runJsonScript(
          projectRoot: Directory.current.path,
          scriptSource: script,
          filePrefix: 'khadem_cfg',
        );

        if (rawResult is Map) {
          final registry = <String, Map<String, dynamic>>{};
          rawResult.forEach((key, value) {
            if (key is String && value is Map) {
              registry[key] = Map<String, dynamic>.from(value);
            }
          });

          if (registry.isNotEmpty) {
            config.loadFromRegistry(registry);
            logger.info('✅ Loaded configs from $relative');
            return;
          }
        }
      } catch (e) {
        logger.warning('⚠️ Failed to load configs from $relative ($e)');
      }
    }
  }
}
