import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;

import 'package:khadem/auth.dart';
import 'package:khadem/cache.dart';
import 'package:khadem/container.dart';
import 'package:khadem/contracts.dart';
import 'package:khadem/http.dart';
import 'package:khadem/khadem.dart';
import 'package:khadem/routing.dart';
import 'package:khadem/support.dart';
import 'package:test/test.dart';

class _Article {
  final int id;
  final int ownerId;

  const _Article(this.id, this.ownerId);
}

class _ArticlePolicy extends Policy<_Article> {
  @override
  Map<String, PolicyAbilityHandler<_Article>> get abilities => {
    'update': (user, article) {
      if (user is Map<String, dynamic> && article != null) {
        return user['id'] == article.ownerId;
      }
      return false;
    },
  };
}

class _InMemoryAuthConfig implements AuthConfig {
  final Map<String, Map<String, dynamic>> _providers;
  final Map<String, Map<String, dynamic>> _drivers;

  _InMemoryAuthConfig(String secret)
    : _providers = {
        'users': {
          'driver': 'jwt',
          'table': 'users',
          'primary_key': 'id',
          'jwt_secret': secret,
        },
      },
      _drivers = {
        'jwt': {'jwt_secret': secret},
      };

  @override
  Map<String, dynamic> getProvider(String providerKey) =>
      _providers[providerKey] ?? {};

  @override
  List<Map<String, dynamic>> getProvidersForGuard(String guardName) => [
    _providers['users']!,
  ];

  @override
  List<String> getAllProviderKeys() => _providers.keys.toList();

  @override
  Map<String, dynamic> getGuard(String guardName) => {
    'driver': 'jwt',
    'provider': 'users',
  };

  @override
  Map<String, dynamic> getDriver(String driverName) =>
      _drivers[driverName] ?? {};

  @override
  String getDefaultGuard() => 'api';

  @override
  String getDefaultProvider() => 'users';

  @override
  T getOrDefault<T>(String key, T defaultValue) => defaultValue;

  @override
  bool hasProvider(String providerKey) => _providers.containsKey(providerKey);

  @override
  bool hasGuard(String guardName) => guardName == 'api';
}

class _InMemoryAuthRepository implements AuthRepository {
  final Map<dynamic, Map<String, dynamic>> users;

  _InMemoryAuthRepository(this.users);

  @override
  Future<Map<String, dynamic>?> findUserByCredentials(
    Map<String, dynamic> credentials,
    List<String> fields,
    String table,
  ) async => null;

  @override
  Future<Map<String, dynamic>?> findUserById(
    dynamic id,
    String table,
    String primaryKey,
  ) async => users[id];

  @override
  Future<Map<String, dynamic>> storeToken(
    Map<String, dynamic> tokenData,
  ) async => tokenData;

  @override
  Future<Map<String, dynamic>?> findToken(String token) async => null;

  @override
  Future<int> deleteToken(String token) async => 0;

  @override
  Future<int> deleteUserTokens(
    dynamic userId, {
    String? guard,
    Map<String, dynamic>? filter,
  }) async => 0;

  @override
  Future<int> cleanupExpiredTokens() async => 0;

  @override
  Future<List<Map<String, dynamic>>> findTokensByUser(
    dynamic userId, [
    String? guard,
  ]) async => const [];

  Future<List<Map<String, dynamic>>> findTokensByPrefix(
    String prefix, {
    String? type,
    String? guard,
  }) async => const [];
}

class _InMemoryTokenService implements TokenService {
  final Map<String, Map<String, dynamic>> _active = {};
  final Map<String, Map<String, dynamic>> _blacklisted = {};

  @override
  Future<Map<String, dynamic>> storeToken(
    Map<String, dynamic> tokenData,
  ) async {
    _active[tokenData['token'] as String] = Map<String, dynamic>.from(
      tokenData,
    );
    return tokenData;
  }

  @override
  Future<Map<String, dynamic>?> findToken(String token) async {
    return _active[token] ?? _blacklisted[token];
  }

  @override
  Future<List<Map<String, dynamic>>> findTokensByUser(
    dynamic userId, [
    String? guard,
  ]) async {
    return _active.values
        .where(
          (t) =>
              t['tokenable_id'] == userId &&
              (guard == null || t['guard'] == guard),
        )
        .toList();
  }

