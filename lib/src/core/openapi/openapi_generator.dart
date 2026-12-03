import 'dart:convert';

import '../http/request/request.dart';
import '../http/response/response.dart';
import '../routing/route.dart';
import '../routing/router.dart';
import 'api_schema.dart';
import 'route_openapi_metadata.dart';

/// OpenAPI 3.1 contact metadata.
class OpenApiContact {
  /// Identifying name of the contact person or organization.
  final String? name;

  /// URL pointing to the contact information.
  final String? url;

  /// Email address of the contact person or organization.
  final String? email;

  /// Creates an [OpenApiContact].
  const OpenApiContact({this.name, this.url, this.email});

  /// Serializes this contact object to JSON.
  Map<String, Object?> toJson() => <String, Object?>{
    if (name != null) 'name': name,
    if (url != null) 'url': url,
    if (email != null) 'email': email,
  };
}

/// OpenAPI 3.1 license metadata.
class OpenApiLicense {
  /// License name (e.g. `MIT`, `Apache-2.0`).
  final String name;

  /// SPDX license identifier.
  final String? identifier;

  /// URL to the license text.
  final String? url;

  /// Creates an [OpenApiLicense].
  const OpenApiLicense({required this.name, this.identifier, this.url});

  /// Serializes this license object to JSON.
  Map<String, Object?> toJson() => <String, Object?>{
    'name': name,
    if (identifier != null) 'identifier': identifier,
    if (url != null) 'url': url,
  };
}

/// OpenAPI 3.1 `info` object metadata.
class OpenApiInfo {
  /// Title of the API.
  final String title;

  /// Version of the OpenAPI document API (e.g. `1.0.0`).
  final String version;

  /// Short summary of the API.
  final String? summary;

  /// Detailed API description (supports CommonMark).
  final String? description;

  /// URL to the Terms of Service for the API.
  final String? termsOfService;

  /// Contact details for the exposed API.
  final OpenApiContact? contact;

  /// License information for the exposed API.
  final OpenApiLicense? license;

  /// Creates an [OpenApiInfo].
  const OpenApiInfo({
    required this.title,
    required this.version,
    this.summary,
    this.description,
    this.termsOfService,
    this.contact,
    this.license,
  });

  /// Serializes this info object to JSON.
  Map<String, Object?> toJson() => <String, Object?>{
    'title': title,
    'version': version,
    if (summary != null) 'summary': summary,
    if (description != null) 'description': description,
    if (termsOfService != null) 'termsOfService': termsOfService,
    if (contact != null) 'contact': contact!.toJson(),
    if (license != null) 'license': license!.toJson(),
  };
}

/// OpenAPI 3.1 `servers` entry.
class OpenApiServer {
  /// Base URL of the target server.
  final String url;

  /// Optional human-readable server description.
  final String? description;

  /// Creates an [OpenApiServer].
  const OpenApiServer({required this.url, this.description});

  /// Serializes this server entry to JSON.
  Map<String, Object?> toJson() => <String, Object?>{
    'url': url,
    if (description != null) 'description': description,
  };
}

/// OpenAPI 3.1 tag metadata.
class OpenApiTag {
  /// Name of the tag.
  final String name;

  /// Optional tag description.
  final String? description;

  /// Creates an [OpenApiTag].
  const OpenApiTag({required this.name, this.description});

  /// Serializes this tag entry to JSON.
  Map<String, Object?> toJson() => <String, Object?>{
    'name': name,
    if (description != null) 'description': description,
  };
}

/// OpenAPI 3.1 Security Scheme specification.
class OpenApiSecurityScheme {
  /// Component scheme key (e.g. `bearerAuth`, `apiKeyAuth`).
  final String name;

  /// OpenAPI security scheme type (`http`, `apiKey`, `oauth2`, `openIdConnect`).
  final String type;

  /// HTTP auth scheme name (e.g. `bearer`, `basic`).
  final String? scheme;

  /// Hint for bearer token format (e.g. `JWT`).
  final String? bearerFormat;

  /// Location for `apiKey` schemes (`header`, `query`, `cookie`).
  final String? inLocation;

  /// Parameter name for `apiKey` schemes (e.g. `X-API-Key`).
  final String? parameterName;

  /// Optional description.
  final String? description;

