import 'dart:io';

import 'package:path/path.dart' as p;

import '../../contracts/env/env_interface.dart';
import '../exceptions/config_exception.dart';

/// Severity level for a security audit finding.
enum SecuritySeverity {
  /// Must be fixed before deploying to production (blocks fail-closed boot).
  critical,

  /// High-risk misconfiguration that should be resolved immediately.
  high,

  /// Moderate security hardening recommendation.
  medium,

  /// Informational note.
  info,
}

/// Represents a single security audit finding.
class SecurityAuditFinding {
  /// Stable machine-readable finding identifier.
  final String id;

  /// Severity classification.
  final SecuritySeverity severity;

  /// Short human-readable summary.
  final String title;

  /// Detailed explanation of the risk.
  final String description;

  /// Actionable remediation guidance.
  final String remediation;

  /// Creates a [SecurityAuditFinding].
  const SecurityAuditFinding({
    required this.id,
    required this.severity,
    required this.title,
    required this.description,
    required this.remediation,
  });
}

/// Aggregated report returned by [SecurityAuditService].
class SecurityAuditReport {
  /// All findings discovered during the audit.
  final List<SecurityAuditFinding> findings;

  /// Creates a [SecurityAuditReport].
  const SecurityAuditReport(this.findings);

  /// Number of [SecuritySeverity.critical] findings.
  int get criticalCount =>
      findings.where((f) => f.severity == SecuritySeverity.critical).length;

  /// Number of [SecuritySeverity.high] findings.
  int get highCount =>
      findings.where((f) => f.severity == SecuritySeverity.high).length;

  /// Number of [SecuritySeverity.medium] findings.
  int get mediumCount =>
      findings.where((f) => f.severity == SecuritySeverity.medium).length;

  /// Returns `true` if there are any critical findings.
  bool get isProductionSafe => criticalCount == 0;

  /// Returns `true` if there are any critical or high-severity findings.
  bool get hasBlockingIssues => criticalCount > 0 || highCount > 0;
}

/// Audits environment variables and project configuration for security
/// misconfigurations and enforces fail-closed production invariants.
class SecurityAuditService {
  SecurityAuditService._();

  static const int minimumJwtSecretLength = 32;

  static const Set<String> _knownWeakSecrets = {
    'secret',
    'changeme',
    'change_me',
    'change_me_to_a_secure_random_secret',
    'jwt_secret_key_here',
    'your_secret_key',
    'password',
    '123456',
    '1234567890',
    'khadem_secret',
  };

  /// Audits an environment key-value map.
  static SecurityAuditReport auditEnvironment(
    Map<String, String> env, {
    bool isGitignoreMissingEnv = false,
  }) {
    final findings = <SecurityAuditFinding>[];
    final appEnv = (env['APP_ENV'] ?? 'production').trim().toLowerCase();
    final isProd = appEnv == 'production';

    final appDebug = (env['APP_DEBUG'] ?? 'false').trim().toLowerCase();
    if (isProd && (appDebug == 'true' || appDebug == '1')) {
      findings.add(
        const SecurityAuditFinding(
          id: 'debug-enabled-in-production',
          severity: SecuritySeverity.critical,
          title: 'APP_DEBUG is enabled in production',
          description:
              'Running with APP_DEBUG=true in production risks exposing stack '
              'traces, internal paths, and environment details.',
          remediation: 'Set APP_DEBUG=false in your production environment.',
        ),
      );
    }

    final jwtSecret = (env['JWT_SECRET'] ?? '').trim();
    if (jwtSecret.isEmpty) {
      findings.add(
        SecurityAuditFinding(
          id: 'missing-jwt-secret',
          severity: isProd ? SecuritySeverity.critical : SecuritySeverity.high,
          title: 'JWT_SECRET is missing or empty',
          description:
              'An empty JWT_SECRET allows attackers to forge authentication '
              'tokens or prevents fail-closed authentication startup.',
          remediation:
              'Generate a cryptographically random 64-character secret for JWT_SECRET.',
        ),
      );
    } else if (_knownWeakSecrets.contains(jwtSecret.toLowerCase()) ||
        jwtSecret.length < minimumJwtSecretLength) {
      findings.add(
        SecurityAuditFinding(
          id: 'weak-jwt-secret',
          severity: isProd ? SecuritySeverity.critical : SecuritySeverity.high,
          title: 'JWT_SECRET is weak or uses a template placeholder',
          description:
              'JWT_SECRET is shorter than $minimumJwtSecretLength characters or '
              'matches a known default/placeholder value.',
          remediation:
              'Replace JWT_SECRET with a high-entropy secret (>= $minimumJwtSecretLength chars).',
        ),
      );
    }

    final appUrl = (env['APP_URL'] ?? '').trim();
    if (isProd && appUrl.startsWith('http://')) {
      findings.add(
        const SecurityAuditFinding(
          id: 'insecure-app-url',
          severity: SecuritySeverity.high,
          title: 'APP_URL uses plaintext HTTP in production',
          description:
              'Production traffic over HTTP exposes credentials, cookies, and '
              'tokens to interception.',
          remediation:
              'Configure APP_URL with https:// behind TLS termination.',
        ),
      );
    }

    if (isGitignoreMissingEnv) {
      findings.add(
        const SecurityAuditFinding(
          id: 'env-not-gitignored',
          severity: SecuritySeverity.high,
          title: '.env is not excluded in .gitignore',
          description:
              'Without .env in .gitignore, secrets may accidentally be committed '
              'to version control.',
          remediation:
              'Add `.env` and `.env.*` (except `!.env.example`) to .gitignore.',
        ),
      );
    }

    final mailDriver = (env['MAIL_DRIVER'] ?? '').trim().toLowerCase();
    if (isProd && mailDriver == 'log') {
      findings.add(
        const SecurityAuditFinding(
          id: 'log-mail-driver-in-production',
          severity: SecuritySeverity.medium,
          title: 'MAIL_DRIVER is set to log in production',
          description:
              'Verification codes or password-reset links written to log files '
              'never reach users and may expose sensitive tokens in logs.',
          remediation: 'Configure an SMTP/API mail driver for production.',
        ),
      );
    }

    final redisHost = (env['REDIS_HOST'] ?? '').trim();
    final redisPassword = (env['REDIS_PASSWORD'] ?? '').trim();
    if (isProd && redisHost.isNotEmpty && redisPassword.isEmpty) {
      findings.add(
        const SecurityAuditFinding(
          id: 'redis-without-password',
          severity: SecuritySeverity.medium,
          title: 'REDIS_PASSWORD is empty in production',
          description:
              'Unauthenticated Redis instances allow unauthorized access to '
              'cached sessions, rate-limit counters, and queued jobs.',
          remediation: 'Configure Redis authentication and set REDIS_PASSWORD.',
        ),
      );
    }

    return SecurityAuditReport(findings);
  }

