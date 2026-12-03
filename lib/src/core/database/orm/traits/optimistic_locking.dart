import '../../../../support/exceptions/database_exception.dart';
import '../../model_base/concerns/has_attributes.dart';
import '../../model_base/concerns/has_events.dart';
import '../../model_base/concerns/interacts_with_database.dart';
import '../model_lifecycle.dart';

/// Exception thrown when an optimistic lock check fails due to a concurrent update.
class OptimisticLockException extends DatabaseException {
  /// Model type or table where the version conflict occurred.
  final String model;

  /// Primary key of the conflicting record.
  final dynamic recordKey;

  /// Expected version that no longer matches the persisted row.
  final int expectedVersion;

  /// Creates an [OptimisticLockException].
  OptimisticLockException(
    super.message, {
    required this.model,
    required this.recordKey,
    required this.expectedVersion,
    super.sql,
    super.bindings,
  });

  @override
  int get statusCode => 409;

  @override
  String get title => 'Conflict';

  @override
  String get type => 'optimistic_lock_conflict';
}

/// Mixin providing optimistic concurrency control via a `version` column.
///
/// Automatically initializes the version column to `1` on insert and guards
/// updates with `WHERE <primaryKey> = ? AND <versionColumn> = ?`, incrementing
/// the version on each save. Throws [OptimisticLockException] when another
/// transaction has already updated or deleted the record.
mixin OptimisticLocking<T> on InteractsWithDatabase<T>, HasAttributes<T> {
  /// Column name used to store the optimistic lock version.
  String get versionColumn => 'version';

  /// Current in-memory optimistic lock version (`1` by default).
  int get version {
    final value = getAttribute(versionColumn);
    return _parseVersion(value) ?? 1;
  }

  /// Sets the optimistic lock version attribute.
  set version(int value) {
    setAttribute(versionColumn, value);
  }

  int? _parseVersion(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  @override
  Future<bool> save() async {
    if (!exists) {
      if (_parseVersion(getAttribute(versionColumn)) == null) {
        setAttribute(versionColumn, 1);
      }
      return super.save();
    }

    final dirty = getDirty();
    if (dirty.isEmpty) {
      return true;
    }

    if (this is HasEvents) {
      final events = this as HasEvents;
      if (await events.fireModelEvent(ModelLifecycle.updating) == false) {
        return false;
      }
      if (await events.fireModelEvent(ModelLifecycle.saving) == false) {
        return false;
      }
    }

    final expectedVersion =
        _parseVersion(original[versionColumn]) ??
        _parseVersion(getAttribute(versionColumn)) ??
        1;
    final nextVersion = expectedVersion + 1;

    setAttribute(versionColumn, nextVersion);
    final updatedDirty = getDirty();
    final dbMap = toDatabaseMap();
    final updateData = <String, dynamic>{};

    for (final key in updatedDirty.keys) {
      if (dbMap.containsKey(key)) {
        updateData[key] = dbMap[key];
      }
    }
    updateData[versionColumn] = nextVersion;

    final recordKey = getKey();
    final affectedRows = await query
        .where(primaryKey, '=', recordKey)
        .where(versionColumn, '=', expectedVersion)
        .updateAffected(updateData);

    if (affectedRows == 0) {
      setAttribute(versionColumn, expectedVersion);
      throw OptimisticLockException(
        'Optimistic lock conflict updating $runtimeType($recordKey) at version $expectedVersion.',
        model: runtimeType.toString(),
        recordKey: recordKey,
        expectedVersion: expectedVersion,
      );
    }

    if (this is HasEvents) {
      final events = this as HasEvents;
      await events.fireModelEvent(ModelLifecycle.updated, halt: false);
      await events.fireModelEvent(ModelLifecycle.saved, halt: false);
    }

    syncOriginal();
    return true;
  }
}
