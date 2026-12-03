import 'dart:async';

import '../../../support/exceptions/database_exception.dart';
import '../../../support/facades/log.dart';

/// Behavior when an N+1 query pattern is detected.
enum NPlusOneMode {
  /// N+1 detection is disabled.
  off,

  /// Log a warning and record the violation without throwing.
  warn,

  /// Throw [NPlusOneQueryException] immediately on detection.
  throwError,
}

/// Exception thrown when [NPlusOneDetector] is configured in [NPlusOneMode.throwError].
class NPlusOneQueryException extends DatabaseException {
  /// Details about the detected N+1 query pattern.
  final NPlusOneViolation violation;

  /// Creates an [NPlusOneQueryException].
  NPlusOneQueryException(this.violation)
    : super(
        violation.suggestion,
        sql: violation.exampleSql,
        details: {
          'table': violation.table,
          'count': violation.count,
          'signature': violation.signature,
        },
      );

  @override
  String get title => 'N+1 Query Detected';

  @override
  String get type => 'n_plus_one_detected';
}

/// Represents a detected repeated query pattern suggestive of an N+1 loop.
class NPlusOneViolation {
  /// Normalized SQL structural signature.
  final String signature;

  /// Target database table name.
  final String table;

  /// Number of times this structural pattern was executed in the scope.
  final int count;

  /// First raw SQL query recorded for this signature.
  final String exampleSql;

  /// Actionable recommendation to fix the N+1 query.
  final String suggestion;

  /// UTC timestamp when the violation was first triggered.
  final DateTime detectedAt;

  /// Creates an [NPlusOneViolation].
  NPlusOneViolation({
    required this.signature,
    required this.table,
    required this.count,
    required this.exampleSql,
    required this.suggestion,
    DateTime? detectedAt,
  }) : detectedAt = detectedAt ?? DateTime.now().toUtc();
}

/// Summary produced by [NPlusOneDetector.detect].
class NPlusOneReport {
  /// Total queries recorded during the inspected block.
  final int totalQueries;

  /// Detected N+1 violations.
  final List<NPlusOneViolation> violations;

  /// Creates an [NPlusOneReport].
  const NPlusOneReport({required this.totalQueries, required this.violations});

  /// Whether any N+1 query pattern was detected.
  bool get hasViolations => violations.isNotEmpty;
}

class _NPlusOneScopeState {
  final NPlusOneMode mode;
  final int threshold;
  final void Function(NPlusOneViolation violation)? onViolation;
  final Map<String, int> counts = {};
  final Map<String, NPlusOneViolation> violations = {};
  int totalQueries = 0;

  _NPlusOneScopeState({
    required this.mode,
    required this.threshold,
    this.onViolation,
  });
}

/// Runtime N+1 query detector for development and test diagnostics.
///
/// Tracks repeated structural `SELECT` patterns inside an active scope
/// ([runScoped] or [detect]) or globally when enabled via [configure]. Eager
/// loading batches run inside [suppressEager] so intentional batch queries do
/// not produce false positives.
class NPlusOneDetector {
  NPlusOneDetector._();

  static const Object _scopeZoneKey = #khadem_n_plus_one_scope;
  static const Object _suppressZoneKey = #khadem_n_plus_one_suppressed;

  static NPlusOneMode _globalMode = NPlusOneMode.off;
  static int _globalThreshold = 3;
  static _NPlusOneScopeState _globalScope = _NPlusOneScopeState(
    mode: NPlusOneMode.off,
    threshold: 3,
  );

  /// Current global detection mode.
  static NPlusOneMode get mode => _currentScope?.mode ?? _globalMode;

  /// Current repetition threshold before flagging a pattern.
  static int get threshold => _currentScope?.threshold ?? _globalThreshold;

  static _NPlusOneScopeState? get _currentScope =>
      Zone.current[_scopeZoneKey] as _NPlusOneScopeState?;

  static bool get _isSuppressed => Zone.current[_suppressZoneKey] == true;

  /// Configures global N+1 detection defaults.
  static void configure({
    NPlusOneMode mode = NPlusOneMode.warn,
    int threshold = 3,
    void Function(NPlusOneViolation violation)? onViolation,
  }) {
    if (threshold < 2) {
      throw ArgumentError.value(
        threshold,
        'threshold',
        'Threshold must be at least 2.',
      );
    }
    _globalMode = mode;
    _globalThreshold = threshold;
    _globalScope = _NPlusOneScopeState(
      mode: mode,
      threshold: threshold,
      onViolation: onViolation,
    );
  }