  /// Audits a project directory on disk by inspecting [envFileName] and `.gitignore`.
  static SecurityAuditReport auditDirectory(
    String projectPath, {
    String envFileName = '.env',
  }) {
    final envFile = File(p.join(projectPath, envFileName));
    final envMap = envFile.existsSync()
        ? parseEnvContent(envFile.readAsStringSync())
        : <String, String>{};

    var missingEnvIgnore = false;
    final gitignoreFile = File(p.join(projectPath, '.gitignore'));
    if (gitignoreFile.existsSync()) {
      final lines = gitignoreFile
          .readAsLinesSync()
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty && !line.startsWith('#'));
      missingEnvIgnore = !lines.any(
        (line) => line == '.env' || line == '/.env' || line == '.env*',
      );
    }

    return auditEnvironment(envMap, isGitignoreMissingEnv: missingEnvIgnore);
  }

  /// Enforces fail-closed production invariants on a booted [EnvInterface].
  ///
  /// Throws [ConfigException] if `APP_ENV` is `'production'` and any
  /// [SecuritySeverity.critical] issue is detected.
  static void assertProductionSafe(EnvInterface env) {
    final appEnv = env
        .getOrDefault('APP_ENV', 'production')
        .trim()
        .toLowerCase();
    if (appEnv != 'production') {
      return;
    }

    final snapshot = <String, String>{
      'APP_ENV': appEnv,
      'APP_DEBUG': env.getOrDefault('APP_DEBUG', 'false'),
      'JWT_SECRET': env.getOrDefault('JWT_SECRET', ''),
      'APP_URL': env.getOrDefault('APP_URL', ''),
      'MAIL_DRIVER': env.getOrDefault('MAIL_DRIVER', ''),
      'REDIS_HOST': env.getOrDefault('REDIS_HOST', ''),
      'REDIS_PASSWORD': env.getOrDefault('REDIS_PASSWORD', ''),
    };

    final report = auditEnvironment(snapshot);
    if (!report.isProductionSafe) {
      final criticalTitles = report.findings
          .where((f) => f.severity == SecuritySeverity.critical)
          .map((f) => '${f.id}: ${f.title}')
          .join('; ');
      throw ConfigException(
        'Production security verification failed: $criticalTitles',
      );
    }
  }

  /// Parses `.env` file contents into a key-value map.
  static Map<String, String> parseEnvContent(String content) {
    final result = <String, String>{};
    for (final rawLine in content.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) {
        continue;
      }

      final eqIndex = line.indexOf('=');
      if (eqIndex <= 0) {
        continue;
      }

      final key = line.substring(0, eqIndex).trim();
      var value = line.substring(eqIndex + 1).trim();

      if ((value.startsWith('"') && value.endsWith('"') && value.length >= 2) ||
          (value.startsWith("'") && value.endsWith("'") && value.length >= 2)) {
        value = value.substring(1, value.length - 1);
      }

      result[key] = value;
    }
    return result;
  }
}
