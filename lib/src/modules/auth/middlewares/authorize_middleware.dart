import 'dart:async';

import '../../../contracts/auth/gate_contract.dart';
import '../../../contracts/http/middleware_contract.dart';
import '../../../core/http/request/request.dart';
import '../authorization/gate.dart';
import '../core/request_auth.dart';

/// Resolves an optional target resource from the incoming [Request] for
/// policy-based authorization.
typedef AuthorizeResourceResolver = FutureOr<Object?> Function(Request req);

/// Route middleware that enforces a [GateContract] ability or [Policy] check
/// before allowing a request to proceed.
class AuthorizeMiddleware implements Middleware {
  /// The ability name to authorize (for example, `'posts.update'`).
  final String ability;

  /// Optional custom gate instance (defaults to [Gate.instance]).
  final GateContract? gate;

  /// Optional callback to resolve the target resource from the request.
  final AuthorizeResourceResolver? resourceResolver;

  /// Optional resource [Type] passed when checking class-level abilities
  /// such as `'create'`.
  final Type? resourceType;

  /// Whether unauthenticated requests are permitted to be evaluated by the gate.
  /// Defaults to `false` (fail closed with `401 Unauthorized`).
  final bool allowGuest;

  /// Creates an [AuthorizeMiddleware] for [ability].
  AuthorizeMiddleware(
    this.ability, {
    this.gate,
    this.resourceResolver,
    this.resourceType,
    this.allowGuest = false,
  });

  @override
  MiddlewareHandler get handler => (req, res, next) async {
    if (!allowGuest && req.isGuest) {
      res.status(401).sendJson({
        'error': 'Unauthorized',
        'message': 'Authentication required.',
      });
      return;
    }

    final user = req.authenticatable ?? req.user;
    final Object? resource = resourceResolver != null
        ? await resourceResolver!(req)
        : resourceType;

    final targetGate = gate ?? Gate.instance;
    final allowed = await targetGate.allows(user, ability, resource);

    if (!allowed) {
      res.status(403).sendJson({
        'error': 'Forbidden',
        'message': 'This action is unauthorized.',
      });
      return;
    }

    await next();
  };

  @override
  String get name => 'Authorize:$ability';

  @override
  MiddlewarePriority get priority => MiddlewarePriority.auth;
}
