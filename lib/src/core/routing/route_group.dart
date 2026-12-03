import '../../contracts/http/middleware_contract.dart';
import '../openapi/route_openapi_metadata.dart';
import 'router.dart';

/// Route group config object.
///
/// This class is used to group routes together and define them in a closure.
/// It also allows you to define middleware and OpenAPI tags/security for the group.
class RouteGroup {
  /// The prefix for the routes in this group.
  final String prefix;

  /// The middleware for this group of routes.
  final List<Middleware> middleware;

  /// Default OpenAPI tags applied to all routes in this group.
  final List<String> tags;

  /// Default OpenAPI security requirements applied to all routes in this group.
  final List<Map<String, List<String>>> security;

  /// The closure that defines the routes for this group.
  final void Function(Router router) defineRoutes;

  /// Creates a new instance of [RouteGroup].
  RouteGroup({
    required this.defineRoutes,
    this.prefix = '',
    this.middleware = const [],
    this.tags = const [],
    this.security = const [],
  });

  /// Registers the routes for this group with the given [router].
  void register(Router router) {
    final subRouter = Router();
    defineRoutes(subRouter);

    final normalizedPrefix = prefix.endsWith('/') && prefix.length > 1
        ? prefix.substring(0, prefix.length - 1)
        : prefix;

    for (final route in subRouter.routes) {
      final newPath = '$normalizedPrefix${route.path}';
      final mergedOpenApi = route.openApi != null
          ? route.openApi!.mergeGroup(groupTags: tags, groupSecurity: security)
          : (tags.isNotEmpty || security.isNotEmpty
                ? RouteOpenApiMetadata(tags: tags, security: security)
                : null);

      router.register(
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