  /// Creates an [OpenApiSecurityScheme].
  const OpenApiSecurityScheme({
    required this.name,
    required this.type,
    this.scheme,
    this.bearerFormat,
    this.inLocation,
    this.parameterName,
    this.description,
  });

  /// Creates an HTTP Bearer JWT security scheme.
  factory OpenApiSecurityScheme.bearerJwt({
    String name = 'bearerAuth',
    String bearerFormat = 'JWT',
    String? description,
  }) {
    return OpenApiSecurityScheme(
      name: name,
      type: 'http',
      scheme: 'bearer',
      bearerFormat: bearerFormat,
      description: description,
    );
  }

  /// Creates an HTTP Basic authentication security scheme.
  factory OpenApiSecurityScheme.basic({
    String name = 'basicAuth',
    String? description,
  }) {
    return OpenApiSecurityScheme(
      name: name,
      type: 'http',
      scheme: 'basic',
      description: description,
    );
  }

  /// Creates an API key security scheme.
  factory OpenApiSecurityScheme.apiKey({
    required String parameterName,
    String name = 'apiKeyAuth',
    String inLocation = 'header',
    String? description,
  }) {
    return OpenApiSecurityScheme(
      name: name,
      type: 'apiKey',
      inLocation: inLocation,
      parameterName: parameterName,
      description: description,
    );
  }

  /// Serializes this security scheme into an OpenAPI 3.1 map.
  Map<String, Object?> toJson() => <String, Object?>{
    'type': type,
    if (scheme != null) 'scheme': scheme,
    if (bearerFormat != null) 'bearerFormat': bearerFormat,
    if (inLocation != null) 'in': inLocation,
    if (parameterName != null) 'name': parameterName,
    if (description != null) 'description': description,
  };
}

/// Generated OpenAPI 3.1.0 specification container.
class OpenApiDocument {
  /// Raw OpenAPI 3.1 JSON structure.
  final Map<String, Object?> data;

  /// Creates an [OpenApiDocument].
  const OpenApiDocument(this.data);

  /// Returns the underlying OpenAPI 3.1 map.
  Map<String, Object?> toJson() => data;

  /// Encodes the OpenAPI 3.1 document as a JSON string.
  String toJsonString({bool pretty = true}) {
    if (pretty) {
      return const JsonEncoder.withIndent('  ').convert(data);
    }
    return jsonEncode(data);
  }
}

/// Generates OpenAPI 3.1.0 specifications directly from a Khadem [Router].
class OpenApiGenerator {
  /// OpenAPI document specification version.
  static const String openApiVersion = '3.1.0';

  /// JSON Schema 2020-12 dialect identifier recommended by OpenAPI 3.1.
  static const String jsonSchemaDialect =
      'https://spec.openapis.org/oas/3.1/dialect/base';

  /// Document API metadata (`info` block).
  final OpenApiInfo info;

  /// Target servers list.
  final List<OpenApiServer> servers;

  /// Document-level tag definitions.
  final List<OpenApiTag> tags;

  /// Registered security schemes keyed into `components.securitySchemes`.
  final List<OpenApiSecurityScheme> securitySchemes;

  /// Default security requirements applied globally unless overridden.
  final List<Map<String, List<String>>> defaultSecurity;

  /// Whether routes without explicit [RouteOpenApiMetadata] are included.
  final bool includeUndocumentedRoutes;

  /// Whether to automatically include default `422` Problem Details responses on validated operations.
  final bool includeValidationProblemResponses;

  /// Creates an [OpenApiGenerator].
  const OpenApiGenerator({
    required this.info,
    this.servers = const [],
    this.tags = const [],
    this.securitySchemes = const [],
    this.defaultSecurity = const [],
    this.includeUndocumentedRoutes = true,
    this.includeValidationProblemResponses = true,
  });

