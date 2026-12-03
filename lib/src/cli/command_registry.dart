import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:yaml/yaml.dart';

import '../contracts/cli/command.dart';
import '../core/logging/logger.dart';
import '../support/utils/dart_script_runner.dart';
import 'commands/build_command.dart';
import 'commands/creators/make_command_command.dart';
import 'commands/creators/make_controller_command.dart';
import 'commands/creators/make_event_command.dart';
import 'commands/creators/make_exception_command.dart';
import 'commands/creators/make_job_command.dart';
import 'commands/creators/make_listener_command.dart';
import 'commands/creators/make_mail_command.dart';
import 'commands/creators/make_middleware_command.dart';
import 'commands/creators/make_migration_command.dart';
import 'commands/creators/make_model_command.dart';
import 'commands/creators/make_observer_command.dart';
import 'commands/creators/make_provider_command.dart';
import 'commands/creators/make_request_command.dart';
import 'commands/creators/make_rule_command.dart';
import 'commands/creators/make_seeder_command.dart';
import 'commands/creators/make_test_command.dart';
import 'commands/creators/make_view_command.dart';
import 'commands/db_seed_command.dart';
import 'commands/doctor_command.dart';
import 'commands/new_command.dart';
import 'commands/security_audit_command.dart';
import 'commands/serve_command.dart';
import 'commands/storage_link_command.dart';
import 'commands/version_command.dart';

class _DiscoveredProjectCommand extends KhademCommand {
  final String _name;
  final String _description;
  final String _className;
  final File _commandFile;
  final String _projectRoot;

  @override
  String get name => _name;

  @override
  String get description => _description;

  _DiscoveredProjectCommand({
    required super.logger,
    required String name,
    required String description,
    required String className,
    required File commandFile,
    required String projectRoot,
  }) : _name = name,
       _description = description,
       _className = className,
       _commandFile = commandFile,
       _projectRoot = projectRoot;

  @override
  Future<void> handle(List<String> args) async {
    final importUri = _commandFile.absolute.uri.toString();
    final script =
        '''
import 'dart:io';
import 'package:khadem/logging.dart';
import '$importUri';

Future<void> main(List<String> args) async {
  final logger = Logger()..addHandler(ConsoleLogHandler());
  final command = _instantiate(logger);
  await command.handle(args);
  exitCode = command.exitCode;
}

dynamic _instantiate(Logger logger) {
  return $_className(logger: logger);
}
''';

    final code = await DartScriptRunner.runProcessScript(
      projectRoot: _projectRoot,
      scriptSource: script,
      args: args,
      filePrefix: 'khadem_cmd',
    );
    if (code != 0) {
      fail('Command $_name exited with code $code.', code: code);
      return;
    }
    succeed();
  }
}

/// Core registry to manage and load CLI commands without runtime mirrors.
class CommandRegistry {
  final Logger logger;
  final List<KhademCommand> _coreCommands = [];
  final List<KhademCommand> _customCommands = [];
  String? _packageName;

  CommandRegistry(this.logger) {
    _registerCoreCommands();
  }

  /// Active project package name loaded from `pubspec.yaml`, if resolved.
  String? get packageName => _packageName;

  void _registerCoreCommands() {
    if (_coreCommands.isNotEmpty) return;

    _coreCommands.addAll([
      NewCommand(logger: logger),
      // Creators
      MakeModelCommand(logger: logger),
      MakeMigrationCommand(logger: logger),
      MakeControllerCommand(logger: logger),
      MakeCommandCommand(logger: logger),
      MakeMiddlewareCommand(logger: logger),
      MakeProviderCommand(logger: logger),
      MakeListenerCommand(logger: logger),
      MakeJobCommand(logger: logger),
      MakeEventCommand(logger: logger),
      MakeObserverCommand(logger: logger),
      MakeSeederCommand(logger: logger),
      MakeViewCommand(logger: logger),
      MakeRequestCommand(logger: logger),
      MakeExceptionCommand(logger: logger),
      MakeMailCommand(logger: logger),
      MakeTestCommand(logger: logger),
      MakeRuleCommand(logger: logger),
      //
      ServeCommand(logger: logger),
      BuildCommand(logger: logger),
      DbSeedCommand(logger: logger),
      VersionCommand(logger: logger),
      StorageLinkCommand(logger: logger),
      SecurityAuditCommand(logger: logger),
      DoctorCommand(logger: logger),
    ]);
  }

  /// Register additional custom CLI commands (e.g., from plugins).
  void registerCustom(KhademCommand command) {
    registerCustomCommand(command);
  }

  /// Programmatic API for external projects to register custom commands.
  /// This is the recommended way for external projects to add commands.
  void registerCustomCommand(KhademCommand command) {
    if (_customCommands.any((c) => c.name == command.name)) return;
    _customCommands.add(command);
    logger.info('✅ Registered custom command: ${command.name}');
  }

