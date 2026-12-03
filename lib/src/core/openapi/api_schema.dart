/// Primitive and structural JSON Schema types supported by OpenAPI 3.1.
enum ApiSchemaType {
  /// UTF-8 string value.
  string('string'),

  /// Whole integer value.
  integer('integer'),

  /// Floating-point or arbitrary numeric value.
  number('number'),

  /// Boolean true/false value.
  boolean('boolean'),

  /// Ordered JSON array.
  array('array'),

  /// Key-value JSON object.
  object('object'),

  /// Binary file payload (rendered as `type: string, format: binary`).
  binary('string');

  /// The JSON Schema `type` string emitted in OpenAPI 3.1 output.
  final String jsonType;

  const ApiSchemaType(this.jsonType);
}

/// Immutable OpenAPI 3.1 / JSON Schema 2020-12 schema definition.
class ApiSchema {
  /// The primary JSON Schema type, when not solely a `$ref` or combinator.
  final ApiSchemaType? type;

  /// Optional JSON Schema format (for example `email`, `uuid`, `date-time`).
  final String? format;

  /// Optional human-readable schema title.
  final String? title;

  /// Optional human-readable description.
  final String? description;

  /// Object property definitions keyed by property name.
  final Map<String, ApiSchema>? properties;

  /// List of property names required when [type] is [ApiSchemaType.object].
  final List<String> requiredProperties;

  /// Element schema when [type] is [ApiSchemaType.array].
  final ApiSchema? items;

  /// Additional properties allowance (`bool` or [ApiSchema]) for objects.
  final Object? additionalProperties;

  /// Enumerated literal values allowed for this schema.
  final List<Object?>? enumValues;

  /// Inclusive minimum numeric constraint.
  final num? minimum;

  /// Inclusive maximum numeric constraint.
  final num? maximum;

  /// Exclusive minimum numeric constraint (OpenAPI 3.1 numeric value).
  final num? exclusiveMinimum;

  /// Exclusive maximum numeric constraint (OpenAPI 3.1 numeric value).
  final num? exclusiveMaximum;

  /// Minimum character length for string schemas.
  final int? minLength;

  /// Maximum character length for string schemas.
  final int? maxLength;

  /// Regular expression pattern constraint for string schemas.
  final String? pattern;

  /// Minimum element count for array schemas.
  final int? minItems;

  /// Maximum element count for array schemas.
  final int? maxItems;

  /// Whether `null` is permitted alongside this schema in OpenAPI 3.1.
  final bool isNullable;

  /// Default value documented for this schema.
  final Object? defaultValue;

  /// Example value rendered in OpenAPI 3.1 docs.
  final Object? example;

  /// Component schema reference target (e.g. `#/components/schemas/User`).
  final String? ref;

  /// OpenAPI `oneOf` subschema combinators.
  final List<ApiSchema>? oneOf;

  /// OpenAPI `anyOf` subschema combinators.
  final List<ApiSchema>? anyOf;

  /// OpenAPI `allOf` subschema combinators.
  final List<ApiSchema>? allOf;

  /// Marks property as read-only in responses.
  final bool isReadOnly;

  /// Marks property as write-only in requests.
  final bool isWriteOnly;

  /// Marks schema or field as deprecated.
  final bool isDeprecated;

  /// Creates an [ApiSchema] definition.
  const ApiSchema({
    this.type,
    this.format,
    this.title,
    this.description,
    this.properties,
    this.requiredProperties = const [],
    this.items,
    this.additionalProperties,
    this.enumValues,
    this.minimum,
    this.maximum,
    this.exclusiveMinimum,
    this.exclusiveMaximum,
    this.minLength,
    this.maxLength,
    this.pattern,
    this.minItems,
    this.maxItems,
    this.isNullable = false,
    this.defaultValue,
    this.example,
    this.ref,
    this.oneOf,
    this.anyOf,
    this.allOf,
    this.isReadOnly = false,
    this.isWriteOnly = false,
    this.isDeprecated = false,
  });

  /// Creates a string schema.
  factory ApiSchema.string({
    String? format,
    String? title,
    String? description,
    int? minLength,
    int? maxLength,
    String? pattern,
    List<Object?>? enumValues,
    bool isNullable = false,
    Object? defaultValue,
    Object? example,
    bool isDeprecated = false,
  }) {
    return ApiSchema(
      type: ApiSchemaType.string,
      format: format,
      title: title,
      description: description,
      minLength: minLength,
      maxLength: maxLength,
      pattern: pattern,
      enumValues: enumValues,
      isNullable: isNullable,
      defaultValue: defaultValue,
      example: example,
      isDeprecated: isDeprecated,
    );
  }

