import 'dart:convert';
import 'dart:io';

import 'package:khadem/container.dart';
import 'package:khadem/contracts.dart';
import 'package:khadem/http.dart';
import 'package:khadem/khadem.dart';
import 'package:khadem/openapi.dart';
import 'package:khadem/routing.dart';
import 'package:khadem/support.dart';
import 'package:khadem/validation.dart';
import 'package:test/test.dart';

class _CreateUserDto {
  final String name;
  final String email;
  final int age;

  const _CreateUserDto({
    required this.name,
    required this.email,
    required this.age,
  });

  static final RequestDto<_CreateUserDto> schema = RequestDto<_CreateUserDto>(
    name: 'CreateUserDto',
    description: 'Payload to create a user account',
    rules: <String, dynamic>{
      'name': 'required|string|min:2|max:80',
      'email': 'required|email',
      'age': <dynamic>[RequiredRule(), IntRule(), MinRule(18), MaxRule(120)],
    },
    fromMap: (Map<String, dynamic> data) => _CreateUserDto(
      name: data['name'] as String,
      email: data['email'] as String,
      age: (data['age'] as num).toInt(),
    ),
    example: <String, Object?>{
      'name': 'Khedr',
      'email': 'khedr@example.com',
      'age': 28,
    },
  );
}

class _SearchUsersDto {
  final String query;
  final int? page;

  const _SearchUsersDto({required this.query, this.page});

  static final RequestDto<_SearchUsersDto> schema = RequestDto<_SearchUsersDto>(
    name: 'SearchUsersDto',
    includeQuery: true,
    rules: <String, dynamic>{
      'q': 'required|string|min:1',
      'page': 'nullable|integer|min:1',
    },
    fromMap: (Map<String, dynamic> data) => _SearchUsersDto(
      query: data['q'] as String,
      page: data['page'] != null ? int.tryParse(data['page'].toString()) : null,
    ),
  );
}

class _StoreOrderRequest extends FormRequest {
  @override
  String get schemaName => 'StoreOrderRequest';

  @override
  String get schemaDescription => 'Order submission payload';

  @override
  Map<String, dynamic> rules() {
    return <String, dynamic>{
      'customer.email': 'required|email',
      'items': 'required|array|min_items:1',
      'items.*.sku': 'required|string|max:40',
      'items.*.qty': 'required|integer|min:1',
    };
  }
}

