import 'package:khadem/container.dart';
import 'package:khadem/contracts.dart';
import 'package:khadem/database/seeding.dart';
import 'package:khadem/http.dart';
import 'package:khadem/khadem.dart';
import 'package:khadem/routing.dart';
import 'package:khadem/support.dart';
import 'package:khadem/testing.dart';
import 'package:test/test.dart';

class _NoteDto {
  final String title;

  const _NoteDto(this.title);

  static final schema = RequestDto<_NoteDto>(
    name: 'NoteDto',
    rules: <String, dynamic>{'title': 'required|string|min:2|max:50'},
    fromMap: (Map<String, dynamic> data) => _NoteDto(data['title'] as String),
  );
}

class _SeedUserSeeder extends Seeder {
  @override
  String get name => 'seed_users';

  @override
  Future<void> run() async {
    final fake = FakeData(42);
    await table(
      'users',
    ).insert(<String, dynamic>{'name': fake.fullName(), 'email': fake.email()});
  }
}

void main() {
  setUp(() async {
    final container = ServiceContainer();
    await Khadem.use(container);
    CoreServiceProvider().register(container);
  });

  group('TestClient & TestResponse (In-Memory HTTP)', () {
    test(
      'executes routes, typed DTOs, middleware, compression, and cookies without TCP ports',
      () async {
        final server = Server();
        server.applyMiddleware(<Middleware>[
          RequestIdMiddleware(),
          CompressionMiddleware(minLength: 32),
        ]);

        server.injectRoutes((Router router) {
          router.post('/login', (Request req, Response res) async {
            final body = await req.body;
            res.cookie('session_id', 'sess-${body['user']}');
            res.sendJson(<String, Object?>{'logged_in': true});
          });

          router.get('/me', (Request req, Response res) async {
            final sessionCookie = req.cookie('session_id');
            final auth = req.header('Authorization');
            if (sessionCookie == null || auth != 'Bearer secret-token') {
              res.status(401).sendJson(<String, Object?>{
                'error': 'unauthorized',
              });
              return;
            }
            res.sendJson(<String, Object?>{
              'session': sessionCookie,
              'query_filter': req.query['filter'],
              'padding': List<String>.filled(10, 'khadem').join('-'),
            });
          });

          router.typedPost<_NoteDto>(
            '/notes',
            dto: _NoteDto.schema,
            handler: (Request req, Response res, _NoteDto dto) async {
              res.status(201).sendJson(<String, Object?>{
                'note': <String, Object?>{'title': dto.title},
              });
            },
          );
        });

        final client = TestClient.fromServer(
          server,
        ).withBearerToken('secret-token').withHeader('Accept-Encoding', 'gzip');

        final login = await client.post(
          '/login',
          json: <String, Object?>{'user': 'khedr'},
        );
        login
            .assertOk()
            .assertCookie('session_id', 'sess-khedr')
            .assertHeader('X-Request-Id')
            .assertJsonContains(<String, Object?>{'logged_in': true});

        // Persistent cookie jar + compressed body decoded seamlessly
        final me = await client.get(
          '/me',
          query: <String, Object?>{'filter': 'active'},
        );
        me
            .assertOk()
            .assertHeader('Content-Encoding', 'gzip')
            .assertJsonPath('session', 'sess-khedr')
            .assertJsonPath('query_filter', 'active');

        // Typed DTO validation failure -> 422 Problem Details
        final badNote = await client.post(
          '/notes',
          json: <String, Object?>{'title': 'x'},
        );
        badNote.assertUnprocessable().assertJsonPath('status', 422);

        // Typed DTO success -> 201 Created
        final okNote = await client.post(
          '/notes',
          json: <String, Object?>{'title': 'Phase 3 Ready'},
        );
        okNote.assertCreated().assertJsonPath('note.title', 'Phase 3 Ready');
      },
    );

    test('supports form-encoded requests and 404 fallback', () async {
      final client = TestClient.routes((Router router) {
        router.post('/submit', (Request req, Response res) async {
          final body = await req.body;
          res.sendJson(body);
        });
      });

      final formRes = await client.post(
        '/submit',
        form: <String, String>{'city': 'Cairo', 'role': 'admin'},
      );
      formRes.assertOk().assertJsonContains(<String, Object?>{
        'city': 'Cairo',
        'role': 'admin',
      });

      final missing = await client.get('/does-not-exist');
      missing.assertNotFound().assertBodyContains('Not Found');
    });
  });

  group('DatabaseTestTransaction & In-Memory SQLite Helpers', () {
    test(
      'isolates database mutations via automatic transaction rollback',
      () async {
        final db = await DatabaseTestTransaction.sqliteMemory(
          migrate: (conn) async {
            await conn.execute(
              'CREATE TABLE users (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, email TEXT NOT NULL)',
            );
          },
          seeders: <Seeder>[_SeedUserSeeder()],
        );

        try {
          final initialRows =
              (await db.execute('SELECT COUNT(*) AS cnt FROM users')).data
                  as List<dynamic>;
          expect((initialRows.first as Map<String, dynamic>)['cnt'], equals(1));

          await DatabaseTestTransaction.isolated(db, () async {
            await db.execute(
              'INSERT INTO users (name, email) VALUES (?, ?)',
              const <Object?>['Transient', 'temp@example.com'],
            );
            final insideRows =
                (await db.execute('SELECT COUNT(*) AS cnt FROM users')).data
                    as List<dynamic>;
            expect(
              (insideRows.first as Map<String, dynamic>)['cnt'],
              equals(2),
            );
          });

          // Rolled back automatically once isolated() exited
          final afterRows =
              (await db.execute('SELECT COUNT(*) AS cnt FROM users')).data
                  as List<dynamic>;
          expect((afterRows.first as Map<String, dynamic>)['cnt'], equals(1));
        } finally {
          await db.disconnect();
        }
      },
    );
  });
}
