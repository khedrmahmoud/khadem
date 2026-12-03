import 'package:khadem/auth.dart';
import 'package:test/test.dart';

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

void main() {
  group('JWTDriver Refresh Token Rotation & Reuse Detection', () {
    const secret = 'test-secret-key-with-sufficient-entropy-for-jwt-32';
    late _InMemoryTokenService tokenService;
    late _InMemoryAuthRepository authRepo;
    late JWTDriver driver;
    late DatabaseAuthenticatable user;

    setUp(() {
      tokenService = _InMemoryTokenService();
      authRepo = _InMemoryAuthRepository({
        42: {
          'id': 42,
          'email': 'khedr@khadem.dev',
          'name': 'Khedr',
          'password': 'hashed',
        },
      });
      driver = JWTDriver.fromConfig(
        _InMemoryAuthConfig(secret),
        'users',
        tokenService: tokenService,
        authRepository: authRepo,
      );
      user = DatabaseAuthenticatable(authRepo.users[42]!, primaryKey: 'id');
    });

    test('rotates refresh token cleanly and marks old token spent', () async {
      final initial = await driver.generateTokens(user);
      final rotated = await driver.refreshToken(initial.refreshToken!);

      expect(rotated.accessToken, isNotEmpty);
      expect(rotated.refreshToken, isNotNull);
      expect(rotated.refreshToken, isNot(equals(initial.refreshToken)));
      expect(
        rotated.refreshToken!.split('::').first,
        equals(initial.refreshToken!.split('::').first),
      );
      expect(
        await tokenService.isTokenBlacklisted(initial.refreshToken!),
        isTrue,
      );
    });

    test(
      'revokes entire session family when spent refresh token is replayed',
      () async {
        final session1 = await driver.generateTokens(user);
        final session2 = await driver.generateTokens(user);

        // Legitimate client rotates rt1 -> rt2
        final rotated1 = await driver.refreshToken(session1.refreshToken!);
        final rt1 = session1.refreshToken!;
        final rt2 = rotated1.refreshToken!;

        // Attacker replays stolen rt1 -> reuse detected!
        await expectLater(
          () => driver.refreshToken(rt1),
          throwsA(
            isA<AuthException>().having(
              (e) => e.message,
              'message',
              contains('reuse detected'),
            ),
          ),
        );

        // The active rt2 from the compromised session1 family must now be revoked
        await expectLater(
          () => driver.refreshToken(rt2),
          throwsA(isA<AuthException>()),
        );

        // Unrelated device session2 must stay valid
        final session2Rotated = await driver.refreshToken(
          session2.refreshToken!,
        );
        expect(session2Rotated.accessToken, isNotEmpty);
      },
    );
  });
}