  /// Resets global counters and disables global detection.
  static void reset() {
    _globalMode = NPlusOneMode.off;
    _globalThreshold = 3;
    _globalScope = _NPlusOneScopeState(mode: NPlusOneMode.off, threshold: 3);
  }

  /// Runs [action] inside an isolated zone-scoped N+1 detector.
  static Future<T> runScoped<T>(
    Future<T> Function() action, {
    NPlusOneMode mode = NPlusOneMode.warn,
    int threshold = 3,
    void Function(NPlusOneViolation violation)? onViolation,
  }) async {
    if (threshold < 2) {
      throw ArgumentError.value(
        threshold,
        'threshold',
        'Threshold must be at least 2.',
      );
    }
    final state = _NPlusOneScopeState(
      mode: mode,
      threshold: threshold,
      onViolation: onViolation,
    );
    return runZoned(action, zoneValues: {_scopeZoneKey: state});
  }

  /// Executes [action] and returns an [NPlusOneReport] summarizing any repeated
  /// query patterns detected inside that execution block.
  static Future<NPlusOneReport> detect(
    Future<void> Function() action, {
    NPlusOneMode mode = NPlusOneMode.warn,
    int threshold = 3,
    void Function(NPlusOneViolation violation)? onViolation,
  }) async {
    if (threshold < 2) {
      throw ArgumentError.value(
        threshold,
        'threshold',
        'Threshold must be at least 2.',
      );
    }
    final state = _NPlusOneScopeState(
      mode: mode,
      threshold: threshold,
      onViolation: onViolation,
    );
    await runZoned(action, zoneValues: {_scopeZoneKey: state});
    return NPlusOneReport(
      totalQueries: state.totalQueries,
      violations: state.violations.values.toList(growable: false),
    );
  }

  /// Runs [action] with N+1 recording suppressed (e.g., inside batch eager loading).
  static Future<T> suppressEager<T>(Future<T> Function() action) {
    if (_isSuppressed) {
      return action();
    }
    return runZoned(action, zoneValues: {_suppressZoneKey: true});
  }

  /// Records a query execution on [table] with raw [sql] if detection is enabled.
  static void recordQuery(String table, String sql) {
    if (_isSuppressed) return;

    final scope =
        _currentScope ??
        (_globalMode == NPlusOneMode.off ? null : _globalScope);
    if (scope == null || scope.mode == NPlusOneMode.off) {
      return;
    }

    final normalized = normalizeSql(sql);
    if (!normalized.startsWith('SELECT ')) {
      return;
    }

    scope.totalQueries++;
    final signature = '$table::$normalized';
    final nextCount = (scope.counts[signature] ?? 0) + 1;
    scope.counts[signature] = nextCount;

    if (nextCount < scope.threshold) {
      return;
    }

    final existing = scope.violations[signature];
    final violation = NPlusOneViolation(
      signature: signature,
      table: table,
      count: nextCount,
      exampleSql: existing?.exampleSql ?? sql,
      suggestion:
          'Potential N+1 query detected on table "$table" ($nextCount identical query patterns: "$normalized"). '
          'Consider eager loading via .withRelations([...]) or .withCount([...]).',
      detectedAt: existing?.detectedAt,
    );
    scope.violations[signature] = violation;

    if (existing == null) {
      scope.onViolation?.call(violation);
      if (scope.mode == NPlusOneMode.warn) {
        _safeWarn(violation.suggestion);
      }
    }

    if (scope.mode == NPlusOneMode.throwError) {
      throw NPlusOneQueryException(violation);
    }
  }

  /// Normalizes a SQL statement into a structural fingerprint.
  static String normalizeSql(String sql) {
    var normalized = sql.replaceAll(RegExp(r'\s+'), ' ').trim().toUpperCase();
    // Collapse quoted string literals into ?
    normalized = normalized.replaceAll(RegExp(r"'[^']*'"), '?');
    // Collapse numeric literals after operators/spaces into ?
    normalized = normalized.replaceAll(RegExp(r'\b\d+\b'), '?');
    // Collapse variable-length IN (?, ?, ...) clauses into IN (?...)
    normalized = normalized.replaceAll(
      RegExp(r'IN\s*\(\s*\?(?:\s*,\s*\?)*\s*\)'),
      'IN (?...)',
    );
    return normalized;
  }

  static void _safeWarn(String message) {
    try {
      Log.warning(message);
    } catch (_) {
      // Logger may not be initialized in standalone unit tests.
    }
  }
}
