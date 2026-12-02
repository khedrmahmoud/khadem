import 'dart:io';

import '../../contracts/cli/command.dart';
import '../../support/security/security_audit.dart';

/// CLI command that audits project configuration and environment files for
/// security misconfigurations (`khadem security:audit`).
class SecurityAuditCommand extends KhademCommand {
  @override
  String get name => 'security:audit';

  @override
  String get description =>
      'Audit environment and project configuration for security vulnerabilities.';

  /// Creates a [SecurityAuditCommand].
  SecurityAuditCommand({required super.logger}) {
    argParser
      ..addOption(
        'path',
        abbr: 'p',
        defaultsTo: '.',
        help: 'Project root directory to audit.',
      )
      ..addOption(
        'env-file',
        defaultsTo: '.env',
        help: 'Environment file name to inspect.',
      )
      ..addFlag(
        'strict',
        negatable: false,
        help: 'Fail with a non-zero exit code on high-severity findings too.',
      );
  }

  @override
  Future<void> handle(List<String> args) async {
    final parsed = argResults ?? argParser.parse(args);
    final projectPath = parsed['path'] as String? ?? Directory.current.path;
    final envFile = parsed['env-file'] as String? ?? '.env';
    final strict = parsed['strict'] as bool? ?? false;

    final resolvedPath = projectPath == '.'
        ? Directory.current.path
        : projectPath;

    logger.info('🔐 Running Khadem Security Audit in: $resolvedPath');

    final report = SecurityAuditService.auditDirectory(
      resolvedPath,
      envFileName: envFile,
    );

    if (report.findings.isEmpty) {
      logger.info('✅ No security configuration issues detected.');
      succeed();
      return;
    }

    for (final finding in report.findings) {
      final tag = finding.severity.name.toUpperCase();
      logger.warning('[$tag] (${finding.id}) ${finding.title}');
      logger.info('   Detail: ${finding.description}');
      logger.info('   Fix:    ${finding.remediation}');
    }

    logger.info(
      'Summary: ${report.criticalCount} critical, '
      '${report.highCount} high, ${report.mediumCount} medium.',
    );

    if (!report.isProductionSafe || (strict && report.hasBlockingIssues)) {
      fail('Security audit failed due to blocking configuration issues.');
      return;
    }

    succeed();
  }
}
