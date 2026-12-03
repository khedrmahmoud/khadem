import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../application/khadem.dart';
import '../../contracts/exceptions/exception_handler_contract.dart';
import '../../contracts/http/middleware_contract.dart';
import '../exception/exception_handler.dart';
import '../http/context/server_context.dart';
import '../http/middleware/middleware_pipeline.dart';
import '../http/request/request.dart';
import '../http/response/response.dart';
import '../http/server/core/http_request_processor.dart';
import '../http/server/core/static_handler.dart';
import '../http/server/server.dart';
import '../routing/router.dart';
import 'in_memory_http.dart';
import 'test_response.dart';

/// Fast, in-memory HTTP test client that executes Khadem routes, middleware,
/// validation, and exception handling without binding real TCP sockets.
class TestClient {
  /// Target router containing application endpoints.
  final Router router;

  /// Global middleware pipeline executed before route matching.
  final MiddlewarePipeline globalMiddleware;

  /// Optional static file handler.
  final ServerStaticHandler? staticHandler;

  /// Base URL used when resolving relative request paths.
  final String baseUrl;

  /// Default headers attached to every request sent by this client.
  final Map<String, String> defaultHeaders;

  /// Whether `Set-Cookie` headers from responses are persisted across calls.
  final bool persistCookies;

  final Map<String, Cookie> _cookieJar = <String, Cookie>{};
  final InMemoryHttpSession _session = InMemoryHttpSession();
  String _remoteIp;

  /// Creates an in-memory [TestClient] bound directly to [router] and optional [globalMiddleware].
  TestClient({
    required this.router,
    MiddlewarePipeline? globalMiddleware,
    this.staticHandler,
    this.baseUrl = 'http://localhost',
    Map<String, String> defaultHeaders = const <String, String>{},
    this.persistCookies = true,
    String remoteIp = '127.0.0.1',
  }) : globalMiddleware = globalMiddleware ?? MiddlewarePipeline(),
       defaultHeaders = Map<String, String>.from(defaultHeaders),
       _remoteIp = remoteIp;

  /// Creates a [TestClient] wired directly to an existing [Server] instance.
  factory TestClient.fromServer(
    Server server, {
    String baseUrl = 'http://localhost',
    Map<String, String> defaultHeaders = const <String, String>{},
    bool persistCookies = true,
  }) {
    return TestClient(
      router: server.router,
      globalMiddleware: server.globalMiddleware,
      staticHandler: server.staticHandler,
      baseUrl: baseUrl,
      defaultHeaders: defaultHeaders,
      persistCookies: persistCookies,
    );
  }

  /// Creates a standalone [TestClient] from a route callback and optional middleware list.
  factory TestClient.routes(
    void Function(Router router) defineRoutes, {
    List<Middleware> middleware = const <Middleware>[],
    String baseUrl = 'http://localhost',
    Map<String, String> defaultHeaders = const <String, String>{},
    bool persistCookies = true,
  }) {
    final router = Router();
    defineRoutes(router);
    final pipeline = MiddlewarePipeline()..addMiddlewares(middleware);
    return TestClient(
      router: router,
      globalMiddleware: pipeline,
      baseUrl: baseUrl,
      defaultHeaders: defaultHeaders,
      persistCookies: persistCookies,
    );
  }

  /// Sets the `Authorization: Bearer <token>` header for subsequent requests.
  TestClient withBearerToken(String token) {
    defaultHeaders['Authorization'] = 'Bearer $token';
    return this;
  }

  /// Adds or replaces a default header on this client.
  TestClient withHeader(String name, String value) {
    defaultHeaders[name] = value;
    return this;
  }

  /// Adds or replaces multiple default headers on this client.
  TestClient withHeaders(Map<String, String> headers) {
    defaultHeaders.addAll(headers);
    return this;
  }