  /// Builds an [OpenApiDocument] by inspecting all routes registered on [router].
  OpenApiDocument generate(Router router) {
    final paths = <String, Map<String, Object?>>{};
    final componentSchemas = <String, Map<String, Object?>>{};
    final usedOperationIds = <String>{};
    final discoveredTags = <String>{for (final tag in tags) tag.name};
    var usesProblemDetails = false;

    final orderedRoutes = List<Route>.from(router.routes)
      ..sort((a, b) {
        final pathCompare = a.path.compareTo(b.path);
        if (pathCompare != 0) return pathCompare;
        return a.method.compareTo(b.method);
      });

    for (final route in orderedRoutes) {
      final meta = route.openApi;
      if (meta?.excludeFromDocs ?? false) {
        continue;
      }
      if (!includeUndocumentedRoutes && meta == null) {
        continue;
      }

      if (meta != null) {
        for (final entry in meta.componentSchemas.entries) {
          componentSchemas[entry.key] = entry.value.toJson();
        }
        for (final tag in meta.tags) {
          discoveredTags.add(tag);
        }
      }

      final openApiPath = _toOpenApiPath(route.path);
      final methodKey = route.method.toLowerCase();
      final pathItem = paths.putIfAbsent(
        openApiPath,
        () => <String, Object?>{},
      );

      final operation = _buildOperation(
        route: route,
        meta: meta,
        componentSchemas: componentSchemas,
        usedOperationIds: usedOperationIds,
        onUsesProblemDetails: () => usesProblemDetails = true,
      );

      pathItem[methodKey] = operation;
    }

    if (usesProblemDetails && !componentSchemas.containsKey('ProblemDetails')) {
      componentSchemas['ProblemDetails'] = _problemDetailsSchema().toJson();
    }

    final resolvedTags = <Map<String, Object?>>[
      for (final tag in tags) tag.toJson(),
      for (final tagName in discoveredTags)
        if (!tags.any((t) => t.name == tagName))
          <String, Object?>{'name': tagName},
    ];

    final components = <String, Object?>{};
    if (componentSchemas.isNotEmpty) {
      components['schemas'] = componentSchemas;
    }
    if (securitySchemes.isNotEmpty) {
      components['securitySchemes'] = <String, Object?>{
        for (final scheme in securitySchemes) scheme.name: scheme.toJson(),
      };
    }

    final doc = <String, Object?>{
      'openapi': openApiVersion,
      'jsonSchemaDialect': jsonSchemaDialect,
      'info': info.toJson(),
      if (servers.isNotEmpty)
        'servers': servers.map((server) => server.toJson()).toList(),
      if (resolvedTags.isNotEmpty) 'tags': resolvedTags,
      'paths': paths,
      if (components.isNotEmpty) 'components': components,
      if (defaultSecurity.isNotEmpty) 'security': defaultSecurity,
    };

    return OpenApiDocument(doc);
  }

  Map<String, Object?> _buildOperation({
    required Route route,
    required RouteOpenApiMetadata? meta,
    required Map<String, Map<String, Object?>> componentSchemas,
    required Set<String> usedOperationIds,
    required void Function() onUsesProblemDetails,
  }) {
    final operation = <String, Object?>{};

    final operationId = _allocateOperationId(
      route: route,
      preferredId: meta?.operationId,
      usedOperationIds: usedOperationIds,
    );
    operation['operationId'] = operationId;

    if (meta?.summary != null) operation['summary'] = meta!.summary;
    if (meta?.description != null) operation['description'] = meta!.description;
    if (meta != null && meta.tags.isNotEmpty) operation['tags'] = meta.tags;
    if (meta?.isDeprecated ?? false) operation['deprecated'] = true;
    if (meta != null && meta.security.isNotEmpty) {
      operation['security'] = meta.security;
    }

    final parameters = _buildParameters(route, meta);
    if (parameters.isNotEmpty) {
      operation['parameters'] = parameters;
    }

    final reqBodySpec = meta?.requestBody;
    final canHaveBody = route.method != 'GET' && route.method != 'HEAD';
    if (reqBodySpec != null && canHaveBody) {
      operation['requestBody'] = _buildRequestBody(
        reqBodySpec,
        componentSchemas,
      );
    }

    operation['responses'] = _buildResponses(
      route: route,
      meta: meta,
      componentSchemas: componentSchemas,
      hasValidation:
          reqBodySpec != null || (meta?.parameters.isNotEmpty ?? false),
      onUsesProblemDetails: onUsesProblemDetails,
    );

    return operation;
  }

