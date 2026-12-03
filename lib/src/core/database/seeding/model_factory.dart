import 'dart:async';

import '../../../application/khadem.dart';
import '../database.dart';
import '../database_drivers/sqlite/sqlite_connection.dart';
import '../model_base/khadem_model.dart';
import 'fake_data.dart';
import 'seeder_exceptions.dart';

/// Modifier function transforming a factory's attribute map before hydration.
typedef FactoryStateModifier =
    Map<String, dynamic> Function(
      Map<String, dynamic> attributes,
      FakeData fake,
      int index,
    );

/// Callback executed after a factory constructs or persists a model [T].
typedef FactoryHook<T> = FutureOr<void> Function(T instance);

/// Fluent factory base class for generating model or map records with states,
/// sequences, deterministic seeds, and chunked persistence.
abstract class DataFactory<T> {
  int _count = 1;
  int? _seed;
  final List<FactoryStateModifier> _modifiers = [];
  final List<Map<String, dynamic>> _sequence = [];
  final List<FactoryHook<T>> _afterMaking = [];
  final List<FactoryHook<T>> _afterCreating = [];

  /// Target database table name used by [create] when no explicit override is
  /// supplied.
  String get tableName;

  /// Returns default attribute values for record index [index].
  Map<String, dynamic> definition(FakeData fake, int index);

  /// Instantiates a [T] object from final [attributes] without DB persistence.
  T hydrate(Map<String, dynamic> attributes);

  /// Optional named state recipes usable with [namedState].
  Map<String, FactoryStateModifier> get states => const {};

  /// Extracts a database row map from a hydrated [instance] before insertion.
  Map<String, dynamic> extractRow(T instance) {
    if (instance is Map<String, dynamic>) {
      return Map<String, dynamic>.from(instance);
    }
    if (instance is KhademModel) {
      return Map<String, dynamic>.from(instance.toDatabaseMap());
    }
    throw SeederException(
      'Cannot persist $runtimeType because $T is neither Map<String, dynamic> '
      'nor KhademModel. Override extractRow() on your DataFactory.',
    );
  }

  /// Sets how many records [make] / [create] will generate.
  DataFactory<T> count(int count) {
    if (count < 0) {
      throw ArgumentError.value(count, 'count', 'Must be zero or positive.');
    }
    _count = count;
    return this;
  }

  /// Pins a deterministic random [seed] for reproducible factory output.
  DataFactory<T> withSeed(int seed) {
    _seed = seed;
    return this;
  }

  /// Appends a custom attribute transformation [modifier].
  DataFactory<T> state(FactoryStateModifier modifier) {
    _modifiers.add(modifier);
    return this;
  }

  /// Applies static attribute [overrides] on top of generated definitions.
  DataFactory<T> merge(Map<String, dynamic> overrides) {
    final copy = Map<String, dynamic>.from(overrides);
    _modifiers.add((current, _, _) => {...current, ...copy});
    return this;
  }

  /// Applies a pre-registered named state from [states].
  ///
  /// Throws [SeederException] if [stateName] is not defined on this factory.
  DataFactory<T> namedState(String stateName) {
    final modifier = states[stateName];
    if (modifier == null) {
      throw SeederException(
        'Factory state "$stateName" is not defined on $runtimeType.',
      );
    }
    _modifiers.add(modifier);
    return this;
  }

  /// Cycles through [entries] round-robin across generated record indices.
  DataFactory<T> sequence(List<Map<String, dynamic>> entries) {
    _sequence
      ..clear()
      ..addAll(entries.map(Map<String, dynamic>.from));
    return this;
  }

  /// Registers a synchronous or async hook called after hydrating each record
  /// in [make] / [create].
  DataFactory<T> afterMaking(FactoryHook<T> callback) {
    _afterMaking.add(callback);
    return this;
  }

  /// Registers a callback invoked after each record is persisted in [create].
  DataFactory<T> afterCreating(FactoryHook<T> callback) {
    _afterCreating.add(callback);
    return this;
  }

  /// Generates `_count` raw attribute maps in memory with modifiers & sequences.
  List<Map<String, dynamic>> makeMaps() {
    final fake = FakeData(_seed);
    final rows = <Map<String, dynamic>>[];

    for (var i = 0; i < _count; i++) {
      var attrs = Map<String, dynamic>.from(definition(fake, i));

      if (_sequence.isNotEmpty) {
        attrs = {...attrs, ..._sequence[i % _sequence.length]};
      }

      for (final modifier in _modifiers) {
        attrs = Map<String, dynamic>.from(modifier(attrs, fake, i));
      }

      rows.add(attrs);
    }

    return rows;
  }

  /// Generates a single raw attribute map.
  Map<String, dynamic> makeMap() {
    final previous = _count;
    _count = 1;
    try {
      return makeMaps().first;
    } finally {
      _count = previous;
    }
  }

  /// Instantiates `_count` [T] objects in memory without database writes.
  List<T> make() {
    final rows = makeMaps();
    final instances = <T>[];
    for (final row in rows) {
      final instance = hydrate(row);
      for (final hook in _afterMaking) {
        final result = hook(instance);
        if (result is Future) {
          throw StateError(
            'Async afterMaking hook encountered during synchronous make(). '
            'Use create() or keep afterMaking synchronous for make().',
          );
        }
      }
      instances.add(instance);
    }
    return instances;
  }

