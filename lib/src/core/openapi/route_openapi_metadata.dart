import 'api_schema.dart';
import 'request_dto.dart';
import 'validation_rule_schema_mapper.dart';

/// Location of an HTTP operation parameter in OpenAPI 3.1.
enum ApiParameterLocation {
  /// Route path segment parameter (`{id}`).
  path('path'),

  /// URL query string parameter (`?page=1`).
  query('query'),

  /// HTTP request header parameter (`X-Request-Id`).
  header('header'),

  /// HTTP cookie parameter.
  cookie('cookie');

  /// Lowercase OpenAPI `in` keyword value.
  final String openApiName;

  const ApiParameterLocation(this.openApiName);
}

/// OpenAPI 3.1 operation parameter specification.
class ApiParameter {
  /// Parameter name as it appears in the path, query, header, or cookie.
  final String name;

  /// Parameter transport location.
  final ApiParameterLocation location;

  /// Optional human-readable description.
  final String? description;

  /// Whether the parameter is mandatory (always forced `true` for path params).
  final bool isRequired;

  /// Whether the parameter is deprecated.
  final bool isDeprecated;

  /// JSON Schema describing the parameter value.
  final ApiSchema schema;

  /// Optional example value.
  final Object? example;

  /// Creates an [ApiParameter].
  const ApiParameter({
    required this.name,
    required this.location,
    this.description,
    this.isRequired = false,
    this.isDeprecated = false,
    this.schema = const ApiSchema(type: ApiSchemaType.string),
    this.example,
  });

  /// Creates a required route path parameter.
  factory ApiParameter.path(
    String name, {
    String? description,
    ApiSchema? schema,
    Object? example,
  }) {
    return ApiParameter(
      name: name,
      location: ApiParameterLocation.path,
      description: description,
      isRequired: true,
      schema: schema ?? ApiSchema.string(),
      example: example,
    );
  }

  /// Creates a query string parameter.
  factory ApiParameter.query(
    String name, {
    String? description,
    bool isRequired = false,
    bool isDeprecated = false,
    ApiSchema? schema,
    Object? example,
  }) {
    return ApiParameter(
      name: name,
      location: ApiParameterLocation.query,
      description: description,
      isRequired: isRequired,
      isDeprecated: isDeprecated,
      schema: schema ?? ApiSchema.string(),
      example: example,
    );
  }

  /// Creates a request header parameter.
  factory ApiParameter.header(
    String name, {
    String? description,
    bool isRequired = false,
    bool isDeprecated = false,
    ApiSchema? schema,
    Object? example,
  }) {
    return ApiParameter(
      name: name,
      location: ApiParameterLocation.header,
      description: description,
      isRequired: isRequired,
      isDeprecated: isDeprecated,
      schema: schema ?? ApiSchema.string(),
      example: example,
    );
  }

  /// Serializes this parameter into an OpenAPI 3.1 Parameter Object map.
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'name': name,
      'in': location.openApiName,
      'required': location == ApiParameterLocation.path || isRequired,
      if (description != null) 'description': description,
      if (isDeprecated) 'deprecated': true,
      'schema': schema.toJson(),
      if (example != null) 'example': example,
    };
  }
}

/// OpenAPI 3.1 request body metadata specification.
class ApiRequestBodySpec {
  /// Optional description of the request payload.
  final String? description;

  /// Whether the request body must be provided.
  final bool isRequired;

  /// Explicit MIME content type (defaults to `application/json` or `multipart/form-data`).
  final String? contentType;

  /// Explicit schema for the request body.
  final ApiSchema? schema;

  /// Optional named component schema registered under `components.schemas`.
  final String? componentSchemaName;

  /// Optional validation rules used to auto-derive the schema when [schema] is omitted.
  final Map<String, dynamic>? validationRules;

  /// Optional example request body payload.
  final Object? example;

  /// Creates an [ApiRequestBodySpec].
  const ApiRequestBodySpec({
    this.description,
    this.isRequired = true,
    this.contentType,
    this.schema,
    this.componentSchemaName,
    this.validationRules,
    this.example,
  });

