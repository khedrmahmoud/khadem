import 'dart:async';
import 'dart:math';

/// Holds per-execution request and distributed trace correlation identifiers.
///
/// Propagated automatically across async boundaries via Dart [Zone] values so
/// structured logs, database queries, queue jobs, and outgoing HTTP calls share
/// the same `requestId`, `traceId`, and `spanId`.
class CorrelationContext {
  static const Symbol _zoneKey = #khademCorrelationContext;
  static final Random _random = Random.secure();
  static final RegExp _safeIdPattern = RegExp(r'^[A-Za-z0-9._:-]{1,128}$');

  /// Request correlation identifier (`X-Request-Id`).
  final String requestId;

  /// 32-hex W3C Trace Context identifier, if tracing is active.
  final String? traceId;

  /// 16-hex W3C Trace Context active span identifier.
  final String? spanId;

  /// 16-hex parent span identifier, if any.
  final String? parentSpanId;

  /// Creates a [CorrelationContext].
  const CorrelationContext({
    required this.requestId,
    this.traceId,
    this.spanId,
    this.parentSpanId,
  });

  /// Returns the active [CorrelationContext] for the current [Zone], if any.
  static CorrelationContext? get current =>
      Zone.current[_zoneKey] as CorrelationContext?;

  /// Runs synchronous or asynchronous [body] inside a Zone bound to [context].
  static T runWith<T>(CorrelationContext context, T Function() body) {
    return runZoned(body, zoneValues: <Object, Object?>{_zoneKey: context});
  }

  /// Returns a copy of this context with selected overrides.
  CorrelationContext copyWith({
    String? requestId,
    String? traceId,
    String? spanId,
    String? parentSpanId,
  }) {
    return CorrelationContext(
      requestId: requestId ?? this.requestId,
      traceId: traceId ?? this.traceId,
      spanId: spanId ?? this.spanId,
      parentSpanId: parentSpanId ?? this.parentSpanId,
    );
  }

  /// Returns structured correlation fields suitable for JSON log enrichment.
  Map<String, String> toLogFields() {
    return <String, String>{
      'request_id': requestId,
      if (traceId != null) 'trace_id': traceId!,
      if (spanId != null) 'span_id': spanId!,
    };
  }

  /// Validates and trims an incoming correlation header value.
  ///
  /// Returns `null` if [raw] is null, empty, contains illegal/CR/LF characters,
  /// or exceeds 128 characters.
  static String? sanitizeIncomingId(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty || !_safeIdPattern.hasMatch(trimmed)) {
      return null;
    }
    return trimmed;
  }

  /// Generates a cryptographically random 32-character hex request ID.
  static String generateRequestId() => _randomHex(16);

  /// Generates a cryptographically random 32-character W3C trace ID (16 bytes).
  static String generateTraceId() => _randomHex(16);

  /// Generates a cryptographically random 16-character W3C span ID (8 bytes).
  static String generateSpanId() => _randomHex(8);

  static String _randomHex(int byteLength) {
    final buffer = StringBuffer();
    for (var i = 0; i < byteLength; i++) {
      buffer.write(_random.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }
}