  @override
  Future<int> deleteToken(String token) async {
    return _active.remove(token) != null ? 1 : 0;
  }

  @override
  Future<int> deleteUserTokens(
    dynamic userId, {
    String? guard,
    Map<String, dynamic>? filter,
  }) async {
    var removed = 0;
    _active.removeWhere((_, t) {
      final matches =
          t['tokenable_id'] == userId && (guard == null || t['guard'] == guard);
      if (matches) removed++;
      return matches;
    });
    return removed;
  }

  @override
  Future<List<Map<String, dynamic>>> findTokensBySession(
    String sessionId, [
    String? guard,
    String? type,
  ]) async {
    final prefix = '$sessionId::';
    return _active.values
        .where(
          (t) =>
              (t['token'] as String).startsWith(prefix) &&
              (guard == null || t['guard'] == guard) &&
              (type == null || t['type'] == type),
        )
        .toList();
  }

  @override
  Future<int> invalidateSession(String sessionId, [String? guard]) async {
    final prefix = '$sessionId::';
    var removed = 0;
    _active.removeWhere((token, t) {
      final matches =
          token.startsWith(prefix) && (guard == null || t['guard'] == guard);
      if (matches) removed++;
      return matches;
    });
    return removed;
  }

  @override
  Future<int> cleanupExpiredTokens() async => 0;

  @override
  Future<Map<String, dynamic>> blacklistToken(
    Map<String, dynamic> tokenData,
  ) async {
    final entry = Map<String, dynamic>.from(tokenData)..['type'] = 'blacklist';
    _blacklisted[entry['token'] as String] = entry;
    return entry;
  }

  @override
  Future<bool> isTokenBlacklisted(String token) async {
    return _blacklisted.containsKey(token);
  }
}

