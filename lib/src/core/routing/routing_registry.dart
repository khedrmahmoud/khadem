import '../../contracts/http/middleware_contract.dart';
import '../http/request/request_handler.dart';
import '../openapi/route_openapi_metadata.dart';
import 'route.dart';

/// Handles route registration and storage.
class RouteRegistry {
  static const Set<String> _validHttpMethods = {
    'GET',
    'POST',
    'PUT',
    'PATCH',
    'DELETE',
    'HEAD',
    'OPTIONS',
  };

  final List<Route> _routes = [];

  /// Returns the list of registered routes.
  List<Route> get routes => _routes;

  /// Registers a route with the specified parameters.
  void register(
    String method,
    String path,
    RequestHandler handler,
    List<Middleware> middleware, {
    String? name,
    RouteOpenApiMetadata? openApi,
  }) {
    final normalizedMethod = method.trim().toUpperCase();
    _validateRoute(normalizedMethod, path, name);

    final route = Route(
      normalizedMethod,
      path,
      handler,
      middleware,
      name: name,
      openApi: openApi,
    );
    if (route.isDynamic) {
      _routes.add(route);
    } else {
      _routes.insert(0, route);
    }
  }

  /// Registers a GET route.
  void get(
    String path,
    RequestHandler handler, {
    List<Middleware> middleware = const [],
    String? name,
    RouteOpenApiMetadata? openApi,
  }) =>
      register('GET', path, handler, middleware, name: name, openApi: openApi);

  /// Registers a POST route.
  void post(
    String path,
    RequestHandler handler, {
    List<Middleware> middleware = const [],
    String? name,
    RouteOpenApiMetadata? openApi,
  }) =>
      register('POST', path, handler, middleware, name: name, openApi: openApi);

  /// Registers a PUT route.
  void put(
    String path,
    RequestHandler handler, {
    List<Middleware> middleware = const [],
    String? name,
    RouteOpenApiMetadata? openApi,
  }) =>
      register('PUT', path, handler, middleware, name: name, openApi: openApi);

  /// Registers a PATCH route.
  void patch(
    String path,
    RequestHandler handler, {
    List<Middleware> middleware = const [],
    String? name,
    RouteOpenApiMetadata? openApi,
  }) => register(
    'PATCH',
    path,
    handler,
    middleware,
    name: name,
    openApi: openApi,
  );

  /// Registers a DELETE route.
  void delete(
    String path,
    RequestHandler handler, {
    List<Middleware> middleware = const [],
    String? name,
    RouteOpenApiMetadata? openApi,
  }) => register(
    'DELETE',
    path,
    handler,
    middleware,
    name: name,
    openApi: openApi,
  );

  /// Registers a HEAD route.
  void head(
    String path,
    RequestHandler handler, {
    List<Middleware> middleware = const [],
    String? name,
    RouteOpenApiMetadata? openApi,
  }) =>
      register('HEAD', path, handler, middleware, name: name, openApi: openApi);

  /// Registers an OPTIONS route.
  void options(
    String path,
    RequestHandler handler, {
    List<Middleware> middleware = const [],
    String? name,
    RouteOpenApiMetadata? openApi,
  }) => register(
    'OPTIONS',
    path,
    handler,
    middleware,
    name: name,
    openApi: openApi,
  );

  /// Registers a route for any method.
  void any(
    String path,
    RequestHandler handler, {
    List<Middleware> middleware = const [],
    RouteOpenApiMetadata? openApi,
  }) {
    for (final method in ['GET', 'POST', 'PUT', 'PATCH', 'DELETE', 'HEAD']) {
      register(method, path, handler, middleware, openApi: openApi);
    }
  }

  /// Clears all registered routes.
  void clear() {
    _routes.clear();
  }

  /// Gets a route by name
  Route? getRouteByName(String name) {
    return _routes.where((route) => route.name == name).firstOrNull;
  }

  /// Gets all named routes
  Map<String, Route> getNamedRoutes() {
    final namedRoutes = <String, Route>{};
    for (final route in _routes) {
      if (route.isNamed) {
        namedRoutes[route.name!] = route;
      }
    }
    return namedRoutes;
  }

  void _validateRoute(String method, String path, String? name) {
    if (!_validHttpMethods.contains(method)) {
      throw ArgumentError('Invalid HTTP method: $method');
    }

    if (path.isEmpty || !path.startsWith('/')) {
      throw ArgumentError('Path must start with / and not be empty');
    }

    if (path.contains('\r') || path.contains('\n') || path.contains('\x00')) {
      throw ArgumentError('Path contains illegal characters');
    }

    if (name != null && name.isNotEmpty && getRouteByName(name) != null) {
      throw ArgumentError('Route name already registered: $name');
    }
  }
}
