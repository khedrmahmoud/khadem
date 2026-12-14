## [2.4.0] - 2026-12-14

### Added
- **Observability & OpenTelemetry (`package:khadem/observability.dart`)**: Added `TracingManager` with W3C `traceparent` propagation and `OtlpHttpSpanExporter` (`OTLP/HTTP` JSON export), `CorrelationContext` (`X-Request-Id`), `MetricsRegistry` with Prometheus exposition (`/metrics`), Kubernetes health probes (`/health`, `/health/live`, `/health/ready`) via `HealthCheckRegistry` and `ObservabilityRouter`, plus `RequestIdMiddleware`, `TracingMiddleware`, and `MetricsMiddleware`.
- **Context-Aware Structured JSON Logging**: Upgraded `JsonLogFormatter` to emit structured JSON using `JsonEncoder` and automatically inject active `CorrelationContext` fields (`request_id`, `trace_id`, `span_id`).
- **First-Party Portless Testing Harness (`package:khadem/testing.dart`)**: Added `TestClient` (`TestClient.fromServer`, `TestClient.routes`), fluent `TestResponse` assertions, full in-memory HTTP primitives (`InMemoryHttpRequest`, `InMemoryHttpResponse`, `InMemoryHttpHeaders`, `InMemoryHttpSession`) without binding TCP sockets, and `DatabaseTestTransaction` with automatic transaction rollback and in-memory SQLite test isolation.
- **Environment & Project Diagnostics (`khadem doctor`)**: Added `DoctorService` (`DoctorReport`, `DoctorCheckResult`) and `DoctorCommand` (`--path`, `--env-file`, `--check-connections`, `--strict`, `--json`) to verify Dart SDK compatibility, `pubspec.yaml`, `config/` presence, `storage/` write permissions, `SecurityAuditService` compliance, and live SQLite/DB/Redis connectivity probes.

### Changed
- **Server Pipeline Introspection**: Exposed `router`, `globalMiddleware`, and `staticHandler` getters on `Server` to enable portless in-memory execution via `TestClient.fromServer`.

### Fixed
- **`packages/s3_storage` Presigned URL & Streaming Hardening**: Fixed `AwsSignatureV4.presignUri` to emit strict RFC 3986 percent-encoding (`%20` instead of `+`) matching canonical signatures, introduced `CanonicalRequest.buildCanonicalUriFromUriPath` to avoid double percent-encoding keys containing spaces/reserved characters, forwarded `dateTime` to presigned helpers, validated multipart `partNumber` (`1..10000`) and `PartStreamChunker` positive `minPartSize`, and propagated `bodyStream` errors safely in `S3HttpClient`.

## [2.3.0] - 2026-12-03

### Added
- **First-Party PostgreSQL Driver & Connection Pooling**: Added `PostgreSQLConnection`, `PostgreSQLGrammar`, and `PostgreSQLSchemaBuilder` (via `postgres: ^3.5.7`) with typed bindings and SQL dialect support, plus bounded `DatabaseConnectionPool` (`ConnectionPoolConfig`) and read/write replica routing (`readTable` / `writeTable` with sticky-write tracking in `DatabaseManager`).
- **ORM & Migration Integrity**: Added database transaction savepoints (`SavepointConnection`), optimistic locking (`OptimisticLockException`), soft-delete global query scopes (`SoftDeletes`), development-mode `NPlusOneDetector` (`NPlusOneMode`, `NPlusOneQueryException`), and migration advisory locks (`MigrationLock`).
- **Smart Database Seeding Ecosystem**: Added dependency-ordered seeder execution (`SeederDependencyResolver`), cycle detection, `SeederContext`, `SeederTracker`, `SeederReport`, `FakeData`, `ModelFactory`, and upgraded `khadem db:seed` CLI support.
- **Typed APIs & OpenAPI 3.1**: Added `RequestDto<T>`, `Router.typedGet`/`typedPost`/`typedPut`/`typedPatch`/`typedDelete`, `Request.validateDto`, `FormRequest.toOpenApiSchema`/`validateAs`, `ValidationRuleSchemaMapper` (mapping string rules, `RuleBuilder`, `Rule` instances, dotted paths, wildcard arrays, and file uploads to OpenAPI 3.1 / JSON Schema 2020-12), `OpenApiGenerator`, `router.serveOpenApi`, and `router.serveSwaggerUi`.
- **Native TLS, Response Compression & Rolling Restarts**: Added `TlsConfig` (`HttpServer.bindSecure` + ALPN `['h2', 'http/1.1']`), `CompressionMiddleware` (`ResponseCompressionCodec.gzip` / `deflate` with RFC 9110 `q`-value negotiation, `Vary: Accept-Encoding`, `Cache-Control: no-transform`, and streaming support in `ResponseBody`), `ServerLifecycle.gracefulStop`, and zero-downtime sequential `ServerCluster.rollingRestart()`.