  /// Stores a cookie in the client's persistent cookie jar.
  TestClient withCookie(String name, String value) {
    _cookieJar[name] = Cookie(name, value);
    return this;
  }

  /// Overrides the simulated direct peer IP address (`remoteAddress`).
  TestClient fromIp(String ipAddress) {
    _remoteIp = ipAddress;
    return this;
  }

  /// Clears all stored cookies from the client cookie jar.
  void clearCookies() => _cookieJar.clear();

  /// Dispatches an in-memory `GET` request.
  Future<TestResponse> get(
    String path, {
    Map<String, String>? headers,
    Map<String, Object?>? query,
    List<Cookie>? cookies,
  }) => send('GET', path, headers: headers, query: query, cookies: cookies);

  /// Dispatches an in-memory `POST` request.
  Future<TestResponse> post(
    String path, {
    Object? json,
    Map<String, String>? form,
    Object? body,
    Map<String, String>? headers,
    Map<String, Object?>? query,
    List<Cookie>? cookies,
  }) => send(
    'POST',
    path,
    json: json,
    form: form,
    body: body,
    headers: headers,
    query: query,
    cookies: cookies,
  );

  /// Dispatches an in-memory `PUT` request.
  Future<TestResponse> put(
    String path, {
    Object? json,
    Map<String, String>? form,
    Object? body,
    Map<String, String>? headers,
    Map<String, Object?>? query,
    List<Cookie>? cookies,
  }) => send(
    'PUT',
    path,
    json: json,
    form: form,
    body: body,
    headers: headers,
    query: query,
    cookies: cookies,
  );

  /// Dispatches an in-memory `PATCH` request.
  Future<TestResponse> patch(
    String path, {
    Object? json,
    Map<String, String>? form,
    Object? body,
    Map<String, String>? headers,
    Map<String, Object?>? query,
    List<Cookie>? cookies,
  }) => send(
    'PATCH',
    path,
    json: json,
    form: form,
    body: body,
    headers: headers,
    query: query,
    cookies: cookies,
  );

  /// Dispatches an in-memory `DELETE` request.
  Future<TestResponse> delete(
    String path, {
    Object? json,
    Map<String, String>? form,
    Object? body,
    Map<String, String>? headers,
    Map<String, Object?>? query,
    List<Cookie>? cookies,
  }) => send(
    'DELETE',
    path,
    json: json,
    form: form,
    body: body,
    headers: headers,
    query: query,
    cookies: cookies,
  );

  /// Dispatches an in-memory `HEAD` request.
  Future<TestResponse> head(
    String path, {
    Map<String, String>? headers,
    Map<String, Object?>? query,
    List<Cookie>? cookies,
  }) => send('HEAD', path, headers: headers, query: query, cookies: cookies);

  /// Dispatches an in-memory `OPTIONS` request.
  Future<TestResponse> options(
    String path, {
    Map<String, String>? headers,
    Map<String, Object?>? query,
    List<Cookie>? cookies,
  }) => send('OPTIONS', path, headers: headers, query: query, cookies: cookies);