  /// Creates an integer schema.
  factory ApiSchema.integer({
    String? format,
    String? title,
    String? description,
    num? minimum,
    num? maximum,
    List<Object?>? enumValues,
    bool isNullable = false,
    Object? defaultValue,
    Object? example,
    bool isDeprecated = false,
  }) {
    return ApiSchema(
      type: ApiSchemaType.integer,
      format: format,
      title: title,
      description: description,
      minimum: minimum,
      maximum: maximum,
      enumValues: enumValues,
      isNullable: isNullable,
      defaultValue: defaultValue,
      example: example,
      isDeprecated: isDeprecated,
    );
  }

  /// Creates a number schema.
  factory ApiSchema.number({
    String? format,
    String? title,
    String? description,
    num? minimum,
    num? maximum,
    List<Object?>? enumValues,
    bool isNullable = false,
    Object? defaultValue,
    Object? example,
    bool isDeprecated = false,
  }) {
    return ApiSchema(
      type: ApiSchemaType.number,
      format: format,
      title: title,
      description: description,
      minimum: minimum,
      maximum: maximum,
      enumValues: enumValues,
      isNullable: isNullable,
      defaultValue: defaultValue,
      example: example,
      isDeprecated: isDeprecated,
    );
  }

  /// Creates a boolean schema.
  factory ApiSchema.boolean({
    String? title,
    String? description,
    bool isNullable = false,
    Object? defaultValue,
    Object? example,
    bool isDeprecated = false,
  }) {
    return ApiSchema(
      type: ApiSchemaType.boolean,
      title: title,
      description: description,
      isNullable: isNullable,
      defaultValue: defaultValue,
      example: example,
      isDeprecated: isDeprecated,
    );
  }

  /// Creates an array schema with element definition [items].
  factory ApiSchema.array({
    ApiSchema? items,
    String? title,
    String? description,
    int? minItems,
    int? maxItems,
    bool isNullable = false,
    Object? defaultValue,
    Object? example,
    bool isDeprecated = false,
  }) {
    return ApiSchema(
      type: ApiSchemaType.array,
      items: items,
      title: title,
      description: description,
      minItems: minItems,
      maxItems: maxItems,
      isNullable: isNullable,
      defaultValue: defaultValue,
      example: example,
      isDeprecated: isDeprecated,
    );
  }

  /// Creates an object schema with named [properties] and [requiredProperties].
  factory ApiSchema.object({
    Map<String, ApiSchema> properties = const {},
    List<String> requiredProperties = const [],
    Object? additionalProperties,
    String? title,
    String? description,
    bool isNullable = false,
    Object? example,
    bool isDeprecated = false,
  }) {
    return ApiSchema(
      type: ApiSchemaType.object,
      properties: properties,
      requiredProperties: requiredProperties,
      additionalProperties: additionalProperties,
      title: title,
      description: description,
      isNullable: isNullable,
      example: example,
      isDeprecated: isDeprecated,
    );
  }

  /// Creates a binary upload schema (`type: string, format: binary`).
  factory ApiSchema.binary({
    String? title,
    String? description,
    bool isNullable = false,
  }) {
    return ApiSchema(
      type: ApiSchemaType.binary,
      format: 'binary',
      title: title,
      description: description,
      isNullable: isNullable,
    );
  }

  /// Creates a `$ref` schema targeting `#/components/schemas/<schemaName>`.
  factory ApiSchema.ref(
    String schemaName, {
    String? description,
    bool isNullable = false,
  }) {
    final normalizedRef = schemaName.startsWith('#/')
        ? schemaName
        : '#/components/schemas/$schemaName';
    return ApiSchema(
      ref: normalizedRef,
      description: description,
      isNullable: isNullable,
    );
  }

  /// Whether this schema represents a binary upload payload.
  bool get isBinary => type == ApiSchemaType.binary || format == 'binary';

