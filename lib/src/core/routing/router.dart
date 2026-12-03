import 'dart:async';

import '../../contracts/http/middleware_contract.dart';
import '../http/request/request.dart';
import '../http/request/request_handler.dart';
import '../http/response/response.dart';
import '../openapi/api_schema.dart';
import '../openapi/request_dto.dart';
import '../openapi/route_openapi_metadata.dart';
import 'route.dart';
import 'route_match_result.dart';
import 'routing_group_manager.dart';
import 'routing_handler.dart';
import 'routing_matcher.dart';
import 'routing_registry.dart';

/// Handler signature for routes bound to a validated, strongly-typed [RequestDto].
typedef TypedRequestHandler<T> =
    FutureOr<void> Function(Request req, Response res, T dto);

/// Manages routing logic with support for HTTP methods and middleware.
///
/// This class orchestrates modular components for better maintainability
/// and separation of concerns.
class Router {
  late final RouteRegistry _registry;
  late final RouteGroupManager _groupManager;
  late final RouteHandler _handler;

  // Cache the matcher to avoid rebuilding the routing table on every request
  RouteMatcher? _matcher;

  Router() {
    _registry = RouteRegistry();
    _groupManager = RouteGroupManager(_registry);
    _handler = RouteHandler();
  }

  /// Private constructor for internal use with existing registry
  Router._withRegistry(RouteRegistry registry) {
    _registry = registry;
    _groupManager = RouteGroupManager(_registry);
    _handler = RouteHandler();
  }

  /// Returns the list of registered routes.
  List<Route> get routes => _registry.routes;

  /// Invalidate the matcher cache when routes change
  void _invalidateCache() {
    _matcher = null;
  }

  /// Registers a route with the specified [method], [path], [handler], and optional [middleware].
  void register(
    String method,
    String path,
    RequestHandler handler,
    List<Middleware> middleware, {
    String? name,
    RouteOpenApiMetadata? openApi,
  }) {
    _registry.register(
      method,
      path,
      handler,
      middleware,
      name: name,
      openApi: openApi,
    );
    _invalidateCache();
  }

  /// Registers a GET route.
  void get(
    String path,
    RequestHandler handler, {
    List<Middleware> middleware = const [],
    String? name,
    RouteOpenApiMetadata? openApi,
  }) {
    _registry.get(
      path,
      handler,
      middleware: middleware,
      name: name,
      openApi: openApi,
    );
    _invalidateCache();
  }

  /// Registers a POST route.
  void post(
    String path,
    RequestHandler handler, {
    List<Middleware> middleware = const [],
    String? name,
    RouteOpenApiMetadata? openApi,
  }) {
    _registry.post(
      path,
      handler,
      middleware: middleware,
      name: name,
      openApi: openApi,
    );
    _invalidateCache();
  }

  /// Registers a PUT route.
  void put(
    String path,
    RequestHandler handler, {
    List<Middleware> middleware = const [],
    String? name,
    RouteOpenApiMetadata? openApi,
  }) {
    _registry.put(
      path,
      handler,
      middleware: middleware,
      name: name,
      openApi: openApi,
    );
    _invalidateCache();
  }

  /// Registers a PATCH route.
  void patch(
    String path,
    RequestHandler handler, {
    List<Middleware> middleware = const [],
    String? name,
    RouteOpenApiMetadata? openApi,
  }) {
    _registry.patch(
      path,
      handler,
      middleware: middleware,
      name: name,
      openApi: openApi,
    );
    _invalidateCache();
  }

  /// Registers a DELETE route.
  void delete(
    String path,
    RequestHandler handler, {
    List<Middleware> middleware = const [],
    String? name,
    RouteOpenApiMetadata? openApi,
  }) {
    _registry.delete(
      path,
      handler,
      middleware: middleware,
      name: name,
      openApi: openApi,
    );
    _invalidateCache();
  }

  /// Registers a HEAD route.
  void head(
    String path,
    RequestHandler handler, {
    List<Middleware> middleware = const [],
    String? name,
    RouteOpenApiMetadata? openApi,
  }) {
    _registry.head(
      path,
      handler,
      middleware: middleware,
      name: name,
      openApi: openApi,
    );
    _invalidateCache();
  }

  /// Registers an OPTIONS route.
  void options(
    String path,
    RequestHandler handler, {
    List<Middleware> middleware = const [],
    String? name,
    RouteOpenApiMetadata? openApi,
  }) {
    _registry.options(
      path,
      handler,
      middleware: middleware,
      name: name,
      openApi: openApi,
    );
    _invalidateCache();
  }

  /// Registers a route for any method.
  void any(
    String path,
    RequestHandler handler, {
    List<Middleware> middleware = const [],
    RouteOpenApiMetadata? openApi,
  }) {
    _registry.any(path, handler, middleware: middleware, openApi: openApi);
    _invalidateCache();
  }

