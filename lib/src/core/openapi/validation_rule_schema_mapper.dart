import '../../contracts/validation/rule.dart';
import '../../support/validation_rules/in_rule.dart';
import '../../support/validation_rules/max.dart';
import '../../support/validation_rules/min.dart';
import '../../support/validation_rules/regex.dart';
import '../../support/validation_rules/string_rules.dart';
import '../validation/rule_builder.dart';
import 'api_schema.dart';

/// Represents a parsed field schema along with requirement and upload flags.
class FieldSchemaResult {
  /// The generated OpenAPI 3.1 schema for the field.
  final ApiSchema schema;

  /// Whether the field is required on its parent object.
  final bool isRequired;

  /// Whether the field expects a binary file upload.
  final bool hasFile;

  /// Creates a [FieldSchemaResult].
  const FieldSchemaResult({
    required this.schema,
    required this.isRequired,
    required this.hasFile,
  });
}

class _ParsedRuleToken {
  final String name;
  final List<String> args;
  final Rule? ruleInstance;

  const _ParsedRuleToken(this.name, [this.args = const [], this.ruleInstance]);
}

class _ObjectSchemaNode {
  final Map<String, _FieldNode> properties = <String, _FieldNode>{};
  final Set<String> requiredKeys = <String>{};
}

class _FieldNode {
  FieldSchemaResult? leaf;
  _ObjectSchemaNode? nestedObject;
  _FieldNode? arrayItems;
}

/// Converts Khadem validation rule maps into OpenAPI 3.1 [ApiSchema] trees.
class ValidationRuleSchemaMapper {
  ValidationRuleSchemaMapper._();

  /// Translates a Khadem validation rule map into an [ApiSchemaType.object] schema.
  ///
  /// Supports flat fields, dotted nested paths (`user.email`), and wildcard array
  /// definitions (`tags.*`, `items.*.product_id`).
  static ApiSchema objectFromRules(
    Map<String, dynamic> rules, {
    String? title,
    String? description,
  }) {
    final root = _ObjectSchemaNode();

    for (final entry in rules.entries) {
      final segments = entry.key.split('.');
      final parsedField = fieldFromRules(entry.value);
      _insertPath(root, segments, 0, parsedField);
    }

    return _materializeObject(root, title: title, description: description);
  }

  /// Returns `true` if any rule in [rules] expects a file or image upload.
  static bool containsFileRules(Map<String, dynamic> rules) {
    for (final definition in rules.values) {
      if (fieldFromRules(definition).hasFile) {
        return true;
      }
    }
    return false;
  }

