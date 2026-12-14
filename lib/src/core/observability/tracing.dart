import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'correlation_context.dart';

/// W3C Trace Context (`traceparent`) header representation.
class TraceParent {
  static final RegExp _pattern = RegExp(
    r'^([0-9a-f]{2})-([0-9a-f]{32})-([0-9a-f]{16})-([0-9a-f]{2})$',
  );

  /// 32-hex trace identifier.
  final String traceId;

  /// 16-hex parent span identifier.
  final String parentId;

  /// 2-hex trace flags (e.g. `01` sampled).
  final String flags;

  /// Creates a [TraceParent].
  const TraceParent({
    required this.traceId,
    required this.parentId,
    this.flags = '01',
  });

  /// Parses an incoming `traceparent` header; returns `null` if invalid or all-zero IDs.
  static TraceParent? parse(String? header) {
    if (header == null) return null;
    final match = _pattern.firstMatch(header.trim().toLowerCase());
    if (match == null) return null;

    final version = match.group(1)!;
    final traceId = match.group(2)!;
    final parentId = match.group(3)!;
    final flags = match.group(4)!;

    if (version == 'ff') return null;
    if (traceId == '00000000000000000000000000000000') return null;
    if (parentId == '0000000000000000') return null;

    return TraceParent(traceId: traceId, parentId: parentId, flags: flags);
  }

  /// Formats this trace context into a W3C `traceparent` header value.
  String format() => '00-$traceId-$parentId-$flags';
}

/// Immutable trace & span identity passed across span boundaries.
class SpanContext {
  /// 32-hex trace identifier.
  final String traceId;

  /// 16-hex span identifier.
  final String spanId;

  /// 2-hex trace flags (`01` when sampled).
  final String traceFlags;

  /// Creates a [SpanContext].
  const SpanContext({
    required this.traceId,
    required this.spanId,
    this.traceFlags = '01',
  });

  /// Formats this context as a W3C `traceparent` header string.
  String toTraceParent() => '00-$traceId-$spanId-$traceFlags';
}

/// OpenTelemetry span kind matching OTLP `Span.SpanKind` enum ordinals.
enum SpanKind {
  /// Internal operation within an application.
  internal(1),

  /// Server-side handler for an incoming RPC/HTTP request.
  server(2),

  /// Client-side outgoing RPC/HTTP call.
  client(3),

  /// Message queue producer.
  producer(4),

  /// Message queue consumer.
  consumer(5);

  /// OTLP numeric enum code.
  final int otlpCode;

  const SpanKind(this.otlpCode);
}

/// OpenTelemetry span status matching OTLP `Status.StatusCode` enum ordinals.
enum SpanStatusCode {
  /// Default unset status.
  unset(0),

  /// Operation completed successfully.
  ok(1),

  /// Operation failed with an error.
  error(2);

  /// OTLP numeric enum code.
  final int otlpCode;

  const SpanStatusCode(this.otlpCode);
}

/// Recorded span event (timestamped annotation or exception log).
class SpanEvent {
  /// Event name (e.g. `exception`).
  final String name;

  /// Event timestamp in UTC.
  final DateTime timestamp;

  /// Structured event attributes.
  final Map<String, Object?> attributes;

  /// Creates a [SpanEvent].
  const SpanEvent({
    required this.name,
    required this.timestamp,
    this.attributes = const {},
  });

  /// Serializes this event into OTLP JSON format.
  Map<String, Object?> toOtlpJson() {
    return <String, Object?>{
      'name': name,
      'timeUnixNano': _toUnixNanosString(timestamp),
      if (attributes.isNotEmpty) 'attributes': _encodeAttributes(attributes),
    };
  }
}

/// Immutable completed OpenTelemetry span record ready for export.
class SpanData {
  /// Trace identifier.
  final String traceId;

  /// Span identifier.
  final String spanId;

  /// Optional parent span identifier.
  final String? parentSpanId;

  /// Span operation name.
  final String name;

  /// Span kind.
  final SpanKind kind;

  /// Span start timestamp in UTC.
  final DateTime startTime;

  /// Span end timestamp in UTC.
  final DateTime endTime;

  /// Span status code.
  final SpanStatusCode status;

  /// Optional human-readable error or status description.
  final String? statusMessage;

  /// Key-value span attributes.
  final Map<String, Object?> attributes;

  /// Recorded span events.
  final List<SpanEvent> events;

  /// Creates an immutable [SpanData] record.
  const SpanData({
    required this.traceId,
    required this.spanId,
    required this.parentSpanId,
    required this.name,
    required this.kind,
    required this.startTime,
    required this.endTime,
    required this.status,
    required this.statusMessage,
    required this.attributes,
    required this.events,
  });

