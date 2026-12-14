import 'dart:convert';
import 'dart:io';

import '../../contracts/cli/command.dart';
import '../diagnostics/doctor_service.dart';

/// CLI command that diagnoses runtime, project configuration, storage
/// permissions, and optional live service connectivity (`khadem doctor`).
class DoctorCommand extends KhademCommand {
  final DoctorTcpProbe? _tcpProbe;
  final String? _dartVersionOverride;
  final void Function(String line)? _outputWriter;

  @override
  String get name => 'doctor';

  @override
  String get description =>
      'Diagnose Dart SDK, environment config, storage permissions, and connectivity.';

  /// Creates a [DoctorCommand].
  DoctorCommand({
    required super.logger,
    DoctorTcpProbe? tcpProbe,
    String? dartVersionOverride,
    void Function(String line)? outputWriter,
  }) : _tcpProbe = tcpProbe,
       _dartVersionOverride = dartVersionOverride,
       _outputWriter = outputWriter {
    argParser
      ..addOption(
        'path',
        abbr: 'p',
        defaultsTo: '.',
        help: 'Project root directory to inspect.',
      )
      ..addOption(
        'env-file',
        defaultsTo: '.env',
        help: 'Environment file name to inspect.',
      )
      ..addFlag(
        'check-connections',
        abbr: 'c',
        negatable: false,
        help: 'Test TCP/file connectivity for configured DB and Redis.',
      )
      ..addFlag(
        'strict',
        negatable: false,
        help: 'Exit non-zero on warnings in addition to failures.',
      )
      ..addFlag(
        'json',
        negatable: false,
        help: 'Emit diagnostic report as formatted JSON.',
      );
  }

  @override
  Future<void> handle(List<String> args) async {
    final parsed = argResults ?? argParser.parse(args);
    final rawPath = parsed['path'] as String? ?? '.';
    final projectPath = rawPath == '.' ? Directory.current.path : rawPath;
    final envFile = parsed['env-file'] as String? ?? '.env';
    final checkConnections = parsed['check-connections'] as bool? ?? false;
    final strict = parsed['strict'] as bool? ?? false;
    final jsonOutput = parsed['json'] as bool? ?? false;

    final report = await DoctorService.run(
      projectPath: projectPath,
      envFileName: envFile,
      checkConnections: checkConnections,
      tcpProbe: _tcpProbe,
      dartVersionOverride: _dartVersionOverride,
    );

    if (jsonOutput) {
      final encoded = const JsonEncoder.withIndent(
        '  ',
      ).convert(report.toJson());
      (_outputWriter ?? stdout.writeln)(encoded);
    } else {
      _logHumanReadable(report);
    }

    if (!report.isHealthy || (strict && report.hasWarnings)) {
      fail(
        'Doctor detected ${report.failCount} failure(s) '
        'and ${report.warnCount} warning(s).',
      );
      return;
    }

    succeed();
  }

  void _logHumanReadable(DoctorReport report) {
    logger.info(
      '🩺 Khadem Doctor (Khadem ${report.khademVersion}, Dart ${report.dartVersion})',
    );
    logger.info('📁 Project: ${report.projectPath}');

    for (final check in report.checks) {
      final icon = switch (check.status) {
        DoctorCheckStatus.pass => '✅',
        DoctorCheckStatus.warn => '⚠️',
        DoctorCheckStatus.fail => '❌',
        DoctorCheckStatus.skipped => '⏭️',
      };

      final line = '$icon [${check.category}] ${check.title}: ${check.summary}';
      switch (check.status) {
        case DoctorCheckStatus.fail:
          logger.error(line);
        case DoctorCheckStatus.warn:
          logger.warning(line);
        case DoctorCheckStatus.pass:
        case DoctorCheckStatus.skipped:
          logger.info(line);
      }

      if (check.remediation != null) {
        logger.info('   Fix: ${check.remediation}');
      }
    }

    logger.info(
      'Summary: ${report.passCount} passed, ${report.warnCount} warnings, '
      '${report.failCount} failed, ${report.skippedCount} skipped.',
    );
  }
}
