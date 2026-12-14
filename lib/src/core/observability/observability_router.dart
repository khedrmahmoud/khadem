import '../../contracts/http/middleware_contract.dart';
import '../http/request/request.dart';
import '../http/response/response.dart';
import '../openapi/route_openapi_metadata.dart';
import '../routing/router.dart';
import 'health.dart';
import 'metrics.dart';

/// [Router] extensions exposing built-in `/metrics` and `/health` probe endpoints.
extension ObservabilityRouterExtension on Router {
  /// Registers a `GET` endpoint (default `/metrics`) exporting Prometheus `0.0.4` metrics.
  void serveMetrics({
    required MetricsRegistry registry,
    String path = '/metrics',
    List<Middleware> middleware = const [],
    bool excludeFromDocs = true,
  }) {
    get(
      path,
      (Request req, Response res) async {
        res
            .header('Content-Type', MetricsRegistry.prometheusContentType)
            .send(registry.renderPrometheus());
      },
      middleware: middleware,
      openApi: RouteOpenApiMetadata(excludeFromDocs: excludeFromDocs),
    );
  }

  /// Registers Kubernetes-compatible `/health`, `/health/live`, and `/health/ready` endpoints.
  void serveHealth({
    required HealthCheckManager manager,
    String path = '/health',
    String livePath = '/health/live',
    String readyPath = '/health/ready',
    List<Middleware> middleware = const [],
    bool excludeFromDocs = true,
  }) {
    final openApi = RouteOpenApiMetadata(excludeFromDocs: excludeFromDocs);

    get(
      path,
      (Request req, Response res) async {
        final report = await manager.checkAll();
        res.status(report.httpStatusCode).sendJson(report.toJson());
      },
      middleware: middleware,
      openApi: openApi,
    );

    get(
      livePath,
      (Request req, Response res) async {
        final report = await manager.checkLiveness();
        res.status(report.httpStatusCode).sendJson(report.toJson());
      },
      middleware: middleware,
      openApi: openApi,
    );

    get(
      readyPath,
      (Request req, Response res) async {
        final report = await manager.checkReadiness();
        res.status(report.httpStatusCode).sendJson(report.toJson());
      },
      middleware: middleware,
      openApi: openApi,
    );
  }
}