  /// Creates a request body specification from a [RequestDto].
  factory ApiRequestBodySpec.fromDto(
    RequestDto<dynamic> dto, {
    String? description,
    bool isRequired = true,
    String? contentType,
  }) {
    return ApiRequestBodySpec(
      description: description ?? dto.description,
      isRequired: isRequired,
      contentType:
          contentType ??
          (dto.hasFileUpload ? 'multipart/form-data' : 'application/json'),
      schema: dto.toSchema(),
      componentSchemaName: dto.name,
      example: dto.example,
    );
  }

  /// Creates a request body specification from Khadem validation rules.
  factory ApiRequestBodySpec.fromRules(
    Map<String, dynamic> rules, {
    String? schemaName,
    String? description,
    bool isRequired = true,
    String? contentType,
    Object? example,
  }) {
    final isMultipart = ValidationRuleSchemaMapper.containsFileRules(rules);
    return ApiRequestBodySpec(
      description: description,
      isRequired: isRequired,
      contentType:
          contentType ??
          (isMultipart ? 'multipart/form-data' : 'application/json'),
      schema: ValidationRuleSchemaMapper.objectFromRules(
        rules,
        title: schemaName,
        description: description,
      ),
      componentSchemaName: schemaName,
      validationRules: rules,
      example: example,
    );
  }

  /// Resolves the MIME content type for this request body.
  String resolveContentType() {
    if (contentType != null) return contentType!;
    if (validationRules != null &&
        ValidationRuleSchemaMapper.containsFileRules(validationRules!)) {
      return 'multipart/form-data';
    }
    if (schema != null && _schemaHasBinary(schema!)) {
      return 'multipart/form-data';
    }
    return 'application/json';
  }

  static bool _schemaHasBinary(ApiSchema candidate) {
    if (candidate.isBinary) return true;
    final props = candidate.properties;
    if (props != null) {
      for (final prop in props.values) {
        if (_schemaHasBinary(prop)) return true;
      }
    }
    if (candidate.items != null && _schemaHasBinary(candidate.items!)) {
      return true;
    }
    return false;
  }
}

/// OpenAPI 3.1 HTTP response specification.
class ApiResponseSpec {
  /// HTTP status code (e.g. `200`, `201`, `422`).
  final int statusCode;

  /// Human-readable description of the response.
  final String description;

  /// Response body schema (optional for empty responses like `204`).
  final ApiSchema? schema;

  /// Optional named schema registered under `components.schemas`.
  final String? componentSchemaName;

  /// MIME media type for the response payload.
  final String contentType;

  /// Optional response example payload.
  final Object? example;

  /// Creates an [ApiResponseSpec].
  const ApiResponseSpec({
    required this.description,
    this.statusCode = 200,
    this.schema,
    this.componentSchemaName,
    this.contentType = 'application/json',
    this.example,
  });

  /// Creates a `200 OK` JSON response spec.
  factory ApiResponseSpec.ok({
    String description = 'Successful response',
    ApiSchema? schema,
    String? componentSchemaName,
    Object? example,
  }) {
    return ApiResponseSpec(
      description: description,
      schema: schema,
      componentSchemaName: componentSchemaName,
      example: example,
    );
  }

  /// Creates a `201 Created` JSON response spec.
  factory ApiResponseSpec.created({
    String description = 'Resource created',
    ApiSchema? schema,
    String? componentSchemaName,
    Object? example,
  }) {
    return ApiResponseSpec(
      statusCode: 201,
      description: description,
      schema: schema,
      componentSchemaName: componentSchemaName,
      example: example,
    );
  }

  /// Creates a `204 No Content` empty response spec.
  factory ApiResponseSpec.noContent({String description = 'No content'}) {
    return ApiResponseSpec(statusCode: 204, description: description);
  }
}

/// Per-route metadata used by [OpenApiGenerator] to emit OpenAPI 3.1 specs.
class RouteOpenApiMetadata {
  /// Short one-line operation summary.
  final String? summary;

  /// Detailed operation description (supports CommonMark).
  final String? description;

  /// Unique OpenAPI `operationId` override.
  final String? operationId;

  /// Grouping tags for this operation.
  final List<String> tags;

  /// Marks this operation as deprecated.
  final bool isDeprecated;

  /// Security requirement maps (e.g. `[{'bearerAuth': []}]`).
  final List<Map<String, List<String>>> security;

  /// Explicit path, query, header, or cookie parameters.
  final List<ApiParameter> parameters;

  /// Request payload specification.
  final ApiRequestBodySpec? requestBody;

