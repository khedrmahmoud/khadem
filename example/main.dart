import 'dart:io';

import 'package:khadem/http.dart';

/// A simple, self-contained example demonstrating the Khadem HTTP server.
///
/// To run:
/// ```bash
/// dart run example/main.dart
/// ```
void main() async {
  final server = Server();

  // 1. Optional Request-Logging Middleware
  server.addMiddlewareHandler((req, res, next) async {
    final stopwatch = Stopwatch()..start();
    await next();
    stopwatch.stop();
    stdout.writeln(
      '${req.method} ${req.path} -> ${res.statusCode} (${stopwatch.elapsedMilliseconds}ms)',
    );
  });

  // 2. Define Routes
  server.injectRoutes((router) {
    // Basic GET endpoint
    router.get('/', (req, res) {
      res.sendJson({
        'status': 'ok',
        'framework': 'Khadem',
        'message': 'Welcome to Khadem backend framework!',
        'timestamp': DateTime.now().toIso8601String(),
      });
    });

    // Dynamic URL route parameter
    router.get('/hello/:name', (req, res) {
      final name = req.param('name') ?? 'World';
      res.sendJson({'greeting': 'Hello, $name!'});
    });

    // POST endpoint with body validation
    router.post('/api/users', (req, res) async {
      try {
        final validated = await req.validate({
          'name': 'required|string|min:3',
          'email': 'required|email',
        });

        res.status(201).sendJson({
          'success': true,
          'message': 'User validated and created successfully',
          'data': validated,
        });
      } catch (e) {
        res.status(422).sendJson({'success': false, 'error': e.toString()});
      }
    });
  });

  // 3. Start the server
  await server.start();
  stdout.writeln('🚀 Khadem server listening on http://localhost:8080');
}
