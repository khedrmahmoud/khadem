import 'dart:io';

import 'package:khadem/contracts.dart';
import 'package:khadem/http.dart';
import 'package:khadem/support.dart';
import 'package:test/test.dart';

class _NoopResponse implements ResponseContract {
  @override
  bool get sent => false;

  @override
  int get statusCode => 200;

  @override
  ResponseContract status(int code) => this;

  @override
  ResponseContract setStatusCode(int code) => this;

  @override
  ResponseContract header(String name, String value) => this;

  @override
  ResponseContract withHeaders(Map<String, String> headers) => this;

  @override
  ResponseContract cors({
    String? allowOrigin,
    String? allowMethods,
    String? allowHeaders,
    String? exposeHeaders,
    bool allowCredentials = false,
    int? maxAge,
  }) => this;

  @override
  ResponseContract security({
    bool enableHsts = true,
    bool enableCsp = true,
    bool enableXFrameOptions = true,
    bool enableXContentTypeOptions = true,
    String? cspPolicy,
  }) => this;

  @override
  void send(String text) {}

  @override
  void sendJson(dynamic data) {}

  @override
  void json(dynamic data) {}

  @override
  void empty() {}

  @override
  void problem({
    required String title,
    required int status,
    String? detail,
    String? type,
    String? instance,
    Map<String, dynamic>? extensions,
  }) {}
}

void main() {
  tearDown(() {
    TrustedProxyConfig.global = const TrustedProxyConfig.none();
  });

  group('TrustedProxyConfig CIDR & IP matching', () {
    test('matches exact IPs and IPv4/IPv6 CIDR ranges accurately', () {
      const config = TrustedProxyConfig.privateNetworks();

      expect(config.isTrustedProxy('127.0.0.1'), isTrue);
      expect(config.isTrustedProxy('::1'), isTrue);
      expect(config.isTrustedProxy('10.24.0.5'), isTrue);
      expect(config.isTrustedProxy('172.16.5.1'), isTrue);
      expect(config.isTrustedProxy('172.31.255.254'), isTrue);
      expect(config.isTrustedProxy('172.32.0.1'), isFalse);
      expect(config.isTrustedProxy('192.168.1.42'), isTrue);
      expect(config.isTrustedProxy('fc00::1'), isTrue);
      expect(config.isTrustedProxy('8.8.8.8'), isFalse);
      expect(config.isTrustedProxy('not-an-ip'), isFalse);
    });

    test('TrustedProxyConfig.none rejects all proxies', () {
      const config = TrustedProxyConfig.none();
      expect(config.isTrustedProxy('127.0.0.1'), isFalse);
      expect(config.isTrustedProxy('10.0.0.1'), isFalse);
    });
  });

  group('TrustedProxyResolver adversarial spoofing protection', () {
    test('ignores forwarded headers when remote peer is untrusted', () {
      const config = TrustedProxyConfig.loopback();

      final ip = TrustedProxyResolver.resolveClientIp(
        remoteIp: '198.51.100.77',
        config: config,
        forwardedFor: '127.0.0.1, 203.0.113.9',
        realIp: '10.0.0.1',
      );
      final proto = TrustedProxyResolver.resolveForwardedProto(
        remoteIp: '198.51.100.77',
        config: config,
        forwardedProto: 'https',
      );

      expect(ip, equals('198.51.100.77'));
      expect(proto, isNull);
    });

    test(
      'walks X-Forwarded-For right-to-left to defeat spoofed client prefix',
      () {
        const config = TrustedProxyConfig.privateNetworks();

        // Attacker sent "X-Forwarded-For: 9.9.9.9"; outer proxy saw 203.0.113.42
        // and internal load balancer 10.0.0.5 forwarded the chain.
        final ip = TrustedProxyResolver.resolveClientIp(
          remoteIp: '10.0.0.2',
          config: config,
          forwardedFor: '9.9.9.9, invalid-ip, 203.0.113.42, 10.0.0.5',
        );

        expect(ip, equals('203.0.113.42'));
      },
    );

    test('rejects unsafe X-Forwarded-Proto and X-Forwarded-Host payloads', () {
      const config = TrustedProxyConfig.loopback(trustForwardedHost: true);

      expect(
        TrustedProxyResolver.resolveForwardedProto(
          remoteIp: '127.0.0.1',
          config: config,
          forwardedProto: 'javascript',
        ),
        isNull,
      );
      expect(
        TrustedProxyResolver.resolveForwardedHost(
          remoteIp: '127.0.0.1',
          config: config,
          forwardedHost: 'evil.com/path?x=1',
        ),
        isNull,
      );
      expect(
        TrustedProxyResolver.resolveForwardedHost(
          remoteIp: '127.0.0.1',
          config: config,
          forwardedHost: 'api.khadem.dev:8443',
        ),
        equals('api.khadem.dev:8443'),
      );
    });
  });

  group('RequestMetadata & TrustedProxyMiddleware integration', () {
    test(
      'fails closed by default and ignores spoofed X-Forwarded-For',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        late String capturedIp;
        late String capturedRemoteIp;
        late bool capturedSecure;

        server.listen((HttpRequest rawReq) async {
          final req = Request(rawReq);
          capturedIp = req.ip;
          capturedRemoteIp = req.remoteIp;
          capturedSecure = req.isSecure;
          rawReq.response.statusCode = 200;
          await rawReq.response.close();
        });

        final client = HttpClient();
        try {
          final req = await client.get('127.0.0.1', server.port, '/check');
          req.headers.set('X-Forwarded-For', '8.8.8.8');
          req.headers.set('X-Forwarded-Proto', 'https');
          final res = await req.close();
          await res.drain<void>();
        } finally {
          client.close(force: true);
          await server.close(force: true);
        }

        expect(capturedRemoteIp, equals('127.0.0.1'));
        expect(capturedIp, equals('127.0.0.1'));
        expect(capturedSecure, isFalse);
      },
    );

    test(
      'TrustedProxyMiddleware resolves verified client IP and HTTPS',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final middleware = TrustedProxyMiddleware.loopback();
        late String capturedIp;
        late String capturedRemoteIp;
        late bool capturedSecure;

        server.listen((HttpRequest rawReq) async {
          final req = Request(rawReq);
          await middleware.handler(req, _NoopResponse(), () async {
            capturedIp = req.ip;
            capturedRemoteIp = req.remoteIp;
            capturedSecure = req.isSecure;
          });
          rawReq.response.statusCode = 200;
          await rawReq.response.close();
        });

        final client = HttpClient();
        try {
          final req = await client.get('127.0.0.1', server.port, '/check');
          req.headers.set(
            'X-Forwarded-For',
            '1.1.1.1, 203.0.113.55, 127.0.0.1',
          );
          req.headers.set('X-Forwarded-Proto', 'https');
          final res = await req.close();
          await res.drain<void>();
        } finally {
          client.close(force: true);
          await server.close(force: true);
        }

        expect(capturedRemoteIp, equals('127.0.0.1'));
        expect(capturedIp, equals('203.0.113.55'));
        expect(capturedSecure, isTrue);
      },
    );
  });
}
