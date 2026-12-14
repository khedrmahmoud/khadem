import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:khadem/container.dart';
import 'package:khadem/contracts.dart';
import 'package:khadem/database/drivers.dart';
import 'package:khadem/http.dart';
import 'package:khadem/khadem.dart';
import 'package:khadem/logging.dart';
import 'package:khadem/observability.dart';
import 'package:khadem/support.dart';
import 'package:test/test.dart';

class _InMemoryHealthCache implements ICacheManager {
  final Map<String, Object?> _store = <String, Object?>{};

  @override
  Future<void> put(String key, dynamic value, Duration ttl) async {
    _store[key] = value;
  }

  @override
  Future<dynamic> get(String key) async => _store[key];

  @override
  Future<void> forget(String key) async {
    _store.remove(key);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUp(() async {
    final container = ServiceContainer();
    await Khadem.use(container);
    CoreServiceProvider().register(container);
  });

  group('CorrelationContext & JsonLogFormatter', () {
    test('sanitizes incoming IDs and blocks CRLF injection', () {
      expect(
        CorrelationContext.sanitizeIncomingId('req-123_abc.def:1'),
        equals('req-123_abc.def:1'),
      );
      expect(CorrelationContext.sanitizeIncomingId('bad\r\nheader'), isNull);
      expect(CorrelationContext.sanitizeIncomingId('space value'), isNull);
      expect(CorrelationContext.sanitizeIncomingId('x' * 200), isNull);
      expect(CorrelationContext.sanitizeIncomingId('   '), isNull);
    });

    test(
      'JsonLogFormatter emits valid JSON enriched with correlation fields',
      () {
        const formatter = JsonLogFormatter();
        const ctx = CorrelationContext(
          requestId: 'req-abc-1',
          traceId: '0123456789abcdef0123456789abcdef',
          spanId: '0123456789abcdef',
        );

        final encoded = CorrelationContext.runWith(ctx, () {
          return formatter.format(
            LogLevel.info,
            'Order created',
            context: <String, dynamic>{'order_id': 42},
          );
        });

        final decoded = jsonDecode(encoded) as Map<String, dynamic>;
        expect(decoded['level'], equals('INFO'));
        expect(decoded['message'], equals('Order created'));
        expect(decoded['request_id'], equals('req-abc-1'));
        expect(decoded['trace_id'], equals('0123456789abcdef0123456789abcdef'));
        expect(decoded['span_id'], equals('0123456789abcdef'));
        expect((decoded['context'] as Map<String, dynamic>)['order_id'], 42);
      },
    );
  });

  group('OpenTelemetry Distributed Tracing & OTLP Exporter', () {
    test('parses and formats valid W3C traceparent headers', () {
      const raw = '00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01';
      final parsed = TraceParent.parse(raw);
      expect(parsed, isNotNull);
      expect(parsed!.traceId, equals('4bf92f3577b34da6a3ce929d0e0e4736'));
      expect(parsed.parentId, equals('00f067aa0ba902b7'));
      expect(parsed.flags, equals('01'));
      expect(parsed.format(), equals(raw));

      expect(
        TraceParent.parse(
          'ff-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01',
        ),
        isNull,
      );
      expect(
        TraceParent.parse(
          '00-00000000000000000000000000000000-00f067aa0ba902b7-01',
        ),
        isNull,
      );
      expect(TraceParent.parse('invalid-header'), isNull);
    });

    test(
      'propagates parent spans across DB, queue, and outgoing HTTP calls',
      () async {
        final exporter = InMemorySpanExporter();
        final tracer = Tracer(exporter: exporter);

        await tracer.trace<void>(
          'GET /orders',
          (KhademSpan root) async {
            await tracer.traceDatabaseQuery('SELECT', 'orders', (span) async {
              span.setAttribute('db.rows', 5);
            });
            await tracer.traceQueueJob(
              'NotifyOrder',
              'emails',
              (span) async {},
            );
            await tracer.traceOutgoingHttp(
              'POST',
              Uri.parse('https://payments.example.com/charge'),
              (span, headers) async {
                expect(
                  headers['traceparent'],
                  startsWith('00-${root.traceId}-'),
                );
                expect(headers['X-Request-Id'], isNotEmpty);
              },
            );
          },
          kind: SpanKind.server,
          requestId: 'req-trace-99',
        );

        await tracer.flush();
        expect(exporter.spans, hasLength(4));

        final traceIds = exporter.spans.map((s) => s.traceId).toSet();
        expect(traceIds, hasLength(1));

        final rootSpan = exporter.spans.last;
        expect(rootSpan.name, equals('GET /orders'));
        expect(rootSpan.status, equals(SpanStatusCode.ok));

        final dbSpan = exporter.spans.firstWhere(
          (s) => s.name == 'DB SELECT orders',
        );
        expect(dbSpan.parentSpanId, equals(rootSpan.spanId));
        expect(dbSpan.kind, equals(SpanKind.client));
        expect(dbSpan.attributes['db.rows'], equals(5));
      },
    );

    test(
      'OtlpHttpSpanExporter sends OTLP JSON ExportTraceServiceRequest',
      () async {
        final receivedPayloads = <Map<String, dynamic>>[];
        final collector = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        collector.listen((HttpRequest req) async {
          final body = await utf8.decodeStream(req);
          receivedPayloads.add(jsonDecode(body) as Map<String, dynamic>);
          req.response
            ..statusCode = 200
            ..write('{}');
          await req.response.close();
        });

        final exporter = OtlpHttpSpanExporter(
          endpoint: Uri.parse('http://127.0.0.1:${collector.port}/v1/traces'),
          serviceName: 'khadem-orders',
          serviceVersion: '2.4.0',
        );
        final tracer = Tracer(exporter: exporter);

        try {
          await tracer.trace<void>('checkout', (span) async {
            span.setAttribute('cart.items', 3);
          });
          await tracer.shutdown();

          expect(receivedPayloads, hasLength(1));
          final resourceSpans =
              receivedPayloads.first['resourceSpans']! as List<dynamic>;
          expect(resourceSpans, isNotEmpty);
          final firstResource =
              (resourceSpans.first as Map<String, dynamic>)['resource']!
                  as Map<String, dynamic>;
          final resourceAttrs = firstResource['attributes']! as List<dynamic>;
          expect(
            resourceAttrs.any(
              (a) =>
                  (a as Map<String, dynamic>)['key'] == 'service.name' &&
                  (a['value'] as Map<String, dynamic>)['stringValue'] ==
                      'khadem-orders',
            ),
            isTrue,
          );
        } finally {
          await collector.close(force: true);
        }
      },
    );
  });

  group('Prometheus Metrics & Kubernetes Health Probes', () {
    test(
      'renders valid Prometheus 0.0.4 exposition text for counters, gauges, histograms',
      () {
        final registry = MetricsRegistry(includeProcessMetrics: false);
        final reqCounter = registry.counter(
          'jobs_processed_total',
          help: 'Processed jobs count',
        );
        reqCounter.inc(2, <String, String>{'queue': 'default'});

        final queueDepth = registry.gauge(
          'queue_depth',
          help: 'Pending jobs in queue',
        );
        queueDepth.set(5, <String, String>{'queue': 'default'});

        final latency = registry.histogram(
          'job_duration_seconds',
          help: 'Job execution latency',
          buckets: <double>[0.1, 0.5, 1.0],
        );
        latency.observe(0.25, <String, String>{'queue': 'default'});

        final text = registry.renderPrometheus();
        expect(text, contains('# TYPE jobs_processed_total counter'));
        expect(text, contains('jobs_processed_total{queue="default"} 2'));
        expect(text, contains('# TYPE queue_depth gauge'));
        expect(text, contains('queue_depth{queue="default"} 5'));
        expect(text, contains('# TYPE job_duration_seconds histogram'));
        expect(
          text,
          contains('job_duration_seconds_bucket{le="0.5",queue="default"} 1'),
        );
        expect(
          text,
          contains('job_duration_seconds_bucket{le="+Inf",queue="default"} 1'),
        );
        expect(text, contains('job_duration_seconds_count{queue="default"} 1'));
      },
    );

    test(
      'HealthCheckManager evaluates liveness, readiness, timeouts, and DB/Cache probes',
      () async {
        final sqliteDb = SQLiteConnection(<String, dynamic>{
          'database': ':memory:',
        });
        await sqliteDb.connect();
        final cache = _InMemoryHealthCache();

        final manager = HealthCheckManager()
          ..registerCallback(
            'loop',
            () => const HealthCheckResult.healthy(message: 'Event loop alive'),
            probe: HealthProbeKind.liveness,
          )
          ..register(DatabaseHealthCheck(connection: () => sqliteDb))
          ..register(CacheHealthCheck(cache: () => cache));

        final live = await manager.checkLiveness();
        expect(live.isOk, isTrue);
        expect(live.httpStatusCode, equals(200));
        expect(live.checks.keys, equals(<String>['loop']));

        final ready = await manager.checkReadiness();
        expect(ready.isOk, isTrue);
        expect(ready.httpStatusCode, equals(200));
        expect(ready.checks.keys, containsAll(<String>['database', 'cache']));

        manager.registerCallback('slow_dependency', () async {
          await Future<void>.delayed(const Duration(milliseconds: 80));
          return const HealthCheckResult.healthy();
        }, timeout: const Duration(milliseconds: 10));

        final failingReady = await manager.checkReadiness();
        expect(failingReady.isOk, isFalse);
        expect(failingReady.httpStatusCode, equals(503));
        expect(
          failingReady.checks['slow_dependency']?.status,
          equals(HealthStatus.unhealthy),
        );
        await sqliteDb.disconnect();
      },
    );

    test(
      'serves RequestId, Tracing, Metrics, /metrics, and /health over HTTP',
      () async {
        final exporter = InMemorySpanExporter();
        final tracer = Tracer(exporter: exporter);
        final registry = MetricsRegistry();
        final health = HealthCheckManager()
          ..registerCallback(
            'app',
            () => const HealthCheckResult.healthy(message: 'ready'),
          );

        final server = Server();
        server.applyMiddleware(<Middleware>[
          RequestIdMiddleware(),
          TracingMiddleware(
            tracer: tracer,
            excludedPrefixes: const <String>['/metrics', '/health'],
          ),
          MetricsMiddleware(registry: registry),
        ]);

        server.injectRoutes((router) {
          router.get('/hello', (Request req, Response res) async {
            const formatter = JsonLogFormatter();
            final structuredLog = formatter.format(
              LogLevel.info,
              'Saying hello',
            );
            res.sendJson(<String, Object?>{
              'request_id': req.attribute<String>('request_id'),
              'trace_id': req.attribute<String>('trace_id'),
              'log': jsonDecode(structuredLog),
            });
          });

          router.serveMetrics(registry: registry);
          router.serveHealth(manager: health);
        });

        final listening = Completer<int>();
        unawaited(
          server.start(
            port: 0,
            host: InternetAddress.loopbackIPv4.address,
            handleSignals: false,
            onListening: (int port) {
              if (!listening.isCompleted) listening.complete(port);
            },
          ),
        );

        final port = await listening.future;
        final client = HttpClient();

        try {
          // 1. Hit instrumented endpoint with incoming request ID & traceparent
          final req = await client.get(
            InternetAddress.loopbackIPv4.address,
            port,
            '/hello',
          );
          req.headers.set('X-Request-Id', 'client-corr-42');
          req.headers.set(
            'traceparent',
            '00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01',
          );
          final res = await req.close();
          expect(res.statusCode, equals(200));
          expect(res.headers.value('X-Request-Id'), equals('client-corr-42'));
          expect(
            res.headers.value('traceparent'),
            startsWith('00-4bf92f3577b34da6a3ce929d0e0e4736-'),
          );

          final payload =
              jsonDecode(await utf8.decodeStream(res)) as Map<String, dynamic>;
          expect(payload['request_id'], equals('client-corr-42'));
          expect(
            payload['trace_id'],
            equals('4bf92f3577b34da6a3ce929d0e0e4736'),
          );
          final logMap = payload['log']! as Map<String, dynamic>;
          expect(logMap['request_id'], equals('client-corr-42'));
          expect(
            logMap['trace_id'],
            equals('4bf92f3577b34da6a3ce929d0e0e4736'),
          );

          await tracer.flush();
          expect(exporter.spans, hasLength(1));
          expect(
            exporter.spans.first.attributes['http.response.status_code'],
            equals(200),
          );

          // 2. Hit /metrics Prometheus endpoint
          final metricsReq = await client.get(
            InternetAddress.loopbackIPv4.address,
            port,
            '/metrics',
          );
          final metricsRes = await metricsReq.close();
          expect(metricsRes.statusCode, equals(200));
          final metricsBody = await utf8.decodeStream(metricsRes);
          expect(
            metricsBody,
            contains(
              'http_requests_total{method="GET",path="/hello",status="200"} 1',
            ),
          );
          expect(metricsBody, contains('khadem_process_uptime_seconds'));

          // 3. Hit /health/ready endpoint
          final readyReq = await client.get(
            InternetAddress.loopbackIPv4.address,
            port,
            '/health/ready',
          );
          final readyRes = await readyReq.close();
          expect(readyRes.statusCode, equals(200));
          final readyJson =
              jsonDecode(await utf8.decodeStream(readyRes))
                  as Map<String, dynamic>;
          expect(readyJson['status'], equals('healthy'));
        } finally {
          client.close(force: true);
          await server.gracefulStop();
        }
      },
    );
  });
}