  /// Returns close matches for a command name (for smarter UX on typos).
  List<String> suggestCommands(String input, {int limit = 3}) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return const [];

    final names = commands.map((c) => c.name).toSet().toList();
    names.sort();

    final scored = <({String name, int score})>[];
    for (final name in names) {
      scored.add((name: name, score: _levenshtein(trimmed, name)));
    }

    scored.sort((a, b) => a.score.compareTo(b.score));
    return scored.take(limit).map((e) => e.name).toList();
  }

  /// Auto-discovers custom project commands under `app/commands` or
  /// `lib/app/commands` via static Dart source inspection (AOT-safe).
  Future<void> autoDiscoverCommands(String projectPath) async {
    try {
      await _loadPackageName(projectPath);

      final candidateDirs = <Directory>[
        Directory(path.join(projectPath, 'app', 'commands')),
        Directory(path.join(projectPath, 'lib', 'app', 'commands')),
      ];

      for (final commandsDir in candidateDirs) {
        if (!await commandsDir.exists()) {
          continue;
        }

        final commandFiles = await _findCommandFiles(commandsDir);
        for (final file in commandFiles) {
          await _discoverCommandsInFile(file, projectPath);
        }
      }
    } catch (e) {
      logger.warning('Failed to auto-discover commands: $e');
    }
  }

  Future<List<File>> _findCommandFiles(Directory commandsDir) async {
    final files = <File>[];

    await for (final entity in commandsDir.list(recursive: true)) {
      if (entity is File && entity.path.endsWith('.dart')) {
        final base = path.basename(entity.path).toLowerCase();
        if (!base.endsWith('_command.dart')) {
          continue;
        }
        if (!entity.path.contains('core') &&
            !entity.path.contains('creators')) {
          files.add(entity);
        }
      }
    }

    return files;
  }

  Future<void> _discoverCommandsInFile(File file, String projectRoot) async {
    final source = await file.readAsString();
    final classMatches = RegExp(
      r'class\s+([A-Za-z_]\w*)\s+extends\s+KhademCommand\b',
    ).allMatches(source);

    for (final match in classMatches) {
      final className = match.group(1);
      if (className == null || className.startsWith('_')) {
        continue;
      }

      final nameMatch = RegExp(
        r'''String\s+get\s+name\s*=>\s*(['"])([^'"]+)\1''',
      ).firstMatch(source);
      if (nameMatch == null) {
        continue;
      }

      final cmdName = nameMatch.group(2)!.trim();
      if (cmdName.isEmpty ||
          _coreCommands.any((c) => c.name == cmdName) ||
          _customCommands.any((c) => c.name == cmdName)) {
        continue;
      }

      final descMatch = RegExp(
        r'''String\s+get\s+description\s*=>\s*(['"])([^'"]*)\1''',
      ).firstMatch(source);
      final description = descMatch?.group(2) ?? 'Custom project command';

      registerCustomCommand(
        _DiscoveredProjectCommand(
          logger: logger,
          name: cmdName,
          description: description,
          className: className,
          commandFile: file,
          projectRoot: projectRoot,
        ),
      );
    }
  }

  Future<void> _loadPackageName(String projectPath) async {
    try {
      final pubspecFile = File(path.join(projectPath, 'pubspec.yaml'));
      if (!await pubspecFile.exists()) {
        _packageName = path.basename(projectPath);
        return;
      }

      final content = await pubspecFile.readAsString();
      final yaml = loadYaml(content) as Map<dynamic, dynamic>;
      _packageName = yaml['name'] as String?;
      _packageName ??= path.basename(projectPath);
    } catch (_) {
      _packageName = path.basename(projectPath);
    }
  }

  int _levenshtein(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;

    final aLen = a.length;
    final bLen = b.length;

    var prev = List<int>.generate(bLen + 1, (i) => i);
    var curr = List<int>.filled(bLen + 1, 0);

    for (var i = 1; i <= aLen; i++) {
      curr[0] = i;
      final aChar = a.codeUnitAt(i - 1);

      for (var j = 1; j <= bLen; j++) {
        final cost = aChar == b.codeUnitAt(j - 1) ? 0 : 1;
        final deletion = prev[j] + 1;
        final insertion = curr[j - 1] + 1;
        final substitution = prev[j - 1] + cost;
        curr[j] = deletion < insertion
            ? (deletion < substitution ? deletion : substitution)
            : (insertion < substitution ? insertion : substitution);
      }

      final tmp = prev;
      prev = curr;
      curr = tmp;
    }

    return prev[bLen];
  }

  /// Get all registered commands (core + custom).
  List<KhademCommand> get commands => [..._coreCommands, ..._customCommands];

  /// Get only core commands.
  List<KhademCommand> get coreCommands => _coreCommands;

  /// Get only custom commands.
  List<KhademCommand> get customCommands => _customCommands;
}