  /// Converts a single rule definition (`String`, `List`, `Rule`, or `RuleBuilder`)
  /// into a [FieldSchemaResult].
  static FieldSchemaResult fieldFromRules(Object? ruleDefinition) {
    final tokens = _tokenize(ruleDefinition);

    ApiSchemaType schemaType = ApiSchemaType.string;
    var hasExplicitType = false;
    String? format;
    var isRequired = false;
    var isSometimes = false;
    var isNullable = false;
    var hasFile = false;
    num? minConstraint;
    num? maxConstraint;
    int? minItems;
    int? maxItems;
    String? pattern;
    List<Object?>? enumValues;

    for (final token in tokens) {
      switch (token.name) {
        case 'required':
          isRequired = true;
          break;
        case 'sometimes':
          isSometimes = true;
          break;
        case 'nullable':
          isNullable = true;
          break;
        case 'int':
        case 'integer':
          schemaType = ApiSchemaType.integer;
          hasExplicitType = true;
          break;
        case 'numeric':
          schemaType = ApiSchemaType.number;
          hasExplicitType = true;
          break;
        case 'bool':
        case 'boolean':
          schemaType = ApiSchemaType.boolean;
          hasExplicitType = true;
          break;
        case 'array':
        case 'list':
          schemaType = ApiSchemaType.array;
          hasExplicitType = true;
          break;
        case 'map':
          schemaType = ApiSchemaType.object;
          hasExplicitType = true;
          break;
        case 'file':
        case 'image':
          schemaType = ApiSchemaType.binary;
          format = 'binary';
          hasExplicitType = true;
          hasFile = true;
          break;
        case 'string':
        case 'alpha':
        case 'alpha_num':
        case 'alpha_dash':
        case 'starts_with':
        case 'ends_with':
        case 'credit_card':
        case 'phone':
        case 'json':
        case 'confirmed':
          if (!hasExplicitType) {
            schemaType = ApiSchemaType.string;
            hasExplicitType = true;
          }
          break;
        case 'email':
          schemaType = ApiSchemaType.string;
          format ??= 'email';
          hasExplicitType = true;
          break;
        case 'url':
        case 'active_url':
          schemaType = ApiSchemaType.string;
          format ??= 'uri';
          hasExplicitType = true;
          break;
        case 'uuid':
          schemaType = ApiSchemaType.string;
          format ??= 'uuid';
          hasExplicitType = true;
          break;
        case 'date':
        case 'date_format':
          schemaType = ApiSchemaType.string;
          format ??= 'date-time';
          hasExplicitType = true;
          break;
        case 'ip':
          schemaType = ApiSchemaType.string;
          format ??= 'ip';
          hasExplicitType = true;
          break;
        case 'ipv4':
          schemaType = ApiSchemaType.string;
          format ??= 'ipv4';
          hasExplicitType = true;
          break;
        case 'ipv6':
          schemaType = ApiSchemaType.string;
          format ??= 'ipv6';
          hasExplicitType = true;
          break;
        case 'password':
          schemaType = ApiSchemaType.string;
          format ??= 'password';
          hasExplicitType = true;
          final instance = token.ruleInstance;
          if (instance is PasswordRule) {
            minConstraint ??= instance.minLength;
          } else {
            minConstraint ??= 8;
          }
          break;
        case 'min':
          final parsed = _extractNumberArg(
            token,
            fallback: token.ruleInstance is MinRule
                ? (token.ruleInstance! as MinRule).minValue
                : null,
          );
          if (parsed != null) {
            minConstraint = parsed;
          }
          break;
        case 'max':
          final parsed = _extractNumberArg(
            token,
            fallback: token.ruleInstance is MaxRule
                ? (token.ruleInstance! as MaxRule).maxValue
                : null,
          );
          if (parsed != null) {
            maxConstraint = parsed;
          }
          break;
        case 'min_items':
          final parsed = _extractNumberArg(token);
          if (parsed != null) {
            minItems = parsed.toInt();
          }
          break;
        case 'max_items':
          final parsed = _extractNumberArg(token);
          if (parsed != null) {
            maxItems = parsed.toInt();
          }
          break;
        case 'in':
          final instance = token.ruleInstance;
          if (instance is InRule && instance.allowedValues != null) {
            enumValues = List<Object?>.from(instance.allowedValues!);
          } else if (token.args.isNotEmpty) {
            enumValues = List<Object?>.from(token.args);
          }
          break;
        case 'regex':
          final instance = token.ruleInstance;
          if (instance is RegexRule && instance.pattern != null) {
            pattern = instance.pattern;
          } else if (token.args.isNotEmpty) {
            pattern = token.args.join(',');
          }
          break;
        case 'digits':
          schemaType = ApiSchemaType.string;
          hasExplicitType = true;
          final len = _extractNumberArg(token)?.toInt();
          if (len != null && len >= 0) {
            minConstraint = len;
            maxConstraint = len;
            pattern = '^\\d{$len}\$';
          }
          break;
        case 'digits_between':
          schemaType = ApiSchemaType.string;
          hasExplicitType = true;
          if (token.args.length >= 2) {
            final low = int.tryParse(token.args[0].trim());
            final high = int.tryParse(token.args[1].trim());
            if (low != null && high != null && low >= 0 && high >= low) {
              minConstraint = low;
              maxConstraint = high;
              pattern = '^\\d{$low,$high}\$';
            }
          }
          break;
        case 'accepted':
          schemaType = ApiSchemaType.boolean;
          hasExplicitType = true;
          break;
      }
    }

    final normalizedEnum = _normalizeEnumValues(enumValues, schemaType);

    final ApiSchema schema;
    switch (schemaType) {
      case ApiSchemaType.integer:
        schema = ApiSchema.integer(
          minimum: minConstraint,
          maximum: maxConstraint,
          enumValues: normalizedEnum,
          isNullable: isNullable,
        );
        break;
      case ApiSchemaType.number:
        schema = ApiSchema.number(
          minimum: minConstraint,
          maximum: maxConstraint,
          enumValues: normalizedEnum,
          isNullable: isNullable,
        );
        break;
      case ApiSchemaType.boolean:
        schema = ApiSchema.boolean(isNullable: isNullable);
        break;
      case ApiSchemaType.array:
        schema = ApiSchema.array(
          minItems: minItems ?? minConstraint?.toInt(),
          maxItems: maxItems ?? maxConstraint?.toInt(),
          isNullable: isNullable,
        );
        break;
      case ApiSchemaType.object:
        schema = ApiSchema.object(
          additionalProperties: true,
          isNullable: isNullable,
        );
        break;
      case ApiSchemaType.binary:
        schema = ApiSchema.binary(isNullable: isNullable);
        break;
      case ApiSchemaType.string:
        schema = ApiSchema.string(
          format: format,
          minLength: minConstraint?.toInt(),
          maxLength: maxConstraint?.toInt(),
          pattern: pattern,
          enumValues: normalizedEnum,
          isNullable: isNullable,
        );
        break;
    }

    return FieldSchemaResult(
      schema: schema,
      isRequired: isRequired && !isSometimes,
      hasFile: hasFile,
    );
  }