  /// Elapsed duration between [startTime] and [endTime].
  Duration get duration => endTime.difference(startTime);

  /// Serializes this span into an OTLP JSON `Span` object.
  Map<String, Object?> toOtlpJson() {
    return <String, Object?>{
      'traceId': traceId,
      'spanId': spanId,
      if (parentSpanId != null) 'parentSpanId': parentSpanId,
      'name': name,
      'kind': kind.otlpCode,
      'startTimeUnixNano': _toUnixNanosString(startTime),
      'endTimeUnixNano': _toUnixNanosString(endTime),
      if (attributes.isNotEmpty) 'attributes': _encodeAttributes(attributes),
      if (events.isNotEmpty)
        'events': events.map((event) => event.toOtlpJson()).toList(),
      'status': <String, Object?>{
        'code': status.otlpCode,
        if (statusMessage != null) 'message': statusMessage,
      },
    };
  }
}

/// Active mutable trace span handle.
class KhademSpan {
  final String traceId;
  final String spanId;
  final String? parentSpanId;
  final String name;
  final SpanKind kind;
  final DateTime startTime;
  final void Function(SpanData data)? _onEnd;

  final Map<String, Object?> _attributes = <String, Object?>{};
  final List<SpanEvent> _events = <SpanEvent>[];
  SpanStatusCode _status = SpanStatusCode.unset;
  String? _statusMessage;
  DateTime? _endTime;

  /// Creates a [KhademSpan].
  KhademSpan({
    required this.traceId,
    required this.spanId,
    required this.name,
    this.parentSpanId,
    this.kind = SpanKind.internal,
    Map<String, Object?> initialAttributes = const {},
    void Function(SpanData data)? onEnd,
  }) : startTime = DateTime.now().toUtc(),
       _onEnd = onEnd {
    _attributes.addAll(initialAttributes);
  }

  /// Immutable [SpanContext] for propagating this span downstream.
  SpanContext get context => SpanContext(traceId: traceId, spanId: spanId);

  /// Whether [end] has already been called.
  bool get isEnded => _endTime != null;

  /// Current span attributes snapshot.
  Map<String, Object?> get attributes => Map.unmodifiable(_attributes);

  /// Sets a single span attribute.
  void setAttribute(String key, Object? value) {
    if (isEnded) return;
    _attributes[key] = value;
  }

  /// Sets multiple span attributes at once.
  void setAttributes(Map<String, Object?> values) {
    if (isEnded) return;
    _attributes.addAll(values);
  }

  /// Records a named event on this span.
  void addEvent(
    String eventName, {
    Map<String, Object?> attributes = const {},
  }) {
    if (isEnded) return;
    _events.add(
      SpanEvent(
        name: eventName,
        timestamp: DateTime.now().toUtc(),
        attributes: Map<String, Object?>.from(attributes),
      ),
    );
  }

  /// Records an exception event and marks span status as [SpanStatusCode.error].
  void recordException(Object error, [StackTrace? stackTrace]) {
    if (isEnded) return;
    setStatus(SpanStatusCode.error, message: error.toString());
    addEvent(
      'exception',
      attributes: <String, Object?>{
        'exception.type': error.runtimeType.toString(),
        'exception.message': error.toString(),
        if (stackTrace != null) 'exception.stacktrace': stackTrace.toString(),
      },
    );
  }

  /// Updates the span completion status.
  void setStatus(SpanStatusCode status, {String? message}) {
    if (isEnded) return;
    _status = status;
    _statusMessage = message;
  }

  /// Ends the span and emits [SpanData] to its exporter callback.
  SpanData end({DateTime? endTime}) {
    if (_endTime != null) {
      return _toData();
    }
    _endTime = (endTime ?? DateTime.now()).toUtc();
    final data = _toData();
    _onEnd?.call(data);
    return data;
  }

  SpanData _toData() {
    return SpanData(
      traceId: traceId,
      spanId: spanId,
      parentSpanId: parentSpanId,
      name: name,
      kind: kind,
      startTime: startTime,
      endTime: _endTime ?? DateTime.now().toUtc(),
      status: _status,
      statusMessage: _statusMessage,
      attributes: Map<String, Object?>.unmodifiable(_attributes),
      events: List<SpanEvent>.unmodifiable(_events),
    );
  }
}

/// Sink interface for exporting completed OpenTelemetry spans.
abstract interface class SpanExporter {
  /// Exports a batch of completed [spans].
  Future<void> export(List<SpanData> spans);

  /// Flushes pending exports and releases underlying resources.
  Future<void> shutdown();
}

/// In-memory [SpanExporter] primarily used in unit and integration tests.
class InMemorySpanExporter implements SpanExporter {
  final List<SpanData> _spans = <SpanData>[];

