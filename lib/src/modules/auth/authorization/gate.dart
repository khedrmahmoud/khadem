import '../../../contracts/auth/gate_contract.dart';
import '../../../support/exceptions/forbidden_exception.dart';
import '../contracts/authenticatable.dart';

/// Fail-closed authorization gate supporting named abilities, typed
/// [Policy] classes, and global `before` hooks.
class AuthorizationGate implements GateContract {
  final Map<String, GateAbilityCallback> _abilities = {};
  final Map<Type, Policy<dynamic>> _policies = {};
  final List<GateBeforeCallback> _beforeHooks = [];

  @override
  void define(String ability, GateAbilityCallback callback) {
    _abilities[ability] = callback;
  }

  @override
  void policy<T>(Policy<T> policy) {
    _policies[T] = policy;
  }

  @override
  void registerPolicy(Type resourceType, Policy<dynamic> policy) {
    _policies[resourceType] = policy;
  }

  @override
  void before(GateBeforeCallback hook) {
    _beforeHooks.add(hook);
  }

  @override
  Future<bool> allows(Object? user, String ability, [Object? resource]) async {
    for (final hook in _beforeHooks) {
      final hookResult = await hook(user, ability, resource);
      if (hookResult != null) {
        return hookResult;
      }
    }

    if (resource != null) {
      final resourceType = resource is Type ? resource : resource.runtimeType;
      final policy = _policies[resourceType];
      if (policy != null) {
        final policyResult = await policy.evaluate(user, ability, resource);
        if (policyResult != null) {
          return policyResult;
        }
      }
    }

    final callback = _abilities[ability];
    if (callback != null) {
      return await callback(user, resource);
    }

    // Fail closed when no hook, policy, or ability grants access.
    return false;
  }

  @override
  Future<bool> denies(Object? user, String ability, [Object? resource]) async {
    return !(await allows(user, ability, resource));
  }

  @override
  Future<void> authorize(
    Object? user,
    String ability, [
    Object? resource,
  ]) async {
    final isAllowed = await allows(user, ability, resource);
    if (!isAllowed) {
      throw ForbiddenException(
        'This action is unauthorized.',
        details: {'ability': ability},
      );
    }
  }

  /// Clears all registered abilities, policies, and hooks (useful in tests).
  void clear() {
    _abilities.clear();
    _policies.clear();
    _beforeHooks.clear();
  }
}

/// Static facade around the default [AuthorizationGate] instance.
class Gate {
  Gate._();

  static final AuthorizationGate _instance = AuthorizationGate();

  /// Returns the default shared [AuthorizationGate] instance.
  static AuthorizationGate get instance => _instance;

  /// Registers a named [ability] callback on the default gate.
  static void define(String ability, GateAbilityCallback callback) {
    _instance.define(ability, callback);
  }

  /// Registers a typed [Policy] for resource type [T] on the default gate.
  static void policy<T>(Policy<T> policy) {
    _instance.policy<T>(policy);
  }

  /// Registers a global `before` hook on the default gate.
  static void before(GateBeforeCallback hook) {
    _instance.before(hook);
  }

  /// Returns `true` if [user] is allowed to perform [ability] on [resource].
  static Future<bool> allows(Object? user, String ability, [Object? resource]) {
    return _instance.allows(user, ability, resource);
  }

  /// Returns `true` if [user] is denied from performing [ability] on [resource].
  static Future<bool> denies(Object? user, String ability, [Object? resource]) {
    return _instance.denies(user, ability, resource);
  }

  /// Throws [ForbiddenException] if [user] is not allowed to perform [ability].
  static Future<void> authorize(
    Object? user,
    String ability, [
    Object? resource,
  ]) {
    return _instance.authorize(user, ability, resource);
  }

  /// Resets all abilities, policies, and hooks on the default gate.
  static void reset() {
    _instance.clear();
  }

  /// Extracts a user attributes map from either a [Map<String, dynamic>] or
  /// an [Authenticatable] instance for ergonomic checks inside abilities.
  static Map<String, dynamic>? userMap(Object? user) {
    if (user is Map<String, dynamic>) {
      return user;
    }
    if (user is Authenticatable) {
      return user.toAuthArray();
    }
    return null;
  }
}