### Changed
- **Eliminated `dart:mirrors` for Full Pub.dev Compliance & AOT Support**: Replaced all mirror usage in CLI command auto-discovery, configuration loading, and project seeder execution with `DartScriptRunner` (`Isolate.spawnUri` + AOT subprocess fallback).
- **Updated SDK & Dependency Constraints**: Raised minimum Dart SDK to `>=3.10.0 <4.0.0`, upgraded direct constraints (`mysql1: ^0.23.0`, `sqlite3: ^3.9.2`, `timezone: ^0.11.2`), removed unused `package_config`, and updated CI to Dart `stable`.

### Fixed
- **Nested Validation Field Extraction**: Updated `RequestValidator` to resolve root keys from dotted and wildcard rule paths (`customer.email`, `items.*.sku`) rather than dropping nested validated objects.
- **Dependency Deprecations**: Migrated `mysql1` `row.fields` to `row.toColumnMap()` and `sqlite3` `dispose()` calls to `close()`.
- **Windows Test Runner Stability**: Avoided `native_assets_bundling` DLL lock collisions in CLI version subprocess tests and widened CI timing test margins.

## [2.2.0] - 2026-12-03

### Security
- **Zero-Trust Security Audit**: Added `Khadem.verifyProductionSecurity()` and the `khadem security:audit` CLI command (with `--strict` mode) to validate production security invariants at startup and in CI.
- **PBKDF2-HMAC-SHA256 Password Hashing**: Switched `HashHelper.hash()` and `HashPasswordVerifier` to salted PBKDF2-HMAC-SHA256 (120,000 iterations default) while supporting constant-time verification and `needsRehash()` migration from legacy hashes.
- **Authorization (`Gate` & `Policy`)**: Introduced fail-closed `Gate`, AOT-safe `Policy<T>`, `Gate.userMap()`, and `AuthorizeMiddleware` for route-level permission enforcement.
- **Multi-Factor Authentication (TOTP) & Refresh Token Rotation**: Added RFC 6238 `TotpService`, `Base32Codec`, single-use recovery codes, and JWT refresh token reuse detection with full session family revocation (`invalidateSession`).
- **Fail-Closed Trusted Proxies**: Introduced `TrustedProxyConfig` and `TrustedProxyMiddleware` with CIDR validation, right-to-left `X-Forwarded-For` resolution, and protection against spoofed `X-Forwarded-Proto` reflection on `req.isHttps`.
- **CSRF & Modern OWASP Headers**: Added double-submit cookie `CsrfMiddleware` (preserving existing `Set-Cookie` headers) and updated `SecurityHeadersMiddleware` defaults (`X-XSS-Protection: 0`, `Permissions-Policy`, COOP, CORP, HSTS, optional CSP).
- **Distributed Rate Limiting**: Added `RateLimitStore`, `InMemoryRateLimitStore`, sliding-window `CacheRateLimitStore`, and `DistributedRateLimitMiddleware` with explicit failure modes (`fallbackToMemory`, `failClosed`, `failOpen`).

### Added
- **Standalone S3 Storage Package (`packages/s3_storage`)**: Added framework-agnostic S3-compatible client supporting AWS SigV4 signing, multipart stream uploads, presigned GET/PUT URLs, retry policies, and XML parsing for AWS S3, MinIO, Cloudflare R2, and Backblaze B2.
- **Smart Migrator Schema Updates**: Added live schema inspection (`SchemaInspector`), diff calculation (`TableDiff`), `RecordingSchemaBuilder`, automatic `CREATE` to `ALTER TABLE` conversion on existing tables, and column-safe rollbacks across MySQL and SQLite.
- **Reactive Event-Driven Queue Worker**: Added instant `onJobPushed` worker wake-up, configurable worker `concurrency`, and dedicated Dart Isolate execution via `ShouldRunInIsolate` (`runInIsolate`) and `Isolate.run()`.
- **Localization Enhancements**: Added nested and array field label fallback (`groups.0.name` -> `groups.name` -> `name`), regional base locale fallback (`en-US` -> `en`), and `APP_FALLBACK_LOCALE` environment configuration.
- **Governance & CI Standards**: Added `GIT_WORKFLOW.md`, `CODING_STANDARDS.md`, `RELEASE_AND_LAUNCH.md`, `SECURITY.md`, `ROADMAP.md`, issue templates, and GitHub Actions CI & release-tag checks.