  /// Unmodifiable view of all exported spans in completion order.
  List<SpanData> get spans => List<SpanData>.unmodifiable(_spans);

  /// Clears all captured spans.
  void clear() => _spans.clear();

  @override
  Future<void> export(List<SpanData> spans) async {
    _spans.addAll(spans);
  }

  @override
  Future<void> shutdown() async {}
}

/// Exports spans to an OpenTelemetry Collector via OTLP/HTTP JSON (`POST /v1/traces`).
class OtlpHttpSpanExporter implements SpanExporter {
  /// Collector trace endpoint URI (e.g. `http://localhost:4318/v1/traces`).
  final Uri endpoint;

  /// Service name emitted in `resource.attributes["service.name"]`.
  final String serviceName;

  /// Service version emitted in `resource.attributes["service.version"]`.
  final String? serviceVersion;

  /// Optional extra HTTP headers (e.g. `Authorization` or `x-otlp-token`).
  final Map<String, String> headers;

  /// Request timeout per export batch.
  final Duration timeout;

  /// Optional error callback invoked if an OTLP upload fails.
  final void Function(Object error, StackTrace stackTrace)? onError;

  final HttpClient _client;
  final bool _ownsClient;

  /// Creates an [OtlpHttpSpanExporter].
  OtlpHttpSpanExporter({
    required this.endpoint,
    this.serviceName = 'khadem-app',
    this.serviceVersion,
    this.headers = const {},
    this.timeout = const Duration(seconds: 5),
    this.onError,
    HttpClient? httpClient,
  }) : _client = httpClient ?? HttpClient(),
       _ownsClient = httpClient == null;

  /// Encodes a batch of [spans] into an OTLP `ExportTraceServiceRequest` map.
  Map<String, Object?> buildPayload(List<SpanData> spans) {
    return <String, Object?>{
      'resourceSpans': <Map<String, Object?>>[
        <String, Object?>{
          'resource': <String, Object?>{
            'attributes': _encodeAttributes(<String, Object?>{
              'service.name': serviceName,
              if (serviceVersion != null) 'service.version': serviceVersion,
            }),
          },
          'scopeSpans': <Map<String, Object?>>[
            <String, Object?>{
              'scope': const <String, Object?>{'name': 'khadem.observability'},
              'spans': spans.map((s) => s.toOtlpJson()).toList(),
            },
          ],
        },
      ],
    };
  }

  @override
  Future<void> export(List<SpanData> spans) async {
    if (spans.isEmpty) return;

    try {
      final request = await _client.postUrl(endpoint).timeout(timeout);
      request.headers.contentType = ContentType.json;
      headers.forEach(request.headers.set);
      request.write(jsonEncode(buildPayload(spans)));
      final response = await request.close().timeout(timeout);
      await response.drain<void>();
      if (response.statusCode >= 400) {
        onError?.call(
          HttpException(
            'OTLP collector returned HTTP ${response.statusCode}',
            uri: endpoint,
          ),
          StackTrace.current,
        );
      }
    } catch (e, stack) {
      onError?.call(e, stack);
    }
  }

  @override
  Future<void> shutdown() async {
    if (_ownsClient) {
      _client.close();
    }
  }
}

/// Distributed tracer orchestrating active spans and Zone context propagation.
class Tracer {
  /// Default instrumentation scope name.
  final String instrumentationName;

  /// Exporter receiving ended spans.
  final SpanExporter exporter;

  final List<Future<void>> _pendingExports = <Future<void>>[];

  /// Creates a [Tracer] writing completed spans to [exporter].
  Tracer({required this.exporter, this.instrumentationName = 'khadem'});

  /// Starts a new [KhademSpan], inheriting trace/parent from [parent] or active [CorrelationContext].
  KhademSpan startSpan(
    String name, {
    SpanKind kind = SpanKind.internal,
    SpanContext? parent,
    Map<String, Object?> attributes = const {},
  }) {
    final activeCorrelation = CorrelationContext.current;
    final traceId =
        parent?.traceId ??
        activeCorrelation?.traceId ??
        CorrelationContext.generateTraceId();
    final parentSpanId = parent?.spanId ?? activeCorrelation?.spanId;
    final spanId = CorrelationContext.generateSpanId();

    return KhademSpan(
      traceId: traceId,
      spanId: spanId,
      parentSpanId: parentSpanId,
      name: name,
      kind: kind,
      initialAttributes: attributes,
      onEnd: _handleSpanEnd,
    );
  }

