import '../../../support/exceptions/database_exception.dart';

/// Utility helpers for validating and quoting SQL database identifiers.
class DatabaseIdentifier {
  /// Validates a MySQL database identifier and returns the trimmed value.
  static String validateMySqlDatabaseName(String dbName) {
    final normalized = dbName.trim();

    if (normalized.isEmpty || normalized.length > 64) {
      throw DatabaseException('Invalid database name: must be 1-64 characters');
    }

    final validPattern = RegExp(r'^[a-zA-Z_$][a-zA-Z0-9_$]*$');
    if (!validPattern.hasMatch(normalized)) {
      throw DatabaseException(
        'Invalid database name: must contain only alphanumeric characters, underscores, and dollar signs, and cannot start with a digit',
      );
    }

    if (normalized.contains('`')) {
      throw DatabaseException(
        'Invalid database name: cannot contain backtick characters',
      );
    }

    return normalized;
  }

  /// Safely quotes a MySQL identifier after validation.
  static String quoteMySqlIdentifier(String identifier) {
    return '`${identifier.replaceAll('`', '``')}`';
  }

  /// Escapes or sanitizes an SQL table or column identifier.
  static String escapeIdentifier(String identifier) {
    return identifier.replaceAll(RegExp(r'[^a-zA-Z0-9_$]'), '');
  }

  /// Validates a SQL transaction savepoint identifier.
  ///
  /// Savepoints cannot be bound as query parameters, so they must strictly
  /// conform to a safe SQL identifier pattern (`^[a-zA-Z_][a-zA-Z0-9_]{0,63}$`).
  static String validateSavepointName(String name) {
    final normalized = name.trim();
    final validPattern = RegExp(r'^[a-zA-Z_][a-zA-Z0-9_]{0,63}$');
    if (!validPattern.hasMatch(normalized)) {
      throw DatabaseException(
        'Invalid savepoint name "$name": must match ^[a-zA-Z_][a-zA-Z0-9_]{0,63}\$',
      );
    }
    return normalized;
  }

  /// Validates an advisory lock identifier.
  static String validateLockName(String name) {
    final normalized = name.trim();
    final validPattern = RegExp(r'^[a-zA-Z0-9_.:-]{1,64}$');
    if (!validPattern.hasMatch(normalized)) {
      throw DatabaseException(
        'Invalid advisory lock name "$name": must be 1-64 safe characters',
      );
    }
    return normalized;
  }
}