### Fixed
- **UTC `DateTimeCast` Symmetry**: Reconstructed stored bare timestamps (`YYYY-MM-DD HH:MM:SS`) as UTC in `DateTimeCast.get()` without shifting inputs that already carry an explicit timezone offset.
- **Schema Diff & Query Interface Consistency**: Normalized boolean/null default comparisons in `TableDiff`, exposed `orderByRaw` on `QueryBuilderInterface`, and parsed `Accept-Language` primary subtags safely in `SetLocaleMiddleware`.
- **CLI Static Analysis & Formatting**: Awaited command registry async dispatch and resolved repo-wide lint/formatting findings.
- **CLI Version Metadata Resolution**: Fixed `KhademPackageMetadataLoader` and `VersionCommand` to resolve `package:khadem` and script paths reliably via `Isolate.resolvePackageUriSync` (plus release fallback constants), so `khadem --version`, `khadem version`, and `khadem new` report `2.2.0` accurately even when invoked outside a project directory.
- **FileCacheDriver POSIX Permissions**: Fixed default `filePermissions` from `0x644` (octal `3104`) to `0x1A4` (octal `0644`), restoring owner read/write access on Linux and macOS.

## 2.1.0

### ??? Security & Architectual Hardening
- **Router Hardening**: Strict validation for route definitions enforcing correct HTTP Methods, syntactically secure paths, and duplicate route rejection to prevent misconfigurations.
- **Exception Sanitization**: Automatically redacts sensitive fields (Credentials, Tokens) from logged exception context, including HTTP headers, bodies, and URIs.
- **Database Driver Security**: Fixed SQL Injection vectors. MySQL Database names are now strictly validated and identifier-quoted (ackticks) via DatabaseIdentifier utility.
- **Cookie Security Defaults**: The framework now enforces secure HTTP attributes for cookies (HttpOnly, Secure, SameSite) by default.
- **Header Integrity**: Defends against HTTP Response Splitting and CRLF Injection by strictly validating all outgoing headers.
- **Cache Thread Safety**: Re-architected FileCacheDriver to perform atomic, race-condition-free cache clearing with OS-specific handle safeguards (e.g. Windows file locking).
## 2.0.0

### 🎉 Major Release: Complete Framework Overhaul
- **Stable Release**: Khadem 2.0.0 is now stable after extensive testing and optimization.
- **Framework Rewrite**: Complete rewrite of the framework with improved architecture, performance, and features.
- **Breaking Changes**: This version includes significant breaking changes from previous versions. See migration guide for details.
- **Auth Config Update**: Added driver-level defaults under `auth.drivers` and a new `AuthConfig.getDriver()` API; provider-specific driver keys are now optional.
- **New Features**: Enhanced ORM, improved queue system, advanced mail support, and more.
- **Performance Improvements**: Optimized middleware, cached routing, and resource management.
- **Bug Fixes**: Resolved all known issues and improved stability.

### 🚀 Performance & Stability
- **Zero-Allocation Middleware**: Optimized middleware pipeline execution to reduce memory allocation per request.
- **Cached Route Matching**: Implemented O(1) lookup for static routes and cached matching for dynamic routes.
- **Smart Static Serving**: Added support for `If-Modified-Since` headers and `304 Not Modified` responses for static files.
- **Auto-Healing Cluster**: Added supervisor logic to `ServerCluster` to automatically restart crashed worker isolates.
- **Concurrent Body Parsing**: Optimized `RequestBodyParser` to handle concurrent parsing requests efficiently using Futures.
- **Resource Cleanup**: Implemented automatic cleanup of temporary files (uploads) after request completion.

### ✨ New Features
- **Log Facade**: Added `Log` class for easy static access to logging (e.g., `Log.info()`, `Log.time()`).
- **Non-Blocking Logging**: `FileLogHandler` now uses `IOSink` for non-blocking asynchronous file writing.
- **Stream & Callback Logging**: Added `StreamLogHandler` and `CallbackLogHandler` for flexible log processing.
- **Security Middleware**: Added `SecurityHeadersMiddleware` and `RateLimitMiddleware` for enhanced security.
- **Streaming Uploads**: Large file uploads are now streamed directly to disk to minimize memory usage.

## 1.2.0-beta
- **Zero-Allocation Middleware**: Optimized middleware pipeline execution to reduce memory allocation per request.
- **Cached Route Matching**: Implemented O(1) lookup for static routes and cached matching for dynamic routes.
- **Smart Static Serving**: Added support for `If-Modified-Since` headers and `304 Not Modified` responses for static files.
- **Auto-Healing Cluster**: Added supervisor logic to `ServerCluster` to automatically restart crashed worker isolates.
- **Concurrent Body Parsing**: Optimized `RequestBodyParser` to handle concurrent parsing requests efficiently using Futures.
- **Resource Cleanup**: Implemented automatic cleanup of temporary files (uploads) after request completion.