  /// Response specifications keyed by HTTP status code.
  final Map<int, ApiResponseSpec> responses;

  /// Extra reusable schemas contributed to `components.schemas`.
  final Map<String, ApiSchema> componentSchemas;

  /// Whether this route should be omitted from generated OpenAPI documents.
  final bool excludeFromDocs;

  /// Creates a [RouteOpenApiMetadata] record.
  const RouteOpenApiMetadata({
    this.summary,
    this.description,
    this.operationId,
    this.tags = const [],
    this.isDeprecated = false,
    this.security = const [],
    this.parameters = const [],
    this.requestBody,
    this.responses = const {},
    this.componentSchemas = const {},
    this.excludeFromDocs = false,
  });

  /// Builds route OpenAPI metadata directly from a [RequestDto].
  factory RouteOpenApiMetadata.fromDto(
    RequestDto<dynamic> dto, {
    String? summary,
    String? description,
    String? operationId,
    List<String> tags = const [],
    bool isDeprecated = false,
    List<Map<String, List<String>>> security = const [],
    List<ApiParameter> parameters = const [],
    Map<int, ApiResponseSpec> responses = const {},
    bool includeRequestBody = true,
    bool isRequestBodyRequired = true,
    bool excludeFromDocs = false,
  }) {
    final dtoSchema = dto.toSchema();
    final derivedQueryParams = <ApiParameter>[
      ...parameters,
      if (dto.includeQuery || !includeRequestBody)
        ..._extractQueryParams(dtoSchema),
    ];

    return RouteOpenApiMetadata(
      summary: summary,
      description: description ?? dto.description,
      operationId: operationId,
      tags: tags,
      isDeprecated: isDeprecated,
      security: security,
      parameters: derivedQueryParams,
      requestBody: includeRequestBody
          ? ApiRequestBodySpec.fromDto(dto, isRequired: isRequestBodyRequired)
          : null,
      responses: responses,
      componentSchemas: <String, ApiSchema>{
        if (includeRequestBody) dto.name: dtoSchema,
      },
      excludeFromDocs: excludeFromDocs,
    );
  }

  /// Merges group-level tags and security requirements ahead of route values.
  RouteOpenApiMetadata mergeGroup({
    List<String> groupTags = const [],
    List<Map<String, List<String>>> groupSecurity = const [],
  }) {
    if (groupTags.isEmpty && groupSecurity.isEmpty) {
      return this;
    }

    final mergedTags = <String>[
      ...groupTags,
      for (final tag in tags)
        if (!groupTags.contains(tag)) tag,
    ];

    final mergedSecurity = <Map<String, List<String>>>[
      ...groupSecurity,
      ...security,
    ];

    return copyWith(tags: mergedTags, security: mergedSecurity);
  }

  /// Returns a copy with overridden properties.
  RouteOpenApiMetadata copyWith({
    String? summary,
    String? description,
    String? operationId,
    List<String>? tags,
    bool? isDeprecated,
    List<Map<String, List<String>>>? security,
    List<ApiParameter>? parameters,
    ApiRequestBodySpec? requestBody,
    Map<int, ApiResponseSpec>? responses,
    Map<String, ApiSchema>? componentSchemas,
    bool? excludeFromDocs,
  }) {
    return RouteOpenApiMetadata(
      summary: summary ?? this.summary,
      description: description ?? this.description,
      operationId: operationId ?? this.operationId,
      tags: tags ?? this.tags,
      isDeprecated: isDeprecated ?? this.isDeprecated,
      security: security ?? this.security,
      parameters: parameters ?? this.parameters,
      requestBody: requestBody ?? this.requestBody,
      responses: responses ?? this.responses,
      componentSchemas: componentSchemas ?? this.componentSchemas,
      excludeFromDocs: excludeFromDocs ?? this.excludeFromDocs,
    );
  }

  static List<ApiParameter> _extractQueryParams(ApiSchema schema) {
    final props = schema.properties;
    if (props == null || props.isEmpty) return const [];
    final requiredSet = schema.requiredProperties.toSet();
    return props.entries
        .map(
          (entry) => ApiParameter.query(
            entry.key,
            schema: entry.value,
            isRequired: requiredSet.contains(entry.key),
            description: entry.value.description,
          ),
        )
        .toList();
  }
}
