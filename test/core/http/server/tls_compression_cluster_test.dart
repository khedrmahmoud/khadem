import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:khadem/container.dart';
import 'package:khadem/contracts.dart';
import 'package:khadem/http.dart';
import 'package:khadem/khadem.dart';
import 'package:khadem/support.dart';
import 'package:test/test.dart';

void _configureClusterWorker(Server server) {
  server.applyMiddleware(<Middleware>[CompressionMiddleware(minLength: 64)]);
  server.injectRoutes((router) {
    router.get('/health', (Request req, Response res) async {
      res.sendJson(<String, Object?>{
        'status': 'ok',
        'payload': List<String>.filled(20, 'khadem').join('-'),
      });
    });
    router.get('/slow', (Request req, Response res) async {
      await Future<void>.delayed(const Duration(milliseconds: 120));
      res.sendJson(<String, Object?>{'completed': true});
    });
  });
}

Future<({String certPath, String keyPath})> _createSelfSignedCert(
  Directory tempDir,
) async {
  final certPath = '${tempDir.path}${Platform.pathSeparator}cert.pem';
  final keyPath = '${tempDir.path}${Platform.pathSeparator}key.pem';

  final result = await Process.run('openssl', <String>[
    'req',
    '-x509',
    '-newkey',
    'rsa:2048',
    '-keyout',
    keyPath,
    '-out',
    certPath,
    '-days',
    '7',
    '-nodes',
    '-subj',
    '/CN=127.0.0.1',
  ]);

  if (result.exitCode != 0) {
    throw ProcessException(
      'openssl',
      const <String>['req', '-x509'],
      'Failed to generate ephemeral TLS cert: ${result.stderr}',
      result.exitCode,
    );
  }

  return (certPath: certPath, keyPath: keyPath);
}

