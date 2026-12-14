import '../../contracts/http/middleware_contract.dart';
import '../../core/observability/metrics.dart';

/// Records Prometheus HTTP throughput, latency histograms, and in-flight gauges.
class MetricsMiddleware implements Middleware {
  /// Target [MetricsRegistry] updated for each HTTP request.
  final MetricsRegistry registry;

  /// Exact paths excluded from HTTP metric instrumentation (defaults to `/metrics`).
  final Set<String> excludedPaths;

  /// Creates a [MetricsMiddleware].
  MetricsMiddleware({
    required this.registry,
    this.excludedPaths = const <String>{'/metrics'},
  });

  @override
  MiddlewareHandler get handler => (req, res, next) async {
    if (excludedPaths.contains(req.path)) {
      await next();
      return;
    }

    final inFlight = registry.gauge(
      'http_requests_in_flight',
      help: 'Current number of in-flight HTTP requests',
    );
    final counter = registry.counter(
      'http_requests_total',
      help: 'Total HTTP requests processed',
    );
    final duration = registry.histogram(
      'http_request_duration_seconds',
      help: 'HTTP request latency distribution in seconds',
    );

    final stopwatch = Stopwatch()..start();
    inFlight.inc();
    var status = '500';
    try {
      await next();
      status = res.statusCode.toString();
    } finally {
      inFlight.dec();
      stopwatch.stop();
      final elapsedSeconds = stopwatch.elapsedMicroseconds / 1000000.0;
      counter.inc(1, <String, String>{
        'method': req.method,
        'path': req.path,
        'status': status,
      });
      duration.observe(elapsedSeconds, <String, String>{
        'method': req.method,
        'path': req.path,
      });
    }
  };

  @override
  String get name => 'Metrics';

  @override
  MiddlewarePriority get priority => MiddlewarePriority.global;
}