### ✨ New Features
- **Log Facade**: Added `Log` class for easy static access to logging (e.g., `Log.info()`, `Log.time()`).
- **Non-Blocking Logging**: `FileLogHandler` now uses `IOSink` for non-blocking asynchronous file writing.
- **Stream & Callback Logging**: Added `StreamLogHandler` and `CallbackLogHandler` for flexible log processing.
- **Security Middleware**: Added `SecurityHeadersMiddleware` and `RateLimitMiddleware` for enhanced security.
- **Streaming Uploads**: Large file uploads are now streamed directly to disk to minimize memory usage.

## 1.1.2-beta

### Bug Fixes, Refactors & Improvements
- **Server & Router**: Move route registration responsibility to the router and remove direct HTTP method helpers from `Server`.
  - `Server.injectRoutes((router) { ... })` provides an explicit, single-entrypoint for route registration.
  - Internal server fields renamed for clarity (e.g. `ServerRouter`, `ServerMiddleware`, `ServerLifecycle`).
  - Development-only endpoints (`/reload`, `/restart`) are injected by the server router only in development mode.
- **Docs & Cleanups**: Improved server docs, removed unused imports, and minor lint/format fixes.


## 1.1.1-beta

### Bug Fixes & Improvements
- **ServeCommand Refactor**: Complete overhaul of the development server command
  - Fixed PowerShell terminal hang issue (removed raw mode requirement)
  - Simplified error handling and removed complex retry logic
  - Improved error messages and user experience
  - Line-based input (press Enter after command) works on all platforms
  - Single VM service connection attempt with graceful fallback
  - Cleaner code structure (reduced from 400+ to ~250 lines)
  - Interactive commands: `r` (hot reload), `f` (full restart), `q` (quit)
  - Auto-reload on file changes with debouncing
  - Better process lifecycle management

### Technical Improvements
- Removed unnecessary state tracking (consecutive failures, initial start flags)
- Simplified VM service connection logic
- Better separation of concerns in server lifecycle
- Improved shutdown handling
- Cleaner error reporting

## 1.1.0-beta

### Major Features
- **Mail Module**: Complete email system with multiple transport drivers (SMTP, Mailgun, SES, Postmark, Log, Array)
  - Mailable classes for structured email composition
  - HTML and plain text email support
  - File attachments and inline images
  - Queue integration for async email sending
  - Comprehensive mail configuration system

-- **Enhanced Queue System**: Advanced queue management with new features
  - Dead Letter Queue (DLQ) for failed job handling
  - Queue metrics and monitoring
  - Priority queue support
  - Job serialization and deduplication middleware
  - Multiple storage drivers (Redis, File, In-Memory, Synchronous)
  - Job registry for better job management

-- **ORM Traits & Features**: Comprehensive ORM enhancements
  - ModelObserver with 12 lifecycle hooks (creating, created, updating, updated, saving, saved, deleting, deleted, retrieving, retrieved, restoring, restored, forceDeleting, forceDeleted)
  - Timestamps trait for automatic created_at/updated_at management
  - SoftDeletes trait with restore and force delete capabilities
  - HasSlug trait for URL-friendly slug generation
  - UuidPrimaryKey trait for UUID primary keys
  - QueryScopes trait for reusable query constraints
  - HasTranslations trait for multi-language model support

-- **Form Request Validation**: Laravel-style form request validation
  - Dedicated request validation classes
  - Authorization logic separation
  - Automatic validation error responses

### Improvements
- Enhanced database model system with better event handling
- Improved session management with multiple driver support
- Better HTTP request parsing and validation
- Enhanced authentication system with multi-device support
- Comprehensive documentation at https://khadem-framework.github.io/khadem-docs/

### Code Quality
- Applied code formatting across entire codebase (502 files formatted, 128 fixes applied)
- Fixed HTML angle bracket interpretation in documentation comments
- Improved code quality with trailing commas and directive ordering
- Reduced analysis warnings from 13 to 9 (all info-level)

### Documentation
- Added comprehensive ORM traits documentation
- Added Mail module documentation with driver-specific guides
- Enhanced database and models documentation
- Added Queue system documentation with examples
- Improved API documentation throughout the framework

## 1.0.4-beta
- Added comprehensive documentation to EagerLoader class with detailed method descriptions
- Updated LICENSE file with GitHub repository links for better discoverability

## 1.0.3-beta
- Fixed migrator database configuration to use config system instead of environment variables
- Updated `_ensureDatabaseExists()` method to use `Khadem.config.get('database.database')` for better consistency

## 1.0.2-beta
- Updated project structure documentation to reflect actual file layout
- Fixed README.md project structure to match real implementation
- Corrected documentation paths (lib/routes/, lib/config/, lib/core/)
- Updated CLI commands documentation with proper file generation paths
- Fixed creating-project.vue duplicate entries and path references
- Enhanced installation documentation with beta version notes

## 1.0.1-beta
- Fixed static analysis issues for perfect score
- Removed dangling library doc comments
- Fixed HTML angle bracket interpretation in documentation


## 1.0.0-beta
- Initial beta release
- Core framework features included

```