  List<Map<String, Object?>> _buildParameters(
    Route route,
    RouteOpenApiMetadata? meta,
  ) {
    final explicit = meta?.parameters ?? const <ApiParameter>[];
    final result = <Map<String, Object?>>[];
    final explicitPathNames = <String>{};

    for (final param in explicit) {
      if (param.location == ApiParameterLocation.path) {
        explicitPathNames.add(param.name);
      }
      result.add(param.toJson());
    }

    for (final paramName in route.paramNames) {
      if (!explicitPathNames.contains(paramName)) {
        result.add(ApiParameter.path(paramName).toJson());
      }
    }

    return result;
  }

  Map<String, Object?> _buildRequestBody(
    ApiRequestBodySpec spec,
    Map<String, Map<String, Object?>> componentSchemas,
  ) {
    final mediaType = spec.resolveContentType();
    Map<String, Object?> schemaJson;

    if (spec.componentSchemaName != null && spec.schema != null) {
      componentSchemas[spec.componentSchemaName!] = spec.schema!.toJson();
      schemaJson = ApiSchema.ref(spec.componentSchemaName!).toJson();
    } else if (spec.componentSchemaName != null) {
      schemaJson = ApiSchema.ref(spec.componentSchemaName!).toJson();
    } else if (spec.schema != null) {
      schemaJson = spec.schema!.toJson();
    } else {
      schemaJson = ApiSchema.object(additionalProperties: true).toJson();
    }

    return <String, Object?>{
      if (spec.description != null) 'description': spec.description,
      'required': spec.isRequired,
      'content': <String, Object?>{
        mediaType: <String, Object?>{
          'schema': schemaJson,
          if (spec.example != null) 'example': spec.example,
        },
      },
    };
  }

  Map<String, Object?> _buildResponses({
    required Route route,
    required RouteOpenApiMetadata? meta,
    required Map<String, Map<String, Object?>> componentSchemas,
    required bool hasValidation,
    required void Function() onUsesProblemDetails,
  }) {
    final responsesJson = <String, Object?>{};
    final specs = meta?.responses ?? const <int, ApiResponseSpec>{};

    if (specs.isEmpty) {
      final defaultStatus = route.method == 'POST' ? '201' : '200';
      responsesJson[defaultStatus] = <String, Object?>{
        'description': defaultStatus == '201'
            ? 'Resource created'
            : 'Successful response',
      };
    } else {
      final sortedCodes = specs.keys.toList()..sort();
      for (final code in sortedCodes) {
        final spec = specs[code]!;
        final entry = <String, Object?>{'description': spec.description};

        if (spec.schema != null || spec.componentSchemaName != null) {
          final Map<String, Object?> schemaJson;
          if (spec.componentSchemaName != null && spec.schema != null) {
            componentSchemas[spec.componentSchemaName!] = spec.schema!.toJson();
            schemaJson = ApiSchema.ref(spec.componentSchemaName!).toJson();
          } else if (spec.componentSchemaName != null) {
            schemaJson = ApiSchema.ref(spec.componentSchemaName!).toJson();
          } else {
            schemaJson = spec.schema!.toJson();
          }

          entry['content'] = <String, Object?>{
            spec.contentType: <String, Object?>{
              'schema': schemaJson,
              if (spec.example != null) 'example': spec.example,
            },
          };
        }

        responsesJson[code.toString()] = entry;
      }
    }

    if (includeValidationProblemResponses &&
        hasValidation &&
        !responsesJson.containsKey('422')) {
      onUsesProblemDetails();
      responsesJson['422'] = <String, Object?>{
        'description': 'Validation failed (RFC 7807 Problem Details)',
        'content': <String, Object?>{
          'application/problem+json': <String, Object?>{
            'schema': ApiSchema.ref('ProblemDetails').toJson(),
          },
        },
      };
    }

    return responsesJson;
  }

  static String _toOpenApiPath(String routePath) {
    return routePath.replaceAllMapped(
      RegExp(r':(\w+)'),
      (match) => '{${match.group(1)}}',
    );
  }

  static String _allocateOperationId({
    required Route route,
    required String? preferredId,
    required Set<String> usedOperationIds,
  }) {
    String candidate;
    if (preferredId != null && preferredId.isNotEmpty) {
      candidate = preferredId;
    } else if (route.isNamed) {
      candidate = route.name!.replaceAll(RegExp(r'[^a-zA-Z0-9_]+'), '_');
    } else {
      final pathSlug = route.path
          .replaceAll(':', '')
          .replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '_')
          .replaceAll(RegExp(r'^_+|_+$'), '');
      final methodLower = route.method.toLowerCase();
      candidate = pathSlug.isEmpty
          ? '${methodLower}_root'
          : '${methodLower}_$pathSlug';
    }

