import '../../../contracts/exceptions/app_exception.dart';

/// Base exception thrown for database seeding errors.
class SeederException extends AppException {
  /// Creates a [SeederException] with an error [message] and optional [details].
  SeederException(
    super.message, {
    super.statusCode = 500,
    super.type = 'seeder_error',
    super.title = 'Seeder Error',
    super.details,
  });
}

/// Thrown when a requested seeder name or type is not registered.
class SeederNotFoundException extends SeederException {
  /// Requested seeder identifier.
  final String seederName;

  /// Creates a [SeederNotFoundException] for [seederName].
  SeederNotFoundException(this.seederName)
    : super(
        'Seeder "$seederName" is not registered.',
        statusCode: 404,
        type: 'seeder_not_found',
        title: 'Seeder Not Found',
        details: {'seeder': seederName},
      );
}

/// Thrown when seeder `dependsOn` declarations form a cycle or reference an
/// unregistered dependency.
class SeederDependencyException extends SeederException {
  /// Creates a [SeederDependencyException] describing a dependency graph error.
  SeederDependencyException(super.message, {super.details})
    : super(type: 'seeder_dependency_error', title: 'Seeder Dependency Error');
}
