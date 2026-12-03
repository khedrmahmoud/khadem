import '../../contracts/http/middleware_contract.dart';
import '../openapi/route_openapi_metadata.dart';
import 'routing_registry.dart';

/// Handles route grouping functionality.
class RouteGroupManager {
  final RouteRegistry _registry;

  RouteGroupManager(this._registry);

  /// Groups a set of routes under a prefix, optional middleware, and optional OpenAPI defaults.
  void group({
    required String prefix,
    required void Function(RouteRegistry registry) routes,
    List<Middleware> middleware = const [],
    List<String> tags = const [],
    List<Map<String, List<String>>> security = const [],
  }) {
    final groupRegistry = RouteRegistry();
    routes(groupRegistry);

    final normalizedPrefix = prefix.endsWith('/') && prefix.length > 1
        ? prefix.substring(0, prefix.length - 1)
        : prefix;

    for (final route in groupRegistry.routes) {
      final newPath = '$normalizedPrefix${route.path}';
      final mergedOpenApi = route.openApi != null
          ? route.openApi!.mergeGroup(groupTags: tags, groupSecurity: security)
          : (tags.isNotEmpty || security.isNotEmpty
                ? RouteOpenApiMetadata(tags: tags, security: security)
                : null);

      _registry.register(
        route.method,
        newPath,
        route.handler,
        [...middleware, ...route.middleware],
        name: route.name,
        openApi: mergedOpenApi,
      );
    }
  }
}
