import 'dart:async';

/// Callback signature for a named authorization ability check.
typedef GateAbilityCallback =
    FutureOr<bool> Function(Object? user, [Object? resource]);

/// Hook signature executed before (or after) ability/policy evaluation.
///
/// Return `true` to allow immediately, `false` to deny immediately, or `null`
/// to continue normal ability/policy resolution.
typedef GateBeforeCallback =
    FutureOr<bool?> Function(Object? user, String ability, [Object? resource]);

/// Handler signature for a single ability inside a typed [Policy].
typedef PolicyAbilityHandler<T> =
    FutureOr<bool> Function(Object? user, T? resource);

/// Base class for resource-scoped authorization policies.
///
/// Designed for AOT compatibility without runtime reflection (`dart:mirrors`).
abstract class Policy<T> {
  /// Optional pre-check hook for this policy (e.g., admin bypass).
  ///
  /// Return `true` to allow, `false` to deny, or `null` to evaluate [abilities].
  FutureOr<bool?> before(Object? user, String ability, T? resource) => null;

  /// Map of ability names (such as `'view'`, `'create'`, `'update'`, `'delete'`)
  /// to their authorization handlers.
  Map<String, PolicyAbilityHandler<T>> get abilities;

  /// Evaluates [ability] for [user] and optional [resource].
  ///
  /// Returns `null` if neither [before] nor [abilities] defines [ability].
  Future<bool?> evaluate(Object? user, String ability, Object? resource) async {
    final typedResource = resource is T ? resource : null;

    final preResult = await before(user, ability, typedResource);
    if (preResult != null) {
      return preResult;
    }

    final handler = abilities[ability];
    if (handler == null) {
      return null;
    }

    return await handler(user, typedResource);
  }
}

/// Contract for Khadem's fail-closed authorization gate.
abstract interface class GateContract {
  /// Registers a named [ability] callback.
  void define(String ability, GateAbilityCallback callback);

  /// Registers a typed [Policy] for resource type [T].
  void policy<T>(Policy<T> policy);

  /// Registers a [policy] for an explicit runtime [resourceType].
  void registerPolicy(Type resourceType, Policy<dynamic> policy);

  /// Registers a global pre-authorization hook.
  void before(GateBeforeCallback hook);

  /// Returns `true` if [user] is authorized to perform [ability] on [resource].
  Future<bool> allows(Object? user, String ability, [Object? resource]);

  /// Returns `true` if [user] is denied from performing [ability] on [resource].
  Future<bool> denies(Object? user, String ability, [Object? resource]);

  /// Authorizes [user] for [ability] on [resource], throwing if denied.
  Future<void> authorize(Object? user, String ability, [Object? resource]);
}
