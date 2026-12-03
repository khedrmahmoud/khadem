import '../../contracts/http/middleware_contract.dart';
import '../../core/observability/correlation_context.dart';
import '../../core/observability/tracing.dart';

/// Creates server-side OpenTelemetry spans for incoming HTTP requests and injects
/// W3C `traceparent` & `X-Request-Id` correlation headers onto responses.
class TracingMiddleware implements Middleware {
  /// Distributed [Tracer] receiving recorded HTTP request spans.
  final Tracer tracer;

  /// Whether to set the `traceparent` header on outgoing HTTP responses.
  final bool exposeTraceParentHeader;

  /// Path prefixes excluded from span recording (e.g. `/health`, `/metrics`).
  final List<String> excludedPrefixes;

  /// Creates a [TracingMiddleware].
  TracingMiddleware({
    required this.tracer,
    this.exposeTraceParentHeader = true,
    this.excludedPrefixes = const <String>[],
  });

  @override
  MiddlewareHandler get handler => (req, res, next) async {
    for (final prefix in excludedPrefixes) {
      if (req.path == prefix || req.path.startsWith('$prefix/')) {
        await next();
        return;
      }
    }

    final incomingTrace = TraceParent.parse(req.header('traceparent'));
    final parentContext = incomingTrace != null
        ? SpanContext(
            traceId: incomingTrace.traceId,
            spanId: incomingTrace.parentId,
            traceFlags: incomingTrace.flags,
          )
        : null;

    final requestId =
        CorrelationContext.current?.requestId ??
        CorrelationContext.sanitizeIncomingId(req.header('X-Request-Id')) ??
        CorrelationContext.generateRequestId();

    req.setAttribute('request_id', requestId);
    res.header('X-Request-Id', requestId);

    await tracer.trace<void>(
      '${req.method} ${req.path}',
      (KhademSpan span) async {
        req.setAttribute('trace_id', span.traceId);
        req.setAttribute('span_id', span.spanId);
        if (exposeTraceParentHeader) {
          res.header('traceparent', span.context.toTraceParent());
        }

        try {
          await next();
          span.setAttribute('http.response.status_code', res.statusCode);
          if (res.statusCode >= 500) {
            span.setStatus(
              SpanStatusCode.error,
              message: 'HTTP ${res.statusCode}',
            );
          } else {
            span.setStatus(SpanStatusCode.ok);
          }
        } catch (error, stackTrace) {
          span.setAttribute('http.response.status_code', 500);
          span.recordException(error, stackTrace);
          rethrow;
        }
      },
      kind: SpanKind.server,
      parent: parentContext,
      requestId: requestId,
      attributes: <String, Object?>{
        'http.request.method': req.method,
        'url.path': req.path,
        if (req.host != null) 'server.address': req.host,
      },
    );
  };

  @override
  String get name => 'Tracing';

  @override
  MiddlewarePriority get priority => MiddlewarePriority.global;
}
