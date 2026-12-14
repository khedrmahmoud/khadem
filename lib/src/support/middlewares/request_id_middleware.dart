import '../../contracts/http/middleware_contract.dart';
import '../../core/observability/correlation_context.dart';

/// Propagates or generates sanitized `X-Request-Id` correlation headers across requests.
///
/// Stores the resolved request ID on both outgoing HTTP headers and the current
/// Zone's [CorrelationContext] so structured logs automatically correlate all
/// records emitted while serving a request.
class RequestIdMiddleware implements Middleware {
  /// Request/response header name used for correlation IDs.
  final String headerName;

  /// Whether to trust safe incoming client request IDs (`true`) or always generate a fresh ID (`false`).
  final bool trustIncomingHeader;

  /// Creates a [RequestIdMiddleware].
  RequestIdMiddleware({
    this.headerName = 'X-Request-Id',
    this.trustIncomingHeader = true,
  });

  @override
  MiddlewareHandler get handler => (req, res, next) async {
    final incoming = trustIncomingHeader
        ? CorrelationContext.sanitizeIncomingId(req.header(headerName))
        : null;
    final requestId = incoming ?? CorrelationContext.generateRequestId();

    req.setAttribute('request_id', requestId);
    res.header(headerName, requestId);

    final existing = CorrelationContext.current;
    final context = existing != null
        ? existing.copyWith(requestId: requestId)
        : CorrelationContext(requestId: requestId);

    await CorrelationContext.runWith(context, () => next());
  };

  @override
  String get name => 'RequestId';

  @override
  MiddlewarePriority get priority => MiddlewarePriority.global;
}