  /// Registers a route with automatic [RequestDto] validation, hydration, and OpenAPI schema binding.
  void typedRegister<T>(
    String method,
    String path, {
    required RequestDto<T> dto,
    required TypedRequestHandler<T> handler,
    List<Middleware> middleware = const [],
    String? name,
    RouteOpenApiMetadata? openApi,
  }) {
    final normalizedMethod = method.trim().toUpperCase();
    final hasBody =
        normalizedMethod != 'GET' &&
        normalizedMethod != 'HEAD' &&
        normalizedMethod != 'DELETE';

    final baseOpenApi = RouteOpenApiMetadata.fromDto(
      dto,
      includeRequestBody: hasBody,
      summary: openApi?.summary,
      description: openApi?.description,
      operationId: openApi?.operationId,
      tags: openApi?.tags ?? const [],
      isDeprecated: openApi?.isDeprecated ?? false,
      security: openApi?.security ?? const [],
      parameters: openApi?.parameters ?? const [],
      responses: openApi?.responses ?? const {},
      excludeFromDocs: openApi?.excludeFromDocs ?? false,
    );

    final mergedOpenApi = openApi != null && openApi.componentSchemas.isNotEmpty
        ? baseOpenApi.copyWith(
            componentSchemas: <String, ApiSchema>{
              ...baseOpenApi.componentSchemas,
              ...openApi.componentSchemas,
            },
            requestBody: openApi.requestBody ?? baseOpenApi.requestBody,
          )
        : baseOpenApi;

    register(
      normalizedMethod,
      path,
      (Request req, Response res) async {
        final parsed = await dto.parse(req);
        await handler(req, res, parsed);
      },
      middleware,
      name: name,
      openApi: mergedOpenApi,
    );
  }

  /// Registers a strongly-typed GET route bound to [dto] (validated from query/params).
  void typedGet<T>(
    String path, {
    required RequestDto<T> dto,
    required TypedRequestHandler<T> handler,
    List<Middleware> middleware = const [],
    String? name,
    RouteOpenApiMetadata? openApi,
  }) => typedRegister<T>(
    'GET',
    path,
    dto: dto,
    handler: handler,
    middleware: middleware,
    name: name,
    openApi: openApi,
  );

  /// Registers a strongly-typed POST route bound to [dto].
  void typedPost<T>(
    String path, {
    required RequestDto<T> dto,
    required TypedRequestHandler<T> handler,
    List<Middleware> middleware = const [],
    String? name,
    RouteOpenApiMetadata? openApi,
  }) => typedRegister<T>(
    'POST',
    path,
    dto: dto,
    handler: handler,
    middleware: middleware,
    name: name,
    openApi: openApi,
  );

  /// Registers a strongly-typed PUT route bound to [dto].
  void typedPut<T>(
    String path, {
    required RequestDto<T> dto,
    required TypedRequestHandler<T> handler,
    List<Middleware> middleware = const [],
    String? name,
    RouteOpenApiMetadata? openApi,
  }) => typedRegister<T>(
    'PUT',
    path,
    dto: dto,
    handler: handler,
    middleware: middleware,
    name: name,
    openApi: openApi,
  );

  /// Registers a strongly-typed PATCH route bound to [dto].
  void typedPatch<T>(
    String path, {
    required RequestDto<T> dto,
    required TypedRequestHandler<T> handler,
    List<Middleware> middleware = const [],
    String? name,
    RouteOpenApiMetadata? openApi,
  }) => typedRegister<T>(
    'PATCH',
    path,
    dto: dto,
    handler: handler,
    middleware: middleware,
    name: name,
    openApi: openApi,
  );

  /// Registers a strongly-typed DELETE route bound to [dto].
  void typedDelete<T>(
    String path, {
    required RequestDto<T> dto,
    required TypedRequestHandler<T> handler,
    List<Middleware> middleware = const [],
    String? name,
    RouteOpenApiMetadata? openApi,
  }) => typedRegister<T>(
    'DELETE',
    path,
    dto: dto,
    handler: handler,
    middleware: middleware,
    name: name,
    openApi: openApi,
  );

  /// Groups a set of routes under a prefix, optional middleware, and OpenAPI defaults.
  void group({
    required String prefix,
    required void Function(Router) routes,
    List<Middleware> middleware = const [],
    List<String> tags = const [],
    List<Map<String, List<String>>> security = const [],
  }) {
    _groupManager.group(
      prefix: prefix,
      routes: (registry) {
        // Create a temporary router that uses the registry
        final tempRouter = Router._withRegistry(registry);
        routes(tempRouter);
      },
      middleware: middleware,
      tags: tags,
      security: security,
    );
    _invalidateCache();
  }

  /// Matches a route for the given [method] and [path].
  /// Matches the first route that fits the given method and path.
  RouteMatchResult? match(String method, String path) {
    _matcher ??= RouteMatcher(_registry.routes);
    final result = _matcher!.match(method, path);
    if (result != null) {
      return RouteMatchResult(
        handler: _handler.wrapWithExceptionHandler(result.handler),
        params: result.params,
        middleware: result.middleware,
      );
    }
    return null;
  }

  /// Clears all registered routes.
  void clear() {
    _registry.clear();
    _invalidateCache();
  }
}