  /// Dispatches a synthetic HTTP request through the full Khadem pipeline.
  Future<TestResponse> send(
    String method,
    String path, {
    Object? json,
    Map<String, String>? form,
    Object? body,
    Map<String, String>? headers,
    Map<String, Object?>? query,
    List<Cookie>? cookies,
  }) async {
    final resolvedUri = _buildUri(path, query);
    final reqHeaders = InMemoryHttpHeaders();

    defaultHeaders.forEach(reqHeaders.set);
    headers?.forEach(reqHeaders.set);

    final encodedBody = _encodeBody(
      json: json,
      form: form,
      body: body,
      headers: reqHeaders,
    );

    final mergedCookies = <String, Cookie>{
      ..._cookieJar,
      if (cookies != null)
        for (final cookie in cookies) cookie.name: cookie,
    };

    if (mergedCookies.isNotEmpty && reqHeaders.value('cookie') == null) {
      reqHeaders.set(
        HttpHeaders.cookieHeader,
        mergedCookies.values.map((c) => '${c.name}=${c.value}').join('; '),
      );
    }

    final rawRequest = InMemoryHttpRequest(
      method: method.trim().toUpperCase(),
      uri: resolvedUri,
      headers: reqHeaders,
      cookies: mergedCookies.values.toList(),
      connectionInfo: InMemoryHttpConnectionInfo(
        remoteAddress: InternetAddress.tryParse(_remoteIp),
      ),
      session: persistCookies ? _session : InMemoryHttpSession(),
      bodyBytes: encodedBody,
    );

    final req = Request(rawRequest);
    final res = Response(rawRequest);
    final processor = HttpRequestProcessor(
      router: router,
      globalMiddleware: globalMiddleware,
      staticHandler: staticHandler,
    );

    await Zone.current
        .fork(
          zoneValues: <Object, Object?>{
            ServerContext.zoneKey: ServerContext(request: req, response: res),
          },
        )
        .run(() async {
          try {
            await MiddlewarePipeline.execute(
              globalMiddleware.middleware,
              req,
              res,
              (Request request, response) {
                if (response is! Response) {
                  throw StateError(
                    'TestClient requires a concrete Response instance.',
                  );
                }
                return processor.handle(request, response);
              },
            );
          } catch (error, stackTrace) {
            final exceptionHandler = _resolveExceptionHandler();
            final result = await exceptionHandler.handle(error, stackTrace);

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
            await req.cleanup();
          }
        });

    if (!res.sent) {
      await rawRequest.response.close();
    }

    if (persistCookies) {
      for (final cookie in rawRequest.response.cookies) {
        if (cookie.maxAge == 0) {
          _cookieJar.remove(cookie.name);
        } else {
          _cookieJar[cookie.name] = cookie;
        }
      }
    }

    return TestResponse(
      statusCode: rawRequest.response.statusCode,
      headers: rawRequest.response.capturedHeaders,
      cookies: List<Cookie>.unmodifiable(rawRequest.response.cookies),
      bodyBytes: rawRequest.response.bytes,
    );
  }

  Uri _buildUri(String path, Map<String, Object?>? query) {
    final base = Uri.parse(baseUrl);
    final parsedPath = Uri.parse(path);
    final mergedQuery = <String, dynamic>{
      ...parsedPath.queryParametersAll,
      if (query != null)
        for (final entry in query.entries)
          if (entry.value != null)
            entry.key: entry.value is Iterable<Object?>
                ? (entry.value! as Iterable<Object?>)
                      .map((e) => e.toString())
                      .toList()
                : entry.value.toString(),
    };

    return base.replace(
      path: parsedPath.path.isEmpty ? '/' : parsedPath.path,
      queryParameters: mergedQuery.isEmpty ? null : mergedQuery,
    );
  }

  List<int> _encodeBody({
    required Object? json,
    required Map<String, String>? form,
    required Object? body,
    required InMemoryHttpHeaders headers,
  }) {
    if (json != null) {
      headers.contentType ??= ContentType.json;
      return utf8.encode(jsonEncode(json));
    }
    if (form != null) {
      headers.contentType ??= ContentType(
        'application',
        'x-www-form-urlencoded',
        charset: 'utf-8',
      );
      final encoded = form.entries
          .map(
            (e) =>
                '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
          )
          .join('&');
      return utf8.encode(encoded);
    }
    if (body is List<int>) {
      return body;
    }
    if (body is String) {
      return utf8.encode(body);
    }
    if (body != null) {
      return utf8.encode(body.toString());
    }
    return const <int>[];
  }

  static ExceptionHandlerContract _resolveExceptionHandler() {
    if (Khadem.container.has<ExceptionHandlerContract>()) {
      return Khadem.make<ExceptionHandlerContract>();
    }
    return ExceptionHandler();
  }
}