  /// Returns a copy of this schema with selected overrides.
  ApiSchema copyWith({
    ApiSchemaType? type,
    String? format,
    String? title,
    String? description,
    Map<String, ApiSchema>? properties,
    List<String>? requiredProperties,
    ApiSchema? items,
    Object? additionalProperties,
    List<Object?>? enumValues,
    num? minimum,
    num? maximum,
    num? exclusiveMinimum,
    num? exclusiveMaximum,
    int? minLength,
    int? maxLength,
    String? pattern,
    int? minItems,
    int? maxItems,
    bool? isNullable,
    Object? defaultValue,
    Object? example,
    String? ref,
    List<ApiSchema>? oneOf,
    List<ApiSchema>? anyOf,
    List<ApiSchema>? allOf,
    bool? isReadOnly,
    bool? isWriteOnly,
    bool? isDeprecated,
  }) {
    return ApiSchema(
      type: type ?? this.type,
      format: format ?? this.format,
      title: title ?? this.title,
      description: description ?? this.description,
      properties: properties ?? this.properties,
      requiredProperties: requiredProperties ?? this.requiredProperties,
      items: items ?? this.items,
      additionalProperties: additionalProperties ?? this.additionalProperties,
      enumValues: enumValues ?? this.enumValues,
      minimum: minimum ?? this.minimum,
      maximum: maximum ?? this.maximum,
      exclusiveMinimum: exclusiveMinimum ?? this.exclusiveMinimum,
      exclusiveMaximum: exclusiveMaximum ?? this.exclusiveMaximum,
      minLength: minLength ?? this.minLength,
      maxLength: maxLength ?? this.maxLength,
      pattern: pattern ?? this.pattern,
      minItems: minItems ?? this.minItems,
      maxItems: maxItems ?? this.maxItems,
      isNullable: isNullable ?? this.isNullable,
      defaultValue: defaultValue ?? this.defaultValue,
      example: example ?? this.example,
      ref: ref ?? this.ref,
      oneOf: oneOf ?? this.oneOf,
      anyOf: anyOf ?? this.anyOf,
      allOf: allOf ?? this.allOf,
      isReadOnly: isReadOnly ?? this.isReadOnly,
      isWriteOnly: isWriteOnly ?? this.isWriteOnly,
      isDeprecated: isDeprecated ?? this.isDeprecated,
    );
  }

  /// Returns a nullable copy of this schema.
  ApiSchema nullable() => copyWith(isNullable: true);

  /// Serializes this schema into an OpenAPI 3.1 / JSON Schema 2020-12 map.
  Map<String, Object?> toJson() {
    if (ref != null) {
      if (isNullable) {
        return <String, Object?>{
          if (description != null) 'description': description,
          'anyOf': <Map<String, Object?>>[
            <String, Object?>{'\$ref': ref},
            <String, Object?>{'type': 'null'},
          ],
        };
      }
      return <String, Object?>{
        '\$ref': ref,
        if (description != null) 'description': description,
      };
    }

    final json = <String, Object?>{};

    if (title != null) json['title'] = title;
    if (description != null) json['description'] = description;

    if (type != null) {
      json['type'] = isNullable
          ? <String>[type!.jsonType, 'null']
          : type!.jsonType;
    }

    final resolvedFormat =
        format ?? (type == ApiSchemaType.binary ? 'binary' : null);
    if (resolvedFormat != null) json['format'] = resolvedFormat;

    if (enumValues != null) json['enum'] = enumValues;
    if (minLength != null) json['minLength'] = minLength;
    if (maxLength != null) json['maxLength'] = maxLength;
    if (pattern != null) json['pattern'] = pattern;
    if (minimum != null) json['minimum'] = minimum;
    if (maximum != null) json['maximum'] = maximum;
    if (exclusiveMinimum != null) json['exclusiveMinimum'] = exclusiveMinimum;
    if (exclusiveMaximum != null) json['exclusiveMaximum'] = exclusiveMaximum;
    if (minItems != null) json['minItems'] = minItems;
    if (maxItems != null) json['maxItems'] = maxItems;

    if (properties != null) {
      json['properties'] = <String, Object?>{
        for (final entry in properties!.entries)
          entry.key: entry.value.toJson(),
      };
    }
    if (requiredProperties.isNotEmpty) {
      json['required'] = requiredProperties;
    }
    if (items != null) {
      json['items'] = items!.toJson();
    }
    if (additionalProperties != null) {
      json['additionalProperties'] = additionalProperties is ApiSchema
          ? (additionalProperties as ApiSchema).toJson()
          : additionalProperties;
    }
    if (oneOf != null) {
      json['oneOf'] = oneOf!.map((s) => s.toJson()).toList();
    }
    if (anyOf != null) {
      json['anyOf'] = anyOf!.map((s) => s.toJson()).toList();
    }
    if (allOf != null) {
      json['allOf'] = allOf!.map((s) => s.toJson()).toList();
    }
    if (defaultValue != null) json['default'] = defaultValue;
    if (example != null) json['example'] = example;
    if (isReadOnly) json['readOnly'] = true;
    if (isWriteOnly) json['writeOnly'] = true;
    if (isDeprecated) json['deprecated'] = true;

    return json;
  }
}