  /// Executes [body] within a forked [Zone] carrying the span's [CorrelationContext].
  Future<T> trace<T>(
    String name,
    Future<T> Function(KhademSpan span) body, {
    SpanKind kind = SpanKind.internal,
    SpanContext? parent,
    Map<String, Object?> attributes = const {},
    String? requestId,
  }) async {
    final span = startSpan(
      name,
      kind: kind,
      parent: parent,
      attributes: attributes,
    );

    final existing = CorrelationContext.current;
    final resolvedRequestId =
        requestId ??
        existing?.requestId ??
        CorrelationContext.generateRequestId();

    final childCorrelation = CorrelationContext(
      requestId: resolvedRequestId,
      traceId: span.traceId,
      spanId: span.spanId,
      parentSpanId: span.parentSpanId,
    );

    try {
      final result = await CorrelationContext.runWith(
        childCorrelation,
        () => body(span),
      );
      if (!span.isEnded && span._status == SpanStatusCode.unset) {
        span.setStatus(SpanStatusCode.ok);
      }
      return result;
    } catch (error, stackTrace) {
      span.recordException(error, stackTrace);
      rethrow;
    } finally {
      if (!span.isEnded) {
        span.end();
      }
    }
  }

  /// Convenience helper for tracing database queries with OpenTelemetry DB attributes.
  Future<T> traceDatabaseQuery<T>(
    String operation,
    String target,
    Future<T> Function(KhademSpan span) body, {
    String dbSystem = 'sql',
  }) {
    return trace<T>(
      'DB $operation $target',
      body,
      kind: SpanKind.client,
      attributes: <String, Object?>{
        'db.system': dbSystem,
        'db.operation.name': operation,
        'db.collection.name': target,
      },
    );
  }

  /// Convenience helper for tracing queue job processing.
  Future<T> traceQueueJob<T>(
    String jobName,
    String queueName,
    Future<T> Function(KhademSpan span) body,
  ) {
    return trace<T>(
      'queue $queueName process',
      body,
      kind: SpanKind.consumer,
      attributes: <String, Object?>{
        'messaging.system': 'khadem_queue',
        'messaging.destination.name': queueName,
        'messaging.operation.name': 'process',
        'khadem.job.name': jobName,
      },
    );
  }

  /// Convenience helper for tracing outgoing HTTP client calls.
  Future<T> traceOutgoingHttp<T>(
    String method,
    Uri url,
    Future<T> Function(KhademSpan span, Map<String, String> propagatedHeaders)
    body,
  ) {
    return trace<T>(
      'HTTP ${method.toUpperCase()}',
      (KhademSpan span) {
        final propagated = injectTraceHeaders(<String, String>{});
        return body(span, propagated);
      },
      kind: SpanKind.client,
      attributes: <String, Object?>{
        'http.request.method': method.toUpperCase(),
        'url.full': url.toString(),
        'server.address': url.host,
      },
    );
  }

  /// Injects active W3C `traceparent` and `X-Request-Id` headers into [headers].
  static Map<String, String> injectTraceHeaders(Map<String, String> headers) {
    final result = Map<String, String>.from(headers);
    final correlation = CorrelationContext.current;
    if (correlation != null) {
      result['X-Request-Id'] = correlation.requestId;
      if (correlation.traceId != null && correlation.spanId != null) {
        result['traceparent'] =
            '00-${correlation.traceId}-${correlation.spanId}-01';
      }
    }
    return result;
  }

  /// Waits for all in-flight asynchronous span exports to complete.
  Future<void> flush() async {
    final pending = List<Future<void>>.from(_pendingExports);
    await Future.wait(pending);
  }

  /// Flushes pending exports and shuts down the underlying [exporter].
  Future<void> shutdown() async {
    await flush();
    await exporter.shutdown();
  }

  void _handleSpanEnd(SpanData data) {
    final exportFuture = exporter.export(<SpanData>[data]);
    _pendingExports.add(exportFuture);
    exportFuture.whenComplete(() => _pendingExports.remove(exportFuture));
  }
}

String _toUnixNanosString(DateTime dt) =>
    (dt.toUtc().microsecondsSinceEpoch * 1000).toString();

List<Map<String, Object?>> _encodeAttributes(Map<String, Object?> attributes) {
  final list = <Map<String, Object?>>[];
  for (final entry in attributes.entries) {
    final value = entry.value;
    if (value == null) continue;
    final Map<String, Object?> encodedValue;
    if (value is bool) {
      encodedValue = <String, Object?>{'boolValue': value};
    } else if (value is int) {
      encodedValue = <String, Object?>{'intValue': value.toString()};
    } else if (value is double) {
      encodedValue = <String, Object?>{'doubleValue': value};
    } else {
      encodedValue = <String, Object?>{'stringValue': value.toString()};
    }
    list.add(<String, Object?>{'key': entry.key, 'value': encodedValue});
  }
  return list;
}
