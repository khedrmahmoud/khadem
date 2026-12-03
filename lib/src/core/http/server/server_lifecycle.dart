import 'dart:async';
import 'dart:io';

import 'package:khadem/contracts.dart' show ExceptionHandlerContract;
import 'package:khadem/support.dart' show Log, resolve;

import '../../routing/router.dart';
import '../context/server_context.dart';
import '../middleware/middleware_pipeline.dart';
import '../request/request.dart';
import '../response/response.dart';
import 'core/http_request_processor.dart';
import 'server_middleware.dart';
import 'server_static.dart';
import 'tls_config.dart';

/// Manages the lifecycle, socket binding (HTTP/HTTPS), and graceful drain of a [Server].
class ServerLifecycle {
  final Router _router;
  final ServerMiddleware _middleware;
  final ServerStatic _static;

  HttpServer? _server;
  StreamSubscription<ProcessSignal>? _signalSubscription;
  bool _isSecure = false;
  bool _isDraining = false;
  int _activeRequests = 0;
  Completer<void>? _drainCompleter;

  // Configuration
  bool autoCompress = true;
  Duration idleTimeout = const Duration(seconds: 120);

  ServerLifecycle(this._router, this._middleware, this._static);

  /// Bound TCP port once listening, or `null` if stopped.
  int? get port => _server?.port;

  /// Whether the HTTP(S) server socket is actively bound.
  bool get isListening => _server != null;

  /// Whether the server is bound with TLS (`bindSecure`).
  bool get isSecure => _isSecure;

  /// Whether graceful shutdown/draining is currently in progress.
  bool get isDraining => _isDraining;

  /// Number of HTTP requests currently in flight.
  int get activeRequests => _activeRequests;

  /// Clears registered routes, middlewares, and static directories prior to reload.
  Future<void> reload() async {
    _router.routes.clear();
    _middleware.clear();
    _static.clear();
  }

  /// Stops accepting new connections and awaits in-flight requests up to [drainTimeout].
  Future<void> gracefulStop({
    Duration drainTimeout = const Duration(seconds: 10),
  }) async {
    final server = _server;
    if (server == null) {
      await _signalSubscription?.cancel();
      _signalSubscription = null;
      return;
    }

    _isDraining = true;

    // Stop listening for new connections immediately without killing in-flight work.
    unawaited(
      server.close().catchError((Object error) {
        Log.debug('Server socket close during graceful drain: $error');
      }),
    );

    if (_activeRequests > 0) {
      _drainCompleter ??= Completer<void>();
      try {
        await _drainCompleter!.future.timeout(drainTimeout);
      } on TimeoutException {
        Log.warning(
          '⚠️ Graceful drain timed out with $_activeRequests active request(s) remaining.',
        );
      }
    }

    await server.close(force: true);
    await _signalSubscription?.cancel();
    _signalSubscription = null;
    _server = null;
    _isSecure = false;
    _isDraining = false;
    _drainCompleter = null;
  }

  /// Stops the HTTP server (gracefully by default unless [force] is `true`).
  Future<void> stop({
    bool force = false,
    Duration drainTimeout = const Duration(seconds: 10),
  }) async {
    if (!force) {
      await gracefulStop(drainTimeout: drainTimeout);
      return;
    }

    await _server?.close(force: true);
    await _signalSubscription?.cancel();
    _signalSubscription = null;
    _server = null;
    _isSecure = false;
    _isDraining = false;
    _drainCompleter = null;
  }

  /// Binds HTTP or HTTPS ([tls]) on [port] and begins processing requests.
  Future<void> start({
    int port = 8080,
    String? host,
    TlsConfig? tls,
    bool handleSignals = true,
    void Function(int boundPort)? onListening,
  }) async {
    final handler = HttpRequestProcessor(
      router: _router,
      globalMiddleware: _middleware.pipeline,
      staticHandler: _static.staticHandler,
    );

    final address = host != null
        ? InternetAddress(host)
        : InternetAddress.anyIPv4;

    if (tls != null) {
      final securityContext = tls.buildSecurityContext();
      _server = await HttpServer.bindSecure(
        address,
        port,
        securityContext,
        backlog: tls.backlog,
        v6Only: tls.v6Only,
        requestClientCertificate: tls.requestClientCertificate,
        shared: tls.shared,
      );
      _isSecure = true;
    } else {
      _server = await HttpServer.bind(address, port, shared: true);
      _isSecure = false;
    }

    final server = _server!;

    // Enable compression and set idle timeout
    server.autoCompress = autoCompress;
    server.idleTimeout = idleTimeout;

    final scheme = _isSecure ? 'https' : 'http';
    Log.info(
      '${_isSecure ? '🔒' : '🟢'} HTTP${_isSecure ? 'S' : ''} Server started on $scheme://${host ?? 'localhost'}:${server.port}',
    );
    onListening?.call(server.port);

    if (handleSignals) {
      _signalSubscription = ProcessSignal.sigint.watch().listen((signal) {
        Log.info('🛑 Received signal $signal. Shutting down gracefully...');
        gracefulStop().then((_) {
          Log.info('👋 Server closed.');
          exit(0);
        });
      });
    }

    try {
      await for (final raw in server) {
        final req = Request(raw);
        final res = Response(raw);

        if (_isDraining) {
          res.header(HttpHeaders.connectionHeader, 'close');
        }

        _activeRequests++;
        Zone.current
            .fork(
              zoneValues: <Object, Object?>{
                ServerContext.zoneKey: ServerContext(
                  request: req,
                  response: res,
                ),
              },
            )
            .run(() async {
              try {
                // Execute global middleware pipeline with the request processor as the final handler
                // This uses the optimized static execute method to avoid allocations
                await MiddlewarePipeline.execute(
                  _middleware.pipeline.middleware,
                  req,
                  res,
                  (request, response) {
                    if (response is! Response) {
                      throw StateError(
                        'HTTP server lifecycle requires a concrete Response instance.',
                      );
                    }
                    return handler.handle(request, response);
                  },
                );
              } catch (e, stackTrace) {
                final exceptionHandler = resolve<ExceptionHandlerContract>();
                final result = await exceptionHandler.handle(e, stackTrace);

                if (!res.sent) {
                  res
                      .status(result.statusCode)
                      .problem(
                        title: result.title,
                        status: result.statusCode,
                        detail: result.message,
                        type: result.type,
                        instance: result.instance,
                        extensions: <String, dynamic>{
                          if (result.details != null) 'details': result.details,
                          if (result.stackTrace != null)
                            'stack_trace': result.stackTrace.toString(),
                          ...result.extensions,
                        },
                      );
                }
              } finally {
                if (res.sent) {
                  await raw.response.done.catchError((Object error) {
                    Log.debug(
                      'Client disconnected while flushing response: $error',
                    );
                  });
                }
                _activeRequests--;
                if (_isDraining &&
                    _activeRequests == 0 &&
                    _drainCompleter != null &&
                    !_drainCompleter!.isCompleted) {
                  _drainCompleter!.complete();
                }
                // Clean up request resources (e.g. temporary files)
                await req.cleanup();
              }
            });
      }
    } finally {
      await _signalSubscription?.cancel();
      _signalSubscription = null;
    }
  }
}