  static List<_ParsedRuleToken> _tokenize(Object? ruleDefinition) {
    final tokens = <_ParsedRuleToken>[];
    if (ruleDefinition is String) {
      for (final raw in ruleDefinition.split('|')) {
        final trimmed = raw.trim();
        if (trimmed.isEmpty || trimmed == 'bail') continue;
        tokens.add(_parseStringToken(trimmed));
      }
    } else if (ruleDefinition is RuleBuilder) {
      return _tokenize(ruleDefinition.build());
    } else if (ruleDefinition is List) {
      for (final item in ruleDefinition) {
        if (item is String) {
          tokens.addAll(_tokenize(item));
        } else if (item is RuleBuilder) {
          tokens.addAll(_tokenize(item.build()));
        } else if (item is Rule) {
          tokens.add(_parseRuleObject(item));
        }
      }
    } else if (ruleDefinition is Rule) {
      tokens.add(_parseRuleObject(ruleDefinition));
    }
    return tokens;
  }

  static _ParsedRuleToken _parseStringToken(String raw) {
    final colonIndex = raw.indexOf(':');
    if (colonIndex == -1) {
      return _ParsedRuleToken(raw.toLowerCase());
    }
    final name = raw.substring(0, colonIndex).trim().toLowerCase();
    final argString = raw.substring(colonIndex + 1);
    final args = name == 'regex' ? <String>[argString] : argString.split(',');
    return _ParsedRuleToken(name, args);
  }

  static _ParsedRuleToken _parseRuleObject(Rule rule) {
    final sig = rule.signature;
    final colonIndex = sig.indexOf(':');
    final name = (colonIndex == -1 ? sig : sig.substring(0, colonIndex))
        .trim()
        .toLowerCase();
    return _ParsedRuleToken(name, const [], rule);
  }

  static num? _extractNumberArg(_ParsedRuleToken token, {num? fallback}) {
    if (fallback != null) return fallback;
    if (token.args.isEmpty) return null;
    return num.tryParse(token.args.first.trim());
  }

  static List<Object?>? _normalizeEnumValues(
    List<Object?>? rawValues,
    ApiSchemaType type,
  ) {
    if (rawValues == null) return null;
    if (type == ApiSchemaType.integer) {
      return rawValues
          .map((value) => int.tryParse(value.toString()) ?? value)
          .toList();
    }
    if (type == ApiSchemaType.number) {
      return rawValues
          .map((value) => num.tryParse(value.toString()) ?? value)
          .toList();
    }
    if (type == ApiSchemaType.boolean) {
      return rawValues.map((value) {
        final str = value.toString().toLowerCase();
        if (str == 'true' || str == '1') return true;
        if (str == 'false' || str == '0') return false;
        return value;
      }).toList();
    }
    return rawValues;
  }

  static void _insertPath(
    _ObjectSchemaNode node,
    List<String> segments,
    int index,
    FieldSchemaResult fieldResult,
  ) {
    final key = segments[index];
    final isLast = index == segments.length - 1;

    if (key == '*') {
      return;
    }

    final fieldNode = node.properties.putIfAbsent(key, _FieldNode.new);

    if (isLast) {
      fieldNode.leaf = fieldResult;
      if (fieldResult.isRequired) {
        node.requiredKeys.add(key);
      }
      return;
    }

    final nextSegment = segments[index + 1];
    if (nextSegment == '*') {
      fieldNode.leaf ??= const FieldSchemaResult(
        schema: ApiSchema(type: ApiSchemaType.array),
        isRequired: false,
        hasFile: false,
      );
      fieldNode.arrayItems ??= _FieldNode();
      if (index + 1 == segments.length - 1) {
        fieldNode.arrayItems!.leaf = fieldResult;
      } else {
        fieldNode.arrayItems!.nestedObject ??= _ObjectSchemaNode();
        _insertPath(
          fieldNode.arrayItems!.nestedObject!,
          segments,
          index + 2,
          fieldResult,
        );
      }
      return;
    }

    fieldNode.nestedObject ??= _ObjectSchemaNode();
    _insertPath(fieldNode.nestedObject!, segments, index + 1, fieldResult);
  }

  static ApiSchema _materializeObject(
    _ObjectSchemaNode node, {
    String? title,
    String? description,
    bool isNullable = false,
  }) {
    final properties = <String, ApiSchema>{};
    for (final entry in node.properties.entries) {
      properties[entry.key] = _materializeField(entry.value);
    }

    return ApiSchema.object(
      title: title,
      description: description,
      properties: properties,
      requiredProperties: node.requiredKeys.toList(),
      isNullable: isNullable,
    );
  }

  static ApiSchema _materializeField(_FieldNode node) {
    if (node.arrayItems != null) {
      final itemSchema = _materializeField(node.arrayItems!);
      final base = node.leaf?.schema;
      return ApiSchema.array(
        items: itemSchema,
        minItems: base?.minItems,
        maxItems: base?.maxItems,
        isNullable: base?.isNullable ?? false,
        description: base?.description,
      );
    }

    if (node.nestedObject != null) {
      final base = node.leaf?.schema;
      return _materializeObject(
        node.nestedObject!,
        title: base?.title,
        description: base?.description,
        isNullable: base?.isNullable ?? false,
      );
    }

    return node.leaf?.schema ?? ApiSchema.string();
  }
}