    var unique = candidate;
    var suffix = 2;
    while (usedOperationIds.contains(unique)) {
      unique = '${candidate}_$suffix';
      suffix++;
    }
    usedOperationIds.add(unique);
    return unique;
  }

  static ApiSchema _problemDetailsSchema() {
    return ApiSchema.object(
      title: 'ProblemDetails',
      description: 'RFC 7807 Problem Details error response.',
      properties: <String, ApiSchema>{
        'type': ApiSchema.string(format: 'uri'),
        'title': ApiSchema.string(),
        'status': ApiSchema.integer(),
        'detail': ApiSchema.string(),
        'instance': ApiSchema.string(isNullable: true),
        'details': ApiSchema.object(
          additionalProperties: true,
          isNullable: true,
        ),
      },
      requiredProperties: const ['title', 'status'],
    );
  }
}

/// Convenience [Router] helpers for serving OpenAPI 3.1 JSON and Swagger UI.
extension OpenApiRouterExtension on Router {
  /// Generates an [OpenApiDocument] for all routes registered on this router.
  OpenApiDocument toOpenApi({
    required OpenApiInfo info,
    List<OpenApiServer> servers = const [],
    List<OpenApiTag> tags = const [],
    List<OpenApiSecurityScheme> securitySchemes = const [],
    List<Map<String, List<String>>> defaultSecurity = const [],
    bool includeUndocumentedRoutes = true,
  }) {
    final generator = OpenApiGenerator(
      info: info,
      servers: servers,
      tags: tags,
      securitySchemes: securitySchemes,
      defaultSecurity: defaultSecurity,
      includeUndocumentedRoutes: includeUndocumentedRoutes,
    );
    return generator.generate(this);
  }

  /// Registers a `GET` endpoint (default `/openapi.json`) serving the live OpenAPI 3.1 spec.
  void serveOpenApi({
    required OpenApiInfo info,
    String path = '/openapi.json',
    List<OpenApiServer> servers = const [],
    List<OpenApiTag> tags = const [],
    List<OpenApiSecurityScheme> securitySchemes = const [],
    List<Map<String, List<String>>> defaultSecurity = const [],
    bool includeUndocumentedRoutes = true,
  }) {
    get(path, (Request req, Response res) async {
      final doc = toOpenApi(
        info: info,
        servers: servers,
        tags: tags,
        securitySchemes: securitySchemes,
        defaultSecurity: defaultSecurity,
        includeUndocumentedRoutes: includeUndocumentedRoutes,
      );
      res
          .header('Content-Type', 'application/json; charset=utf-8')
          .send(doc.toJsonString());
    }, openApi: const RouteOpenApiMetadata(excludeFromDocs: true));
  }

  /// Registers a `GET` endpoint (default `/docs`) rendering Swagger UI for [openApiPath].
  void serveSwaggerUi({
    String path = '/docs',
    String openApiPath = '/openapi.json',
    String title = 'API Documentation',
  }) {
    final safeTitle = _escapeHtml(title);
    final safeSpecUrl = jsonEncode(openApiPath);

    final html =
        '''
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>$safeTitle</title>
  <link rel="stylesheet" href="https://unpkg.com/swagger-ui-dist@5/swagger-ui.css">
</head>
<body>
  <div id="swagger-ui"></div>
  <script src="https://unpkg.com/swagger-ui-dist@5/swagger-ui-bundle.js"></script>
  <script>
    window.addEventListener('load', function () {
      window.ui = SwaggerUIBundle({
        url: $safeSpecUrl,
        dom_id: '#swagger-ui',
        presets: [SwaggerUIBundle.presets.apis]
      });
    });
  </script>
</body>
</html>
''';

    get(path, (Request req, Response res) async {
      res.html(html);
    }, openApi: const RouteOpenApiMetadata(excludeFromDocs: true));
  }

  static String _escapeHtml(String value) {
    return value
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&#39;');
  }
}