  /// Instantiates a single [T] object in memory without database writes.
  T makeOne() {
    final previous = _count;
    _count = 1;
    try {
      return make().first;
    } finally {
      _count = previous;
    }
  }

  /// Generates `_count` records, persists them in batches of [chunkSize],
  /// assigns generated primary keys when available, and returns the hydrated
  /// instances.
  Future<List<T>> create({
    DatabaseManager? database,
    String? table,
    int chunkSize = 500,
  }) async {
    if (chunkSize <= 0) {
      throw ArgumentError.value(chunkSize, 'chunkSize', 'Must be positive.');
    }

    final targetTable = table ?? tableName;
    final db = database ?? Khadem.db;
    final rawMaps = makeMaps();
    if (rawMaps.isEmpty) {
      return const [];
    }

    final instances = <T>[];
    for (final row in rawMaps) {
      final instance = hydrate(row);
      for (final hook in _afterMaking) {
        await hook(instance);
      }
      instances.add(instance);
    }

    final dbRows = instances.map(extractRow).toList();
    final isSqlite = db.connection() is SQLiteConnection;

    for (var start = 0; start < dbRows.length; start += chunkSize) {
      final end = (start + chunkSize).clamp(0, dbRows.length);
      final chunkRows = dbRows.sublist(start, end);

      List<int> assignedIds;
      if (chunkRows.length == 1) {
        final id = await db
            .table<Map<String, dynamic>>(targetTable)
            .insert(chunkRows.first);
        assignedIds = [id];
      } else {
        final rawIds = await db
            .table<Map<String, dynamic>>(targetTable)
            .insertMany(chunkRows);
        if (isSqlite && rawIds.isNotEmpty) {
          // SQLiteConnection reports last_insert_rowid() (the final row in
          // the batch), so shift back to the first row's ID.
          final firstId = rawIds.first - (chunkRows.length - 1);
          assignedIds = List<int>.generate(
            chunkRows.length,
            (offset) => firstId + offset,
          );
        } else {
          assignedIds = rawIds;
        }
      }

      for (var i = 0; i < chunkRows.length; i++) {
        final globalIndex = start + i;
        final id = i < assignedIds.length ? assignedIds[i] : 0;
        final instance = instances[globalIndex];
        final row = chunkRows[i];

        if (instance is KhademModel) {
          if (id > 0 && instance.id == null) {
            instance.setAttribute(instance.primaryKey, id);
          }
          instance.exists = true;
          instance.syncOriginal();
        } else if (instance is Map<String, dynamic> &&
            id > 0 &&
            !row.containsKey('id')) {
          instance['id'] = id;
        }

        for (final hook in _afterCreating) {
          await hook(instance);
        }
      }
    }

    return instances;
  }

  /// Generates, persists, and returns a single [T] record.
  Future<T> createOne({DatabaseManager? database, String? table}) async {
    final previous = _count;
    _count = 1;
    try {
      final created = await create(database: database, table: table);
      return created.first;
    } finally {
      _count = previous;
    }
  }
}

/// Specialized [DataFactory] for [KhademModel] subclasses.
abstract class ModelFactory<T extends KhademModel<T>> extends DataFactory<T> {
  /// Constructs a blank or attributed model instance from [attributes].
  T newModel(Map<String, dynamic> attributes);

  @override
  T hydrate(Map<String, dynamic> attributes) => newModel(attributes);

  @override
  String get tableName => hydrate(const <String, dynamic>{}).tableName;
}

/// Callback building a raw attribute map for [MapFactory].
typedef MapFactoryBuilder =
    Map<String, dynamic> Function(FakeData fake, int index);

/// Lightweight inline factory producing `Map<String, dynamic>` records for any
/// database [table] without requiring a dedicated model class.
class MapFactory extends DataFactory<Map<String, dynamic>> {
  final String _table;
  final MapFactoryBuilder _builder;

  /// Creates an inline [MapFactory] targeting [table].
  MapFactory({required String table, required MapFactoryBuilder builder})
    : _table = table,
      _builder = builder;

  @override
  String get tableName => _table;

  @override
  Map<String, dynamic> definition(FakeData fake, int index) =>
      _builder(fake, index);

  @override
  Map<String, dynamic> hydrate(Map<String, dynamic> attributes) =>
      Map<String, dynamic>.from(attributes);
}

/// Registry mapping model types to their [DataFactory] constructors.
class FactoryRegistry {
  static final Map<Type, DataFactory<dynamic> Function()> _factories = {};

  const FactoryRegistry._();

  /// Registers a factory constructor for model type [T].
  static void register<T>(DataFactory<T> Function() constructor) {
    _factories[T] = constructor;
  }

  /// Returns a fresh [DataFactory] instance for model type [T].
  ///
  /// Throws [SeederException] if no factory is registered for [T].
  static DataFactory<T> of<T>() {
    final constructor = _factories[T];
    if (constructor == null) {
      throw SeederException('No factory registered for type "$T".');
    }
    return constructor() as DataFactory<T>;
  }

  /// Returns `true` when a factory is registered for type [T].
  static bool has<T>() => _factories.containsKey(T);

  /// Clears all registered factories (intended for isolated test suites).
  static void clear() => _factories.clear();
}
