import 'package:khadem/src/application/khadem.dart';

import '../../../contracts/http/middleware_contract.dart';
import '../../routing/router.dart';
import '../middleware/middleware_pipeline.dart';
import 'core/static_handler.dart';
import 'server_lifecycle.dart';
import 'server_middleware.dart';
import 'server_static.dart';
import 'tls_config.dart';

/// Core HTTP server for Khadem.
///
/// Orchestrates routing, global middleware, static file serving and
/// lifecycle operations. Routing configuration should be provided via
/// `injectRoutes` so route definitions live in a single place.
class Server {
  late final Router _router;
  late final ServerMiddleware _serverMiddleware;
  late final ServerStatic _staticHandler;
  late final ServerLifecycle _serverLifecycle;

  final List<void Function(Router)> _routeRegistrars = [];
  final List<Middleware> _registeredMiddlewares = [];
  final List<String> _usedGroups = [];

  Server() {
    _router = Router();
    _serverMiddleware = ServerMiddleware();
    _staticHandler = ServerStatic();
    _serverLifecycle = ServerLifecycle(
      _router,
      _serverMiddleware,
      _staticHandler,
    );
  }

  /// Configures server settings.
  void configure({bool? autoCompress, Duration? idleTimeout}) {
    if (autoCompress != null) _serverLifecycle.autoCompress = autoCompress;
    if (idleTimeout != null) _serverLifecycle.idleTimeout = idleTimeout;
  }

  /// Serve files from [path] (defaults to `public`).
  void serveStatic([String path = 'public']) =>
      _staticHandler.serveStatic(path);

  /// Register a global middleware handler.
  void addMiddlewareHandler(
    MiddlewareHandler handler, {
    MiddlewarePriority priority = MiddlewarePriority.global,
    String? name,
  }) {
    final middleware = Middleware(handler, priority: priority, name: name);
    _registeredMiddlewares.add(middleware);
    _serverMiddleware.useMiddleware(handler, priority: priority, name: name);
  }

  /// Register multiple global middlewares.
  void applyMiddleware(List<Middleware> middlewares) {
    _registeredMiddlewares.addAll(middlewares);
    _serverMiddleware.useMiddlewares(middlewares);
  }

  /// Register a middleware group.
  void middlewareGroup(String name, List<Middleware> middlewares) {
    _serverMiddleware.group(name, middlewares);
  }

  /// Use a registered middleware group.
  void useMiddlewareGroup(String name) {
    _usedGroups.add(name);
    _serverMiddleware.useGroup(name);
  }

  /// Get a registered middleware group.
  List<Middleware> getMiddlewareGroup(String name) {
    return _serverMiddleware.getGroup(name);
  }

  /// Inject route definitions into the server's internal router.
  ///
  /// Example:
  /// ```dart
  /// server.injectRoutes((router) {
  ///   router.group(prefix: '/api', middleware: [AuthMiddleware()], (r) {
  ///     r.get('/users', UsersController.index);
  ///   });
  /// });
  /// ```
  void injectRoutes(void Function(Router router) register) {
    _routeRegistrars.add(register);
    register(_router);
  }

  /// Trigger a lifecycle reload. In development, lightweight endpoints are
  /// injected to allow manual reloads.
  Future<void> reload() async {
    await _serverLifecycle.reload();

    // Restore middlewares
    _serverMiddleware.useMiddlewares(_registeredMiddlewares);
    for (final group in _usedGroups) {
      _serverMiddleware.useGroup(group);
    }

    // Restore routes
    for (final registrar in _routeRegistrars) {
      registrar(_router);
    }

    _injectDevEndpoints();
  }

  /// Inject development-only endpoints (`/reload`).
  void _injectDevEndpoints() {
    if (Khadem.isDevelopment) {
      _router.get('/reload', (req, res) async {
        await _serverLifecycle.reload();
        res.sendJson({'message': 'Server reloaded successfully'});
      });
    }
  }

  /// The internal router holding registered application routes.
  Router get router => _router;

  /// The global middleware pipeline executed on every request.
  MiddlewarePipeline get globalMiddleware => _serverMiddleware.pipeline;

  /// Configured static asset handler, if any.
  ServerStaticHandler? get staticHandler => _staticHandler.staticHandler;

  /// Bound port once started, or `null` when stopped.
  int? get port => _serverLifecycle.port;

  /// Whether the server is actively bound and listening.
  bool get isListening => _serverLifecycle.isListening;

  /// Whether the server is bound with native TLS (`https`).
  bool get isSecure => _serverLifecycle.isSecure;

  /// Number of requests currently in flight.
  int get activeRequests => _serverLifecycle.activeRequests;

  /// Start the HTTP or HTTPS ([tls]) server on [port] and optional [host].
  Future<void> start({
    int port = 8080,
    String? host,
    TlsConfig? tls,
    bool handleSignals = true,
    void Function(int boundPort)? onListening,
  }) async {
    _injectDevEndpoints();
    await _serverLifecycle.start(
      port: port,
      host: host,
      tls: tls,
      handleSignals: handleSignals,
      onListening: onListening,
    );
  }

  /// Gracefully drains active requests up to [drainTimeout] and closes the server.
  Future<void> gracefulStop({
    Duration drainTimeout = const Duration(seconds: 10),
  }) async {
    await _serverLifecycle.gracefulStop(drainTimeout: drainTimeout);
  }

  /// Stop the HTTP server.
  Future<void> stop({
    bool force = false,
    Duration drainTimeout = const Duration(seconds: 10),
  }) async {
    await _serverLifecycle.stop(force: force, drainTimeout: drainTimeout);
  }
}