void main() {
  setUp(() async {
    final container = ServiceContainer();
    await Khadem.use(container);
    CoreServiceProvider().register(container);
  });

  group('TlsConfig & HTTPS Server', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('khadem_tls_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('validates missing sources and non-existent file paths', () {
      expect(() => const TlsConfig().validate(), throwsArgumentError);
      expect(
        () => const TlsConfig(certificateChainBytes: <int>[1, 2, 3]).validate(),
        throwsArgumentError,
      );
      expect(
        () => TlsConfig.fromFiles(
          certificateChainPath: '${tempDir.path}/missing_cert.pem',
          privateKeyPath: '${tempDir.path}/missing_key.pem',
        ).validate(),
        throwsA(isA<FileSystemException>()),
      );
    });

    test('binds HTTPS server via TlsConfig and serves TLS traffic', () async {
      final creds = await _createSelfSignedCert(tempDir);
      final tlsConfig = TlsConfig.fromFiles(
        certificateChainPath: creds.certPath,
        privateKeyPath: creds.keyPath,
      );

      final server = Server();
      server.injectRoutes((router) {
        router.get('/secure-ping', (Request req, Response res) async {
          res.sendJson(<String, Object?>{
            'secure': req.isSecure,
            'scheme': 'https',
          });
        });
      });

      final listening = Completer<int>();
      unawaited(
        server.start(
          port: 0,
          host: InternetAddress.loopbackIPv4.address,
          tls: tlsConfig,
          handleSignals: false,
          onListening: (int port) {
            if (!listening.isCompleted) listening.complete(port);
          },
        ),
      );

      final boundPort = await listening.future;
      expect(server.isListening, isTrue);
      expect(server.isSecure, isTrue);
      expect(server.port, equals(boundPort));

      final client = HttpClient()
        ..badCertificateCallback =
            (X509Certificate cert, String host, int port) => true;

      try {
        final request = await client.getUrl(
          Uri.parse('https://127.0.0.1:$boundPort/secure-ping'),
        );
        final response = await request.close();
        expect(response.statusCode, equals(200));

        final body = await utf8.decodeStream(response);
        final decoded = jsonDecode(body) as Map<String, dynamic>;
        expect(decoded['secure'], isTrue);
      } finally {
        client.close(force: true);
        await server.gracefulStop();
      }
    });
  });

  group('CompressionMiddleware', () {
    test('negotiates Accept-Encoding q-values deterministically', () {
      expect(
        CompressionMiddleware.negotiateEncoding('gzip;q=0.4, deflate;q=0.9'),
        equals(ResponseCompressionCodec.deflate),
      );
      expect(
        CompressionMiddleware.negotiateEncoding('br, gzip;q=0.8'),
        equals(ResponseCompressionCodec.gzip),
      );
      expect(
        CompressionMiddleware.negotiateEncoding('gzip;q=0, identity;q=1.0'),
        isNull,
      );
      expect(CompressionMiddleware.negotiateEncoding(null), isNull);
    });

    test(
      'compresses buffered and streamed responses respecting thresholds',
      () async {
        final server = Server();
        server.configure(autoCompress: false);
        server.applyMiddleware(<Middleware>[
          CompressionMiddleware(minLength: 80),
        ]);

        server.injectRoutes((router) {
          router.get('/small', (Request req, Response res) async {
            res.send('tiny');
          });
          router.get('/large', (Request req, Response res) async {
            res.sendJson(<String, Object?>{
              'items': List<String>.filled(40, 'compression-payload'),
            });
          });
          router.get('/no-transform', (Request req, Response res) async {
            res.header('Cache-Control', 'no-transform');
            res.send('x' * 200);
          });
          router.get('/binary', (Request req, Response res) async {
            res.body.sendBytes(List<int>.filled(256, 7));
          });
          router.get('/stream', (Request req, Response res) async {
            final stream = Stream<String>.fromIterable(<String>[
              'chunk-1-' * 20,
              'chunk-2-' * 20,
            ]);
            await res.body.stream<String>(
              stream,
              contentType: 'text/plain; charset=utf-8',
            );
          });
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
        final client = HttpClient()..autoUncompress = false;

        Future<({int status, HttpHeaders headers, List<int> bytes})> fetchRaw(
          String path, {
          String acceptEncoding = 'gzip, deflate',
        }) async {
          final req = await client.get(
            InternetAddress.loopbackIPv4.address,
            port,
            path,
          );
          req.headers.set('Accept-Encoding', acceptEncoding);
          final res = await req.close();
          final chunks = await res.fold<List<int>>(
            <int>[],
            (List<int> acc, List<int> chunk) => acc..addAll(chunk),
          );
          return (status: res.statusCode, headers: res.headers, bytes: chunks);
        }

        try {
          // Below minLength -> uncompressed with Vary: Accept-Encoding
          final small = await fetchRaw('/small');
          expect(small.status, equals(200));
          expect(small.headers.value('Content-Encoding'), isNull);
          expect(small.headers.value('Vary'), contains('Accept-Encoding'));
          expect(utf8.decode(small.bytes), equals('tiny'));

          // Above minLength -> gzip compressed
          final largeGzip = await fetchRaw('/large', acceptEncoding: 'gzip');
          expect(largeGzip.status, equals(200));
          expect(largeGzip.headers.value('Content-Encoding'), equals('gzip'));
          final decompressedGzip = utf8.decode(gzip.decode(largeGzip.bytes));
          expect(
            (jsonDecode(decompressedGzip) as Map<String, dynamic>)['items'],
            hasLength(40),
          );

          // Deflate preferred via q-value
          final largeDeflate = await fetchRaw(
            '/large',
            acceptEncoding: 'gzip;q=0.2, deflate;q=0.9',
          );
          expect(largeDeflate.status, equals(200));
          expect(
            largeDeflate.headers.value('Content-Encoding'),
            equals('deflate'),
          );
          final decompressedDeflate = utf8.decode(
            zlib.decode(largeDeflate.bytes),
          );
          expect(
            (jsonDecode(decompressedDeflate) as Map<String, dynamic>)['items'],
            hasLength(40),
          );

          // Cache-Control: no-transform skips compression
          final noTransform = await fetchRaw('/no-transform');
          expect(noTransform.headers.value('Content-Encoding'), isNull);
          expect(utf8.decode(noTransform.bytes), equals('x' * 200));

          // Non-compressible MIME type skips compression
          final binary = await fetchRaw('/binary');
          expect(binary.headers.value('Content-Encoding'), isNull);
          expect(binary.bytes.length, equals(256));

          // Streaming response compresses with gzip
          final streamed = await fetchRaw('/stream', acceptEncoding: 'gzip');
          expect(streamed.status, equals(200));
          expect(streamed.headers.value('Content-Encoding'), equals('gzip'));
          expect(
            utf8.decode(gzip.decode(streamed.bytes)),
            equals(('chunk-1-' * 20) + ('chunk-2-' * 20)),
          );
        } finally {
          client.close(force: true);
          await server.gracefulStop();
        }
      },
    );
  });

  group('Graceful Drain & ServerCluster Rolling Restart', () {
    test('gracefulStop completes in-flight requests before closing', () async {
      final server = Server();
      final requestStarted = Completer<void>();

      server.injectRoutes((router) {
        router.get('/in-flight', (Request req, Response res) async {
          if (!requestStarted.isCompleted) requestStarted.complete();
          await Future<void>.delayed(const Duration(milliseconds: 120));
          res.sendJson(<String, Object?>{'finished': true});
        });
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
        final responseFuture = client
            .get(InternetAddress.loopbackIPv4.address, port, '/in-flight')
            .then((HttpClientRequest req) => req.close())
            .then((HttpClientResponse res) async {
              final body = await utf8.decodeStream(res);
              return (status: res.statusCode, body: body);
            });

        await requestStarted.future;
        final stopFuture = server.gracefulStop(
          drainTimeout: const Duration(seconds: 5),
        );

        final result = await responseFuture;
        await stopFuture;

        expect(result.status, equals(200));
        expect(
          (jsonDecode(result.body) as Map<String, dynamic>)['finished'],
          isTrue,
        );
        expect(server.isListening, isFalse);
      } finally {
        client.close(force: true);
      }
    });

    test(
      'ServerCluster performs zero-downtime rollingRestart across isolates',
      () async {
        final cluster = ServerCluster(
          port: 0,
          host: InternetAddress.loopbackIPv4.address,
          instances: 2,
          drainTimeout: const Duration(seconds: 5),
          onInit: _configureClusterWorker,
        );

        await cluster.start();
        expect(cluster.isRunning, isTrue);
        expect(cluster.workerCount, equals(2));
        final port = cluster.boundPort!;
        expect(port, greaterThan(0));

        final client = HttpClient();

        try {
          // Verify baseline health + gzip compression inside cluster worker
          final req = await client.get(
            InternetAddress.loopbackIPv4.address,
            port,
            '/health',
          );
          req.persistentConnection = false;
          final res = await req.close();
          expect(res.statusCode, equals(200));
          final json =
              jsonDecode(await utf8.decodeStream(res)) as Map<String, dynamic>;
          expect(json['status'], equals('ok'));

          // Fire slow in-flight requests handled by the initial workers, then trigger rollingRestart().
          Future<({int status, Map<String, dynamic> body})> sendJsonGet(
            String path,
          ) async {
            final r = await client.get(
              InternetAddress.loopbackIPv4.address,
              port,
              path,
            );
            r.persistentConnection = false;
            final resp = await r.close();
            final decoded =
                jsonDecode(await utf8.decodeStream(resp))
                    as Map<String, dynamic>;
            return (status: resp.statusCode, body: decoded);
          }

          final inFlightFutures = List.generate(4, (_) => sendJsonGet('/slow'));

          // Allow TCP requests to reach worker handlers before draining old isolates.
          await Future<void>.delayed(const Duration(milliseconds: 30));
          await cluster.rollingRestart();

          final inFlightResults = await Future.wait(inFlightFutures);
          for (final item in inFlightResults) {
            expect(item.status, equals(200));
            expect(item.body['completed'], isTrue);
          }

          // Immediately burst concurrent requests against replacement workers (0ms gap).
          final postRestartResults = await Future.wait(
            List.generate(10, (_) => sendJsonGet('/health')),
          );
          for (final item in postRestartResults) {
            expect(item.status, equals(200));
            expect(item.body['status'], equals('ok'));
          }
          expect(cluster.workerCount, equals(2));
        } finally {
          client.close(force: true);
          await cluster.stop();
          expect(cluster.isRunning, isFalse);
          expect(cluster.workerCount, equals(0));
        }
      },
    );
  });
}
