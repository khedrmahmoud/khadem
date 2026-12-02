import '../../../contracts/database/schema_builder.dart';
import 'blueprint.dart';

/// A [SchemaBuilder] implementation that records schema operations without
/// immediately executing SQL, allowing the [Migrator] to inspect, diff,
/// and transform operations (e.g. converting CREATE to ALTER when tables already exist).
class RecordingSchemaBuilder implements SchemaBuilder {
  final List<Blueprint> createdTables = [];
  final List<Blueprint> alteredTables = [];
  final List<String> droppedTables = [];
  final List<String> dropIfExistsTables = [];
  final List<String> _rawQueries = [];

  @override
  void create(String tableName, void Function(Blueprint table) callback) {
    final blueprint = Blueprint(tableName);
    callback(blueprint);
    createdTables.add(blueprint);
  }

  @override
  void createIfNotExists(
    String tableName,
    void Function(Blueprint table) callback,
  ) {
    final blueprint = Blueprint(tableName);
    callback(blueprint);
    createdTables.add(blueprint);
  }

  @override
  void table(String tableName, void Function(Blueprint table) callback) {
    final blueprint = Blueprint(tableName)..isAlter = true;
    callback(blueprint);
    alteredTables.add(blueprint);
  }

  @override
  void alter(String tableName, void Function(Blueprint table) callback) =>
      table(tableName, callback);

  @override
  void drop(String tableName) {
    droppedTables.add(tableName);
  }

  @override
  void dropIfExists(String tableName) {
    dropIfExistsTables.add(tableName);
    droppedTables.add(tableName);
  }

  @override
  void dropColumn(String tableName, String column) {
    final blueprint = alteredTables.firstWhere(
      (b) => b.table == tableName,
      orElse: () {
        final b = Blueprint(tableName)..isAlter = true;
        alteredTables.add(b);
        return b;
      },
    );
    blueprint.dropColumn(column);
  }

  @override
  void dropColumns(String tableName, List<String> columns) {
    for (final col in columns) {
      dropColumn(tableName, col);
    }
  }

  @override
  void renameColumn(String tableName, String from, String to) {
    final blueprint = alteredTables.firstWhere(
      (b) => b.table == tableName,
      orElse: () {
        final b = Blueprint(tableName)..isAlter = true;
        alteredTables.add(b);
        return b;
      },
    );
    blueprint.renameColumn(from, to);
  }

  @override
  void clear() {
    createdTables.clear();
    alteredTables.clear();
    droppedTables.clear();
    dropIfExistsTables.clear();
    _rawQueries.clear();
  }

  @override
  List<String> get queries => _rawQueries;
}
