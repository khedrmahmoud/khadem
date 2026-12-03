import 'dart:async';

import '../../support/exceptions/unauthorized_exception.dart';
import '../../support/exceptions/validation_exception.dart';
import '../http/request/request.dart';
import '../validation/input_validator.dart';
import 'api_schema.dart';
import 'validation_rule_schema_mapper.dart';

/// Factory function that constructs a typed DTO instance from validated input.
typedef DtoDeserializer<T> = T Function(Map<String, dynamic> data);

/// Authorization predicate evaluated before DTO validation executes.
typedef DtoAuthorizer = FutureOr<bool> Function(Request request);

/// Declarative, type-safe request Data Transfer Object (DTO) descriptor.
///
/// Combines Khadem's [InputValidator] rule engine, typed object hydration via
/// [fromMap], and automatic OpenAPI 3.1 schema generation.
///
/// Example:
/// ```dart
/// class CreateUserDto {
///   final String name;
///   final String email;
///
///   const CreateUserDto({required this.name, required this.email});
///
///   static final schema = RequestDto<CreateUserDto>(
///     name: 'CreateUserDto',
///     rules: {
///       'name': 'required|string|min:2|max:100',
///       'email': 'required|email',
///     },
///     fromMap: (data) => CreateUserDto(
///       name: data['name'] as String,
///       email: data['email'] as String,
///     ),
///   );
/// }
/// ```
class RequestDto<T> {
  /// Component schema name used in generated OpenAPI 3.1 documents.
  final String name;

  /// Validation rules compatible with [InputValidator] and `RuleBuilder`.
  final Map<String, dynamic> rules;

  /// Hydrates a typed instance of [T] from validated request data.
  final DtoDeserializer<T> fromMap;

  /// Optional custom validation messages keyed by `field.rule`.
  final Map<String, String> messages;

  /// Optional authorization hook checked before validation runs.
  final DtoAuthorizer? authorize;

  /// Optional human-readable description for OpenAPI documentation.
  final String? description;

  /// Optional explicit OpenAPI schema override when derived rules are insufficient.
  final ApiSchema? customSchema;

  /// Optional example payload rendered in OpenAPI 3.1 documentation.
  final Map<String, Object?>? example;

  /// Whether URL query parameters are merged into validation input.
  final bool includeQuery;

  /// Whether matched route path parameters are merged into validation input.
  final bool includeParams;

  /// Creates a [RequestDto] descriptor.
  const RequestDto({
    required this.name,
    required this.rules,
    required this.fromMap,
    this.messages = const {},
    this.authorize,
    this.description,
    this.customSchema,
    this.example,
    this.includeQuery = false,
    this.includeParams = false,
  });

  /// Returns whether any rule expects a file upload payload.
  bool get hasFileUpload => ValidationRuleSchemaMapper.containsFileRules(rules);

  /// Generates the OpenAPI 3.1 schema for this DTO.
  ApiSchema toSchema() {
    if (customSchema != null) {
      return customSchema!.copyWith(
        title: customSchema!.title ?? name,
        description: customSchema!.description ?? description,
        example: customSchema!.example ?? example,
      );
    }

    final derived = ValidationRuleSchemaMapper.objectFromRules(
      rules,
      title: name,
      description: description,
    );
    return example != null ? derived.copyWith(example: example) : derived;
  }

  /// Authorizes, validates, and hydrates [T] from the incoming HTTP [request].
  ///
  /// Throws [UnauthorizedException] when [authorize] returns `false`.
  /// Throws [ValidationException] when any rule fails.
  Future<T> parse(Request request) async {
    if (authorize != null && !(await authorize!(request))) {
      throw UnauthorizedException('This action is unauthorized.');
    }

    final input = <String, dynamic>{};
    if (includeParams) {
      input.addAll(request.allParams);
    }
    if (includeQuery) {
      input.addAll(request.query);
    }

    final bodyData = await request.bodyParser.parse();
    input.addAll(bodyData);

    final files = request.files;
    if (files != null) {
      input.addAll(files);
    }

    final validator = InputValidator(input, rules, customMessages: messages);
    if (!await validator.passes()) {
      throw ValidationException(validator.errors);
    }

    final rootKeys = _extractRootRuleKeys(rules.keys);
    final validated = <String, dynamic>{
      for (final key in rootKeys)
        if (input.containsKey(key)) key: input[key],
    };

    return fromMap(validated);
  }

  static Set<String> _extractRootRuleKeys(Iterable<String> keys) {
    final rootKeys = <String>{};
    for (final key in keys) {
      final dotIndex = key.indexOf('.');
      rootKeys.add(dotIndex == -1 ? key : key.substring(0, dotIndex));
    }
    return rootKeys;
  }
}