void main() {
  group('ApiSchema & ValidationRuleSchemaMapper', () {
    test(
      'maps primitive, enum, numeric, string, and nullable OpenAPI 3.1 types',
      () {
        final schema =
            ValidationRuleSchemaMapper.objectFromRules(<String, dynamic>{
              'email': 'required|email|max:120',
              'role': 'required|in:admin,editor,viewer',
              'score': 'numeric|min:0|max:100',
              'active': 'required|boolean',
              'bio': 'nullable|string|min:10|max:500',
              'pin': 'required|digits:6',
              'code': 'digits_between:4,8',
              'website': 'nullable|url',
              'id': 'required|uuid',
            }, title: 'ProfileInput');

        final json = schema.toJson();
        expect(json['type'], equals('object'));
        expect(json['title'], equals('ProfileInput'));
        expect(
          json['required'],
          containsAll(<String>['email', 'role', 'active', 'pin', 'id']),
        );
        expect(json['required'], isNot(contains('bio')));
        expect(json['required'], isNot(contains('website')));

        final props = json['properties']! as Map<String, Object?>;
        expect(
          props['email'],
          equals(<String, Object?>{
            'type': 'string',
            'format': 'email',
            'maxLength': 120,
          }),
        );
        expect(
          props['role'],
          equals(<String, Object?>{
            'type': 'string',
            'enum': <Object?>['admin', 'editor', 'viewer'],
          }),
        );
        expect(
          props['score'],
          equals(<String, Object?>{
            'type': 'number',
            'minimum': 0,
            'maximum': 100,
          }),
        );
        expect(props['active'], equals(<String, Object?>{'type': 'boolean'}));
        expect(
          props['bio'],
          equals(<String, Object?>{
            'type': <String>['string', 'null'],
            'minLength': 10,
            'maxLength': 500,
          }),
        );
        expect(
          props['pin'],
          equals(<String, Object?>{
            'type': 'string',
            'minLength': 6,
            'maxLength': 6,
            'pattern': r'^\d{6}$',
          }),
        );
        expect(
          props['code'],
          equals(<String, Object?>{
            'type': 'string',
            'minLength': 4,
            'maxLength': 8,
            'pattern': r'^\d{4,8}$',
          }),
        );
        expect(
          props['website'],
          equals(<String, Object?>{
            'type': <String>['string', 'null'],
            'format': 'uri',
          }),
        );
        expect(
          props['id'],
          equals(<String, Object?>{'type': 'string', 'format': 'uuid'}),
        );
      },
    );

    test('maps RuleBuilder, nested dot paths, wildcards, and file rules', () {
      final schema = ValidationRuleSchemaMapper.objectFromRules(
        <String, dynamic>{
          'username': RuleBuilder().required().string().min(3).max(30),
          'age': RuleBuilder().required().integer().min(18).max(99),
          'status': RuleBuilder().inList(<String>['open', 'closed']),
          'address.city': 'required|string|max:100',
          'address.zip': 'string|digits:5',
          'tags': 'required|array|min_items:1|max_items:5',
          'tags.*': 'string|max:20',
          'avatar': 'required|image',
        },
      );

      expect(
        ValidationRuleSchemaMapper.containsFileRules(<String, dynamic>{
          'avatar': 'required|image',
        }),
        isTrue,
      );

      final json = schema.toJson();
      final props = json['properties']! as Map<String, Object?>;

      expect(
        props['username'],
        equals(<String, Object?>{
          'type': 'string',
          'minLength': 3,
          'maxLength': 30,
        }),
      );
      expect(
        props['age'],
        equals(<String, Object?>{
          'type': 'integer',
          'minimum': 18,
          'maximum': 99,
        }),
      );
      expect(
        props['status'],
        equals(<String, Object?>{
          'type': 'string',
          'enum': <Object?>['open', 'closed'],
        }),
      );

      final address = props['address']! as Map<String, Object?>;
      expect(address['type'], equals('object'));
      expect(address['required'], equals(<String>['city']));

      final tags = props['tags']! as Map<String, Object?>;
      expect(tags['type'], equals('array'));
      expect(tags['minItems'], equals(1));
      expect(tags['maxItems'], equals(5));
      expect(
        tags['items'],
        equals(<String, Object?>{'type': 'string', 'maxLength': 20}),
      );

      expect(
        props['avatar'],
        equals(<String, Object?>{'type': 'string', 'format': 'binary'}),
      );
    });

    test('renders nullable \$ref using OpenAPI 3.1 anyOf', () {
      final nullableRef = ApiSchema.ref('User').nullable().toJson();
      expect(
        nullableRef,
        equals(<String, Object?>{
          'anyOf': <Map<String, Object?>>[
            <String, Object?>{'\$ref': '#/components/schemas/User'},
            <String, Object?>{'type': 'null'},
          ],
        }),
      );
    });

    test('FormRequest exposes OpenAPI 3.1 schema with nested arrays', () {
      final form = _StoreOrderRequest();
      final json = form.toOpenApiSchema().toJson();

      expect(json['title'], equals('StoreOrderRequest'));
      expect(json['description'], equals('Order submission payload'));

      final props = json['properties']! as Map<String, Object?>;
      final items = props['items']! as Map<String, Object?>;
      expect(items['type'], equals('array'));
      expect(items['minItems'], equals(1));

      final itemSchema = items['items']! as Map<String, Object?>;
      expect(itemSchema['type'], equals('object'));
      expect(itemSchema['required'], containsAll(<String>['sku', 'qty']));
    });
  });

  group('OpenApiGenerator', () {
    test('builds valid OpenAPI 3.1.0 document from Router & groups', () {
      final router = Router();

      router.group(
        prefix: '/api/v1',
        tags: const <String>['Users'],
        security: const <Map<String, List<String>>>[
          <String, List<String>>{'bearerAuth': <String>[]},
        ],
        routes: (Router api) {
          api.typedGet<_SearchUsersDto>(
            '/users',
            name: 'users.index',
            dto: _SearchUsersDto.schema,
            handler: (req, res, queryDto) async {
              res.sendJson(<String, Object?>{'q': queryDto.query});
            },
            openApi: RouteOpenApiMetadata(
              summary: 'List users',
              responses: <int, ApiResponseSpec>{
                200: ApiResponseSpec.ok(
                  description: 'Paginated user list',
                  schema: ApiSchema.array(
                    items: ApiSchema.ref('CreateUserDto'),
                  ),
                ),
              },
            ),
          );

          api.typedPost<_CreateUserDto>(
            '/users',
            name: 'users.store',
            dto: _CreateUserDto.schema,
            handler: (req, res, body) async {
              res.status(201).sendJson(<String, Object?>{'name': body.name});
            },
            openApi: RouteOpenApiMetadata(
              summary: 'Create user',
              responses: <int, ApiResponseSpec>{
                201: ApiResponseSpec.created(
                  componentSchemaName: 'UserResponse',
                  schema: ApiSchema.object(
                    properties: <String, ApiSchema>{
                      'id': ApiSchema.integer(),
                      'name': ApiSchema.string(),
                    },
                    requiredProperties: const <String>['id', 'name'],
                  ),
                ),
              },
            ),
          );

          api.get(
            '/users/:id',
            (req, res) async {},
            openApi: RouteOpenApiMetadata(
              summary: 'Get user by ID',
              parameters: <ApiParameter>[
                ApiParameter.path(
                  'id',
                  description: 'Numeric user ID',
                  schema: ApiSchema.integer(minimum: 1),
                ),
              ],
            ),
          );
        },
      );

      router.post(
        '/uploads',
        (req, res) async {},
        openApi: RouteOpenApiMetadata(
          tags: const <String>['Media'],
          requestBody: ApiRequestBodySpec.fromRules(<String, dynamic>{
            'file': 'required|image',
            'caption': 'nullable|string|max:120',
          }, schemaName: 'UploadMediaRequest'),
        ),
      );

      router.post('/request-dto-direct', (Request req, Response res) async {
        final dto = await req.validateDto(_CreateUserDto.schema);
        res.status(201).sendJson(<String, Object?>{'email': dto.email});
      });

      router.post('/form-validate-as', (Request req, Response res) async {
        final order = await _StoreOrderRequest().validateAs<String>(
          req,
          (Map<String, dynamic> data) =>
              (data['customer'] as Map<String, dynamic>)['email'] as String,
        );
        res.sendJson(<String, Object?>{'customerEmail': order});
      });

      router.serveOpenApi(
        info: const OpenApiInfo(title: 'Khadem API', version: '2.3.0'),
      );
      router.serveSwaggerUi(title: 'Khadem <Docs>');

      final doc = router.toOpenApi(
        info: const OpenApiInfo(
          title: 'Khadem API',
          version: '2.3.0',
          description: 'Typed API specification',
          contact: OpenApiContact(name: 'Khadem Team'),
          license: OpenApiLicense(name: 'MIT', identifier: 'MIT'),
        ),
        servers: const <OpenApiServer>[
          OpenApiServer(
            url: 'https://api.example.com',
            description: 'Production',
          ),
        ],
        securitySchemes: <OpenApiSecurityScheme>[
          OpenApiSecurityScheme.bearerJwt(),
        ],
      );

      final spec = doc.toJson();
      expect(spec['openapi'], equals('3.1.0'));
      expect(
        spec['jsonSchemaDialect'],
        equals('https://spec.openapis.org/oas/3.1/dialect/base'),
      );

      final paths = spec['paths']! as Map<String, Object?>;
      expect(paths.containsKey('/openapi.json'), isFalse);
      expect(paths.containsKey('/docs'), isFalse);
      expect(paths.containsKey('/api/v1/users'), isTrue);
      expect(paths.containsKey('/api/v1/users/{id}'), isTrue);
      expect(paths.containsKey('/uploads'), isTrue);

      final usersPath = paths['/api/v1/users']! as Map<String, Object?>;
      final getUsers = usersPath['get']! as Map<String, Object?>;
      expect(getUsers['operationId'], equals('users_index'));
      expect(getUsers['tags'], equals(<String>['Users']));
      expect(getUsers.containsKey('requestBody'), isFalse);
      final getParams = getUsers['parameters']! as List<Object?>;
      expect(getParams.length, equals(2));

      final postUsers = usersPath['post']! as Map<String, Object?>;
      expect(postUsers['operationId'], equals('users_store'));
      final postReqBody = postUsers['requestBody']! as Map<String, Object?>;
      final postContent = postReqBody['content']! as Map<String, Object?>;
      expect(postContent.containsKey('application/json'), isTrue);
      final postResponses = postUsers['responses']! as Map<String, Object?>;
      expect(postResponses.containsKey('201'), isTrue);
      expect(postResponses.containsKey('422'), isTrue);

      final uploadsPost =
          (paths['/uploads']! as Map<String, Object?>)['post']!
              as Map<String, Object?>;
      final uploadsContent =
          (uploadsPost['requestBody']! as Map<String, Object?>)['content']!
              as Map<String, Object?>;
      expect(uploadsContent.containsKey('multipart/form-data'), isTrue);

      final components = spec['components']! as Map<String, Object?>;
      final schemas = components['schemas']! as Map<String, Object?>;
      expect(schemas.containsKey('CreateUserDto'), isTrue);
      expect(schemas.containsKey('UserResponse'), isTrue);
      expect(schemas.containsKey('UploadMediaRequest'), isTrue);
      expect(schemas.containsKey('ProblemDetails'), isTrue);

      final securitySchemes =
          components['securitySchemes']! as Map<String, Object?>;
      expect(securitySchemes.containsKey('bearerAuth'), isTrue);
    });
  });

  group('Typed DTO HTTP integration', () {
    late HttpServer rawServer;
    late Router router;
    late int port;

    setUp(() async {
      final container = ServiceContainer();
      await Khadem.use(container);
      CoreServiceProvider().register(container);
      router = Router();

      router.typedPost<_CreateUserDto>(
        '/users',
        dto: _CreateUserDto.schema,
        handler: (req, res, body) async {
          res.status(201).sendJson(<String, Object?>{
            'name': body.name,
            'email': body.email,
            'age': body.age,
          });
        },
      );

      router.typedGet<_SearchUsersDto>(
        '/search',
        dto: _SearchUsersDto.schema,
        handler: (req, res, query) async {
          res.sendJson(<String, Object?>{'q': query.query, 'page': query.page});
        },
      );

      final deniedDto = RequestDto<_CreateUserDto>(
        name: 'DeniedDto',
        rules: _CreateUserDto.schema.rules,
        fromMap: _CreateUserDto.schema.fromMap,
        authorize: (Request _) => false,
      );

      router.typedPost<_CreateUserDto>(
        '/admin/users',
        dto: deniedDto,
        handler: (req, res, body) async {
          res.status(201).sendJson(<String, Object?>{'ok': true});
        },
      );

      router.post('/request-dto-direct', (Request req, Response res) async {
        final dto = await req.validateDto(_CreateUserDto.schema);
        res.status(201).sendJson(<String, Object?>{'email': dto.email});
      });

      router.post('/form-validate-as', (Request req, Response res) async {
        final order = await _StoreOrderRequest().validateAs<String>(
          req,
          (Map<String, dynamic> data) =>
              (data['customer'] as Map<String, dynamic>)['email'] as String,
        );
        res.sendJson(<String, Object?>{'customerEmail': order});
      });

      router.serveOpenApi(
        info: const OpenApiInfo(title: 'Test API', version: '1.0.0'),
      );
      router.serveSwaggerUi(title: 'Test <Swagger>');

      final processor = HttpRequestProcessor(
        router: router,
        globalMiddleware: MiddlewarePipeline(),
      );

      rawServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      port = rawServer.port;
      rawServer.listen((HttpRequest raw) async {
        final req = Request(raw);
        final res = Response(raw);
        try {
          await processor.handle(req, res);
        } catch (e, stack) {
          final handler = Khadem.make<ExceptionHandlerContract>();
          final result = await handler.handle(e, stack);
          if (!res.sent) {
            res.status(result.statusCode).sendJson(<String, Object?>{
              'title': result.title,
              'status': result.statusCode,
              'detail': result.message,
              if (result.details != null) 'details': result.details,
            });
          }
        }
      });
    });

    tearDown(() async {
      await rawServer.close(force: true);
    });

    Future<({int status, String body, ContentType? contentType})> sendHttp(
      String method,
      String path, {
      Map<String, Object?>? jsonBody,
    }) async {
      final client = HttpClient();
      try {
        final request = await client.open(
          method,
          InternetAddress.loopbackIPv4.address,
          port,
          path,
        );
        if (jsonBody != null) {
          request.headers.contentType = ContentType.json;
          request.write(jsonEncode(jsonBody));
        }
        final response = await request.close();
        final body = await utf8.decodeStream(response);
        return (
          status: response.statusCode,
          body: body,
          contentType: response.headers.contentType,
        );
      } finally {
        client.close();
      }
    }

    test(
      'hydrates valid DTO payload and rejects invalid payload with 422',
      () async {
        final ok = await sendHttp(
          'POST',
          '/users',
          jsonBody: <String, Object?>{
            'name': 'Khedr',
            'email': 'khedr@example.com',
            'age': 28,
          },
        );
        expect(ok.status, equals(201));
        final okJson = jsonDecode(ok.body) as Map<String, dynamic>;
        expect(okJson['name'], equals('Khedr'));
        expect(okJson['age'], equals(28));

        final invalid = await sendHttp(
          'POST',
          '/users',
          jsonBody: <String, Object?>{
            'name': 'A',
            'email': 'not-an-email',
            'age': 12,
          },
        );
        expect(invalid.status, equals(422));
      },
    );

    test('validates typed query DTO and enforces authorize hook', () async {
      final search = await sendHttp('GET', '/search?q=dart&page=2');
      expect(search.status, equals(200));
      final searchJson = jsonDecode(search.body) as Map<String, dynamic>;
      expect(searchJson['q'], equals('dart'));
      expect(searchJson['page'], equals(2));

      final unauthorized = await sendHttp(
        'POST',
        '/admin/users',
        jsonBody: <String, Object?>{
          'name': 'Khedr',
          'email': 'khedr@example.com',
          'age': 28,
        },
      );
      expect(unauthorized.status, equals(401));
    });

    test('serves OpenAPI 3.1 JSON and escaped Swagger UI HTML', () async {
      final specRes = await sendHttp('GET', '/openapi.json');
      expect(specRes.status, equals(200));
      final spec = jsonDecode(specRes.body) as Map<String, dynamic>;
      expect(spec['openapi'], equals('3.1.0'));
      final paths = spec['paths']! as Map<String, dynamic>;
      expect(paths.containsKey('/users'), isTrue);
      expect(paths.containsKey('/search'), isTrue);

      final docsRes = await sendHttp('GET', '/docs');
      expect(docsRes.status, equals(200));
      expect(docsRes.body, contains('&lt;Swagger&gt;'));
      expect(docsRes.body, contains('"/openapi.json"'));
    });

    test(
      'supports Request.validateDto and FormRequest.validateAs helpers',
      () async {
        final direct = await sendHttp(
          'POST',
          '/request-dto-direct',
          jsonBody: <String, Object?>{
            'name': 'Ali',
            'email': 'ali@example.com',
            'age': 24,
          },
        );
        expect(direct.status, equals(201));
        expect(
          (jsonDecode(direct.body) as Map<String, dynamic>)['email'],
          equals('ali@example.com'),
        );

        final formAs = await sendHttp(
          'POST',
          '/form-validate-as',
          jsonBody: <String, Object?>{
            'customer': <String, Object?>{'email': 'buyer@example.com'},
            'items': <Map<String, Object?>>[
              <String, Object?>{'sku': 'SKU-1', 'qty': 2},
            ],
          },
        );
        expect(formAs.status, equals(200));
        expect(
          (jsonDecode(formAs.body) as Map<String, dynamic>)['customerEmail'],
          equals('buyer@example.com'),
        );
      },
    );
  });
}
