# Khadem Strategic Development & Security Roadmap

> **Vision:** Make **Khadem** one of the most secure, high-performance, and developer-friendly backend frameworks in the world — combining Dart's AOT/JIT speed and isolate concurrency with enterprise-grade security-by-default.

---

## Current Baseline (`v2.1.0`)

Khadem `v2.1.0` already provides a strong core:
- Layered modular architecture (`contracts`, `core`, `support`, `facades`)
- O(1) static route lookup + cached dynamic routing + strict route validation
- Zero-allocation middleware pipeline, `SecurityHeadersMiddleware`, `RateLimitMiddleware`
- Multi-isolate `ServerCluster` with auto-healing workers
- ORM with relationships, eager loading, migrations, seeders, MySQL & SQLite drivers
- JWT & session auth, Redis/File cache, Queue, Scheduler, Mail, WebSockets, Localization, and CLI

---

## Phase 1 (`v2.2.0`) — Security Hardening & Zero-Trust Foundation

**Goal:** Eliminate common OWASP Top 10 risks at the framework level by making secure behavior the default.

1. **Authentication & Cryptography**
   - Add **Argon2id** password hashing driver (default for new apps) alongside bcrypt.
   - Enforce constant-time comparison across all token, HMAC, and signature checks.
   - Built-in **MFA / TOTP** and **Refresh Token Rotation** with automatic reuse detection (revoking token families on theft).
   - Fail-closed startup validation: refuse to boot in `production` if `JWT_SECRET` or `APP_KEY` is missing, weak, or set to a template placeholder.
2. **Request & Transport Security**
   - **CSRF Protection Middleware**: Synchronizer / double-submit token protection for stateful/cookie routes.
   - **Trusted Proxy Middleware**: Strict allowlist for `X-Forwarded-For` / `X-Forwarded-Proto` to prevent IP spoofing and rate-limit bypass.
   - **Distributed Rate Limiting**: Redis-backed sliding-window and token-bucket limiters for multi-instance deployments.
   - **Content Security Policy (CSP) Builder**: Typed, nonce-aware CSP configuration inside `SecurityHeadersMiddleware`.
3. **Authorization (`Gate` & `Policy`)**
   - First-class RBAC & Policy-based authorization contracts (`Gate.allows()`, `Policy<T>`) integrated into routing middleware and controllers.
4. **Automated Security Verification**
   - Adversarial/abuse-case test suite (SQLi, CRLF, path traversal, prototype/mass-assignment, timing/header smuggling).
   - `khadem security:audit` CLI command to inspect `.env`, config defaults, debug flags, and dependency advisories before deployment.

---

## Phase 2 (`v2.3.0`) — Database, ORM & Performance Excellence

**Goal:** Compete directly with top-tier backend frameworks on throughput, data integrity, and API ergonomics.

1. **PostgreSQL Driver & Connection Pooling**
   - First-party **PostgreSQL** driver with prepared statements and type mapping.
   - Built-in **Connection Pool** with min/max bounds, idle eviction, health checks, and query timeout enforcement.
   - Read/Write replica routing support in `DatabaseConfig`.
2. **ORM & Migration Safety**
   - Optimistic locking (`version` column), soft-delete query scopes, and transaction savepoints.
   - **N+1 Query Detector** in `development` mode (warns or throws when lazy-loading inside loops).
   - Lock-safe migration runner with advisory locks for multi-container deployments.
3. **Typed APIs & OpenAPI 3.1**
   - Typed request DTOs & automatic **OpenAPI 3.1** / Swagger schema generation directly from route definitions and validation rules.
4. **Server & Runtime Performance**
   - Native TLS / HTTP/2 support and zero-downtime graceful rolling restarts in `ServerCluster`.
   - Response compression (`gzip` / `brotli`) middleware with streaming support.

---

## Phase 3 (`v2.4.0`) — Observability, Testing & Developer Experience

**Goal:** Give teams full production visibility and effortless automated testing.

1. **Observability & Telemetry**
   - **OpenTelemetry (OTLP)** distributed tracing across HTTP requests, DB queries, Queue jobs, and outgoing HTTP calls.
   - Structured JSON logging with correlation/request IDs (`X-Request-Id`).
   - Built-in `/metrics` (Prometheus format) and `/health` (liveness/readiness probes for Kubernetes).
2. **First-Party Testing Harness**
   - `TestClient` / `HttpTestCase` for fast, in-memory request testing without binding real TCP ports.
   - Automatic database transaction rollback per test + Model Factories & Seeders for tests.
3. **Storage & Ecosystem**
   - Stabilize `packages/s3_storage` (S3, Cloudflare R2, MinIO) with presigned URLs and streaming multipart uploads.
   - `khadem doctor` CLI command to diagnose SDK, environment, database connectivity, and permissions.

---

## Phase 4 (`v3.0.0`) — Enterprise Scale & Global Ecosystem

**Goal:** Establish Khadem as a premier enterprise Dart backend platform.

1. **Real-Time & Protocols**: First-party Server-Sent Events (SSE), gRPC, and GraphQL adapters.
2. **Multi-Tenancy Primitives**: Built-in tenant context isolation for database schemas, cache prefixes, and storage buckets.
3. **Verified Plugin Architecture**: Official package guidelines and registry for first-party integrations (`khadem_oauth2`, `khadem_2fa`, `khadem_billing`).
4. **Benchmarks & LTS**: Public automated benchmark suite (TechEmpower-style) and Long-Term Support (LTS) release schedule for major versions.
