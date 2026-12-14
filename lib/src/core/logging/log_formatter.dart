import 'dart:convert';

import 'package:khadem/contracts.dart' show LogLevel;

import '../observability/correlation_context.dart';

/// Interface for log message formatters.
/// Responsible for formatting log entries into strings.
abstract class LogFormatter {
  /// Formats a log entry into a string.
  String format(
    LogLevel level,
    String message, {
    Map<String, dynamic>? context,
    StackTrace? stackTrace,
    DateTime? timestamp,
  });
}

/// JSON formatter for structured logging.
///
/// Automatically enriches log entries with active [CorrelationContext] fields
/// (`request_id`, `trace_id`, `span_id`) when running inside a request or trace
/// zone, and encodes safely via [jsonEncode].
class JsonLogFormatter implements LogFormatter {
  /// Whether to inject active [CorrelationContext] identifiers automatically.
  final bool includeCorrelation;

  /// Creates a [JsonLogFormatter].
  const JsonLogFormatter({this.includeCorrelation = true});

  @override
  String format(
    LogLevel level,
    String message, {
    Map<String, dynamic>? context,
    StackTrace? stackTrace,
    DateTime? timestamp,
  }) {
    final correlation = includeCorrelation ? CorrelationContext.current : null;

    final logEntry = <String, Object?>{
      'timestamp': (timestamp ?? DateTime.now()).toIso8601String(),
      'level': level.name.toUpperCase(),
      'message': message,
      if (correlation != null) ...correlation.toLogFields(),
      if (context != null && context.isNotEmpty) 'context': context,
      if (stackTrace != null) 'stackTrace': stackTrace.toString(),
    };

    return const JsonEncoder(_toEncodable).convert(logEntry);
  }

  static Object? _toEncodable(Object? value) {
    if (value is DateTime) return value.toIso8601String();
    if (value is Uri) return value.toString();
    if (value is Enum) return value.name;
    return value.toString();
  }
}

/// Text formatter for human-readable logging.
class TextLogFormatter implements LogFormatter {
  final bool _includeTimestamp;
  final bool _includeLevel;

  TextLogFormatter({bool includeTimestamp = true, bool includeLevel = true})
    : _includeTimestamp = includeTimestamp,
      _includeLevel = includeLevel;

  @override
  String format(
    LogLevel level,
    String message, {
    Map<String, dynamic>? context,
    StackTrace? stackTrace,
    DateTime? timestamp,
  }) {
    final buffer = StringBuffer();

    if (_includeTimestamp) {
      final time = timestamp ?? DateTime.now();
      buffer.write('[${time.toIso8601String()}] ');
    }

    if (_includeLevel) {
      buffer.write('[${level.name.toUpperCase()}] ');
    }

    buffer.write(message);

    if (context != null && context.isNotEmpty) {
      buffer.write('\nContext: $context');
    }

    if (stackTrace != null) {
      buffer.write('\nStack Trace:\n$stackTrace');
    }

    return buffer.toString();
  }
}
