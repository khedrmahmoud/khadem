# Khadem Engineering & Coding Standards

All code contributed to **Khadem** must adhere to these mandatory engineering, architectural, and security standards. Pull requests that violate these rules will not be merged.

---

## 1. Architecture & Module Boundaries

Khadem follows a strict layered architecture:

1. **`lib/contracts.dart` & `lib/src/contracts/`**: Pure interfaces and abstractions. Must have **zero** dependencies on concrete implementations.
2. **Core Modules (`auth`, `cache`, `config`, `container`, `database`, `events`, `http`, `logging`, `mail`, `queue`, `routing`, `scheduler`, `session`, `socket`, `storage`, `validation`, `view`)**: Depend only on contracts, Dart SDK, and vetted minimal packages. Avoid circular dependencies between modules.
3. **`lib/src/support/` & Facades**: Concrete providers, middleware, helpers, and static facades that wire core modules together.
4. **Public Entrypoints (`lib/*.dart`)**: Export only intentional, documented public APIs. Internal implementation details belong under `lib/src/`.

---

## 2. Dart Language & Style Rules

- **Formatter**: All code must pass `dart format --output=none --set-exit-if-changed .`.
- **Static Analysis**: All code must pass `dart analyze --fatal-infos` with zero errors, warnings, or lint infos.
- **Type Safety**:
  - Always declare explicit return types (`always_declare_return_types`).
  - Never use implicit `dynamic`. Use `Object?` when accepting arbitrary values and narrow types explicitly.
  - Prefer `final` for all local variables and fields that are not reassigned (`prefer_final_locals`, `prefer_final_fields`).
  - Use `const` constructors and declarations wherever possible.
  - Use `super.` parameters (`use_super_parameters`) and trailing commas (`require_trailing_commas`).
- **Naming Conventions**:
  - `UpperCamelCase` for classes, enums, typedefs, and extensions.
  - `lowerCamelCase` for methods, variables, and named parameters.
  - `snake_case` for all Dart files and directories.
  - Prefix boolean variables/getters with `is`, `has`, `can`, or `should`.

---

## 3. Public API & Documentation Rules

- Every public class, enum, typedef, method, getter, and top-level function **must** have a `///` Dartdoc comment explaining *what* it does, its parameters, return value, and thrown exceptions.
- Breaking changes to any public API are **forbidden** in `MINOR` and `PATCH` releases.
- Removals or signature changes must be preceded by `@Deprecated('Use <newApi> instead. Will be removed in vX.0.0.')` for at least one minor release cycle, unless an immediate change is required for a critical security vulnerability.

---

## 4. Error Handling & Logging

- **No Silent Catches**: Never write `catch (e) {}` or `catch (_) {}`. Either handle the error meaningfully, wrap it in a typed framework exception, or rethrow with context.
- **Typed Exceptions**: Throw domain-specific exceptions extending `KhademException` (or standard Dart `ArgumentError` / `StateError` for programmer errors).
- **HTTP Errors**: Format client-facing API errors consistently (RFC 7807 Problem Details where applicable) without leaking stack traces, SQL queries, or internal paths in production.
- **Log Sanitization**: Never log raw passwords, JWTs, API keys, session IDs, or `Authorization` / `Cookie` headers. Use the framework's redaction utilities.

---

## 5. Security-by-Default Coding Rules

Every contributor must treat security as a first-class invariant:

1. **SQL & Database**:
   - Always use parameterized query bindings (`?` / named bindings). Never interpolate variables into SQL strings.
   - Always validate and quote dynamic identifiers (table names, column names, database names) using `DatabaseIdentifier`.
2. **HTTP & Headers**:
   - Validate all outgoing header names and values to prevent CRLF injection / HTTP response splitting.
   - Enforce `HttpOnly`, `Secure` (in production), and `SameSite` cookie attributes by default.
   - Never trust `X-Forwarded-*` headers unless explicitly configured with trusted proxies.
3. **Filesystem & Uploads**:
   - Validate all user-supplied or dynamic file paths with `PathValidator` to block `../` path traversal and null-byte injection.
   - Stream large uploads to disk rather than buffering unbounded bytes in memory.
   - Validate file extensions and MIME types before persisting uploads.
4. **Cryptography & Auth**:
   - Use cryptographically secure random generators (`Random.secure()`) for tokens, salts, and session IDs.
   - Use constant-time comparison when verifying signatures, HMACs, or tokens.
   - Never hardcode default secrets (like fallback JWT keys) in production code paths; fail closed if required secrets are missing.

---

## 6. Testing & Verification Standards

- **Mandatory Tests**:
  - Every `feat/` PR must include unit tests and, where applicable, integration tests.
  - Every `fix/` PR must include a regression test that fails without the fix and passes with it.
  - Every `security/` PR must include exploit/abuse-case tests proving the attack vector is blocked.
- **Determinism**: Tests must not depend on external network services, wall-clock races, or machine-specific paths. Use mocks/in-memory drivers or isolated temp directories cleaned up in `tearDown`.
- **Coverage**: Maintain high test coverage across core and security-critical modules; run `dart test` locally before every push.