Future<int> _findFreePort() async {
  final socket = await io.ServerSocket.bind(io.InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

Future<void> _waitForPort(int port) async {
  for (var i = 0; i < 30; i++) {
    try {
      final conn = await io.Socket.connect(
        io.InternetAddress.loopbackIPv4,
        port,
        timeout: const Duration(milliseconds: 100),
      );
      await conn.close();
      return;
    } on io.SocketException {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }
  throw StateError('Server did not start listening on port $port in time.');
}

void main() {
  group('Khadem v2.2 Security End-to-End Integration', () {
    late Server server;
    late int port;
    late MemoryCacheDriver cacheDriver;
    late io.HttpClient client;
    late JWTDriver jwtDriver;
    late _InMemoryTokenService tokenService;
    late _InMemoryAuthRepository authRepo;
    late String passwordHash;
    late String totpSecret;
    late List<String> recoveryHashes;

    const totp = TotpService();
    const jwtSecret =
        'super_secure_e2e_jwt_secret_key_with_64_plus_characters!';

    setUp(() async {
      Gate.reset();
      Gate.policy<_Article>(_ArticlePolicy());

      final container = ServiceContainer();
      await Khadem.use(container);
      CoreServiceProvider().register(container);
      Khadem.env.set('APP_ENV', 'production');
      Khadem.env.set('APP_DEBUG', 'false');
      Khadem.env.set('JWT_SECRET', jwtSecret);
      Khadem.verifyProductionSecurity();

      // User enrollment: PBKDF2 password + TOTP MFA + recovery codes
      passwordHash = HashHelper.hash('StrongPass!2026', iterations: 10000);
      totpSecret = totp.generateSecret();
      final recoveryCodes = totp.generateRecoveryCodes(count: 4);
      recoveryHashes = recoveryCodes.map(totp.hashRecoveryCode).toList();

      tokenService = _InMemoryTokenService();
      authRepo = _InMemoryAuthRepository({
        7: {
          'id': 7,
          'email': 'owner@khadem.dev',
          'name': 'Owner',
          'password': passwordHash,
        },
        99: {
          'id': 99,
          'email': 'other@khadem.dev',
          'name': 'Other',
          'password': passwordHash,
        },
      });
      jwtDriver = JWTDriver.fromConfig(
        _InMemoryAuthConfig(jwtSecret),
        'users',
        tokenService: tokenService,
        authRepository: authRepo,
      );

      cacheDriver = MemoryCacheDriver();
      final rateStore = CacheRateLimitStore.driver(cacheDriver);
      final articles = <int, _Article>{1: const _Article(1, 7)};

      server = Server();
      server.applyMiddleware([
        TrustedProxyMiddleware.loopback(),
        SecurityHeadersMiddleware(contentSecurityPolicy: "default-src 'self'"),
        DistributedRateLimitMiddleware(
          store: rateStore,
          maxRequests: 4,
          skip: (req) => req.path == '/health',
        ),
        CsrfMiddleware(secureCookie: false, excludedPaths: ['/api/auth/*']),
      ]);

      server.injectRoutes((Router router) {
        router.get('/health', (req, res) async {
          res.cookie('session_id', 'sess-123', secure: false);
          res.sendJson({
            'ok': true,
            'ip': req.ip,
            'remote_ip': req.remoteIp,
            'is_secure': req.isSecure,
          });
        });

        router.post('/api/auth/login', (req, res) async {
          final body = await req.body;
          final email = body['email'] as String? ?? '';
          final password = body['password'] as String? ?? '';
          final otpCode = body['otp'] as String? ?? '';

          final userRecord = authRepo.users.values
              .cast<Map<String, dynamic>?>()
              .firstWhere((u) => u?['email'] == email, orElse: () => null);
          if (userRecord == null ||
              !HashHelper.verify(password, userRecord['password'] as String)) {
            res.status(401).sendJson({'error': 'Invalid credentials'});
            return;
          }

          final validTotp = totp.verifyCode(totpSecret, otpCode);
          final recoveryIdx = totp.verifyRecoveryCode(otpCode, recoveryHashes);
          if (!validTotp && recoveryIdx < 0) {
            res.status(401).sendJson({'error': 'Invalid MFA code'});
            return;
          }

          final user = DatabaseAuthenticatable(userRecord, primaryKey: 'id');
          final tokens = await jwtDriver.generateTokens(user);
          res.sendJson(tokens.toMap());
        });

        router.post('/api/auth/refresh', (req, res) async {
          final body = await req.body;
          final rt = body['refresh_token'] as String? ?? '';
          try {
            final tokens = await jwtDriver.refreshToken(rt);
            res.sendJson(tokens.toMap());
          } on AuthException catch (e) {
            res.status(401).sendJson({'error': e.message});
          }
        });

        // Route protected by AuthorizeMiddleware (fail-closed 401/403)
        Gate.define(
          'admin.access',
          (user, [_]) => Gate.userMap(user)?['role'] == 'admin',
        );
        final headerAuthMiddleware = Middleware((req, res, next) async {
          final authHeader = req.header('authorization') ?? '';
          if (authHeader.startsWith('Bearer ')) {
            final jwtUser = await jwtDriver.verifyToken(
              authHeader.substring(7),
            );
            req.setUser({
              ...jwtUser.toAuthArray(),
              'role': jwtUser.getAuthIdentifier() == 7 ? 'admin' : 'member',
            });
          }
          await next();
        }, priority: MiddlewarePriority.auth);

        router.get(
          '/admin/panel',
          (req, res) async {
            res.sendJson({'panel': 'ok'});
          },
          middleware: [
            headerAuthMiddleware,
            AuthorizeMiddleware('admin.access'),
          ],
        );

        // Route protected by CSRF (inherited) + Gate.authorize inside handler
        router.post('/articles/update', (req, res) async {
          final authHeader = req.header('authorization') ?? '';
          if (!authHeader.startsWith('Bearer ')) {
            res.status(401).sendJson({'error': 'Missing Bearer token'});
            return;
          }
          final token = authHeader.substring(7);
          final user = await jwtDriver.verifyToken(token);
          await Gate.authorize(user.toAuthArray(), 'update', articles[1]);
          res.sendJson({'updated': true});
        });
      });

      port = await _findFreePort();
      unawaited(server.start(port: port, host: '127.0.0.1'));
      await _waitForPort(port);

      client = io.HttpClient();
    });

    tearDown(() async {
      client.close(force: true);
      await server.stop();
      cacheDriver.dispose();
    });

    test(
      'full HTTP lifecycle: proxy resolution, OWASP headers, dual cookies, CSRF, rate limit, MFA, JWT rotation, and Gate policy',
      () async {
        // 1. GET /health via trusted loopback proxy with spoofed XFF prefix
        final healthReq = await client.get('127.0.0.1', port, '/health');
        healthReq.headers.set(
          'X-Forwarded-For',
          '9.9.9.9, 198.51.100.10, 127.0.0.1',
        );
        healthReq.headers.set('X-Forwarded-Proto', 'https');
        final healthRes = await healthReq.close();
        final healthBody =
            jsonDecode(await utf8.decoder.bind(healthRes).join())
                as Map<String, dynamic>;

        expect(healthRes.statusCode, equals(200));
        expect(healthBody['ip'], equals('198.51.100.10'));
        expect(healthBody['remote_ip'], equals('127.0.0.1'));
        expect(healthBody['is_secure'], isTrue);
        expect(
          healthRes.headers.value('x-content-type-options'),
          equals('nosniff'),
        );
        expect(healthRes.headers.value('x-frame-options'), equals('DENY'));
        expect(healthRes.headers.value('x-xss-protection'), equals('0'));
        expect(
          healthRes.headers.value('content-security-policy'),
          equals("default-src 'self'"),
        );

        // Both XSRF-TOKEN (from CsrfMiddleware) AND session_id (from route) exist!
        final cookieNames = healthRes.cookies.map((c) => c.name).toSet();
        expect(cookieNames, containsAll(['XSRF-TOKEN', 'session_id']));
        final xsrfCookie = healthRes.cookies.firstWhere(
          (c) => c.name == 'XSRF-TOKEN',
        );

        // 2. Login as owner with PBKDF2 password + live TOTP MFA code
        final otp = totp.generateCode(totpSecret);
        final loginReq = await client.post(
          '127.0.0.1',
          port,
          '/api/auth/login',
        );
        loginReq.headers.set('X-Forwarded-For', '198.51.100.10');
        loginReq.headers.contentType = io.ContentType.json;
        loginReq.write(
          jsonEncode({
            'email': 'owner@khadem.dev',
            'password': 'StrongPass!2026',
            'otp': otp,
          }),
        );
        final loginRes = await loginReq.close();
        final loginJson =
            jsonDecode(await utf8.decoder.bind(loginRes).join())
                as Map<String, dynamic>;
        expect(loginRes.statusCode, equals(200));
        final ownerAccess = loginJson['access_token'] as String;
        final ownerRefresh1 = loginJson['refresh_token'] as String;

        // 3. POST /articles/update without CSRF token must fail with 403
        final noCsrfReq = await client.post(
          '127.0.0.1',
          port,
          '/articles/update',
        );
        noCsrfReq.headers.set('X-Forwarded-For', '198.51.100.10');
        noCsrfReq.headers.set('Authorization', 'Bearer $ownerAccess');
        final noCsrfRes = await noCsrfReq.close();
        await noCsrfRes.drain<void>();
        expect(noCsrfRes.statusCode, equals(403));

        // 4. POST /articles/update with valid CSRF cookie + header succeeds (200)
        final okReq = await client.post('127.0.0.1', port, '/articles/update');
        okReq.headers.set('X-Forwarded-For', '198.51.100.10');
        okReq.headers.set('Authorization', 'Bearer $ownerAccess');
        okReq.cookies.add(io.Cookie('XSRF-TOKEN', xsrfCookie.value));
        okReq.headers.set('X-XSRF-TOKEN', xsrfCookie.value);
        final okRes = await okReq.close();
        final okBody =
            jsonDecode(await utf8.decoder.bind(okRes).join())
                as Map<String, dynamic>;
        expect(okRes.statusCode, equals(200));
        expect(okBody['updated'], isTrue);

        // 5. Login as non-owner (id=99) via a different resolved client IP (198.51.100.20)
        // and confirm Gate.authorize triggers 403 Problem Details via ExceptionHandler!
        final otherTokens = await jwtDriver.generateTokens(
          DatabaseAuthenticatable(authRepo.users[99]!, primaryKey: 'id'),
        );
        final forbiddenReq = await client.post(
          '127.0.0.1',
          port,
          '/articles/update',
        );
        forbiddenReq.headers.set('X-Forwarded-For', '198.51.100.20');
        forbiddenReq.headers.set(
          'Authorization',
          'Bearer ${otherTokens.accessToken}',
        );
        forbiddenReq.cookies.add(io.Cookie('XSRF-TOKEN', xsrfCookie.value));
        forbiddenReq.headers.set('X-XSRF-TOKEN', xsrfCookie.value);
        final forbiddenRes = await forbiddenReq.close();
        await forbiddenRes.drain<void>();
        expect(forbiddenRes.statusCode, equals(403));

        // 6. Rate-limit enforcement on 198.51.100.10 (maxRequests = 4; we already
        // sent 3 non-skipped requests from 198.51.100.10 -> 4th ok, 5th => 429!)
        final refreshReq = await client.post(
          '127.0.0.1',
          port,
          '/api/auth/refresh',
        );
        refreshReq.headers.set('X-Forwarded-For', '198.51.100.10');
        refreshReq.headers.contentType = io.ContentType.json;
        refreshReq.write(jsonEncode({'refresh_token': ownerRefresh1}));
        final refreshRes = await refreshReq.close();
        final refreshJson =
            jsonDecode(await utf8.decoder.bind(refreshRes).join())
                as Map<String, dynamic>;
        expect(refreshRes.statusCode, equals(200));
        final ownerRefresh2 = refreshJson['refresh_token'] as String;

        // 5th request from 198.51.100.10 hits 429 Too Many Requests
        final throttledReq = await client.post(
          '127.0.0.1',
          port,
          '/api/auth/refresh',
        );
        throttledReq.headers.set('X-Forwarded-For', '198.51.100.10');
        throttledReq.headers.contentType = io.ContentType.json;
        throttledReq.write(jsonEncode({'refresh_token': ownerRefresh1}));
        final throttledRes = await throttledReq.close();
        await throttledRes.drain<void>();
        expect(throttledRes.statusCode, equals(429));
        expect(throttledRes.headers.value('retry-after'), isNotEmpty);

        // 7. Replaying stolen ownerRefresh1 from a fresh IP (198.51.100.30) triggers
        // reuse detection and revokes ownerRefresh2 too!
        final replayReq = await client.post(
          '127.0.0.1',
          port,
          '/api/auth/refresh',
        );
        replayReq.headers.set('X-Forwarded-For', '198.51.100.30');
        replayReq.headers.contentType = io.ContentType.json;
        replayReq.write(jsonEncode({'refresh_token': ownerRefresh1}));
        final replayRes = await replayReq.close();
        final replayJson =
            jsonDecode(await utf8.decoder.bind(replayRes).join())
                as Map<String, dynamic>;
        expect(replayRes.statusCode, equals(401));
        expect(replayJson['error'], contains('reuse detected'));

        // Active ownerRefresh2 is now revoked as well
        final revokedReq = await client.post(
          '127.0.0.1',
          port,
          '/api/auth/refresh',
        );
        revokedReq.headers.set('X-Forwarded-For', '198.51.100.30');
        revokedReq.headers.contentType = io.ContentType.json;
        revokedReq.write(jsonEncode({'refresh_token': ownerRefresh2}));
        final revokedRes = await revokedReq.close();
        await revokedRes.drain<void>();
        expect(revokedRes.statusCode, equals(401));

        // 8. AuthorizeMiddleware on /admin/panel: 401 guest, 403 member, 200 admin
        final guestAdminReq = await client.get(
          '127.0.0.1',
          port,
          '/admin/panel',
        );
        final guestAdminRes = await guestAdminReq.close();
        await guestAdminRes.drain<void>();
        expect(guestAdminRes.statusCode, equals(401));

        final memberAdminReq = await client.get(
          '127.0.0.1',
          port,
          '/admin/panel',
        );
        memberAdminReq.headers.set(
          'Authorization',
          'Bearer ${otherTokens.accessToken}',
        );
        final memberAdminRes = await memberAdminReq.close();
        await memberAdminRes.drain<void>();
        expect(memberAdminRes.statusCode, equals(403));

        final ownerAdminReq = await client.get(
          '127.0.0.1',
          port,
          '/admin/panel',
        );
        ownerAdminReq.headers.set('Authorization', 'Bearer $ownerAccess');
        final ownerAdminRes = await ownerAdminReq.close();
        await ownerAdminRes.drain<void>();
        expect(ownerAdminRes.statusCode, equals(200));
      },
    );
  });
}
