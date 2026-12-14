<div align="center">
  <img src="assets/logo.png" alt="Khadem Framework" width="120" height="120">
</div>

<div align="center">
  <img src="https://img.shields.io/badge/version-2.4.0-blue" alt="Version">
  <img src="https://img.shields.io/badge/dart-%3E%3D3.10.0-blue" alt="Dart">
  <img src="https://img.shields.io/badge/license-Apache--2.0-green" alt="License">
</div>

# Khadem

⚡ **A powerful, modern Dart backend framework for building scalable web applications**

Khadem is a comprehensive backend framework built with Dart, designed for developers who demand performance, elegance, and full control. It provides a complete toolkit for building robust web applications with features like dependency injection, modular architecture, built-in CLI tools with **automatic command discovery**, database management, caching, authentication, and production-ready deployment capabilities.


## 🚀 Key Features

### Core Architecture
- 🚀 **High Performance**: Built with Dart for exceptional speed and efficiency
- 🧱 **Modular Design**: Service provider architecture for clean, maintainable code
- 📦 **Dependency Injection**: Flexible container-based dependency management
- ⚙️ **Configuration System**: Environment-aware configuration with dot-notation support

### Development Tools
- 🛠️ **Powerful CLI**: Comprehensive command-line tools with **auto-discovery**
- 🤖 **Code Generation**: Automated generation of models, controllers, middleware, providers, jobs, and listeners
- 🔥 **Hot Reload**: Development server with hot reload support
- 📝 **Migration System**: Database migration and seeding support

### Data & Storage
- 🗄️ **Database Layer**: First-party PostgreSQL, MySQL, and SQLite drivers with connection pooling and read/write replica routing
- 🧬 **ORM & Migrations**: Relationships, eager loading, soft deletes, optimistic locking, savepoints, N+1 detection, and lock-safe migrations
- 🌱 **Smart Seeding**: Dependency-ordered seeders (`SeederDependencyResolver`), `FakeData`, `ModelFactory`, and `db:seed` tracking
- 🧵 **Queue System**: Background job processing with Redis, file, and reactive isolate workers
- 📁 **File Storage**: Flexible file upload and local/S3-compatible storage management

### Security, APIs & Auth
- 🔐 **Zero-Trust Auth**: JWT with refresh token rotation, TOTP MFA, PBKDF2 password hashing, `Gate`, and `Policy`
- 📐 **Typed APIs & OpenAPI 3.1**: Strongly-typed `RequestDto` validation and automatic OpenAPI 3.1 / Swagger UI schema generation
- 🛡️ **Middleware System**: Compression (`gzip`/`deflate`), CSRF, CORS, trusted proxies, distributed rate limiting, and security headers
- ✅ **Input Validation**: Comprehensive validation rules with RFC 7807 Problem Details errors

### Production Ready & Observability
- 🔒 **TLS & Rolling Restarts**: Native TLS/ALPN (`TlsConfig`), graceful request draining, and zero-downtime `ServerCluster` restarts
- 🔭 **Observability & Telemetry**: OpenTelemetry (`OTLP/HTTP`) tracing, `X-Request-Id` JSON correlation logs, Prometheus `/metrics`, and Kubernetes `/health` probes (`package:khadem/observability.dart`)
- 🧪 **First-Party Testing Harness**: Portless in-memory `TestClient`, fluent `TestResponse` assertions, and `DatabaseTestTransaction` rollback isolation (`package:khadem/testing.dart`)
- 🩺 **Project Diagnostics & Cloud Storage**: `khadem doctor` diagnostics (`--json`, `--check-connections`) and hardened `packages/s3_storage`
- 📈 **Caching & Scheduling**: Redis, file, memory caching drivers and background task scheduling

---

## 📦 Installation

Install Khadem CLI globally for project management:

```bash
dart pub global activate khadem
```

### Requirements
- **Dart SDK**: >=3.10.0
- **Supported Platforms**: Windows, macOS, Linux
- **Database**: PostgreSQL, MySQL, or SQLite (optional)
- **Cache**: Redis (optional)

---

## ⚡ Quick Start

Get started with Khadem in minutes:

### 1. Create New Project Structure
```bash
# Create new project from GitHub template
khadem new --name=my_app
cd my_app
dart pub get
```
### 2. Start Development Server
```bash
# Run your Khadem application
dart run lib/main.dart

# Or for development with hot reload:
khadem serve
```

Your application will be running at `http://localhost:9000` with hot reload enabled!

---

## 📞 Support & Community

- 🐛 **Bug Reports**: [GitHub Issues](https://github.com/khedrmahmoud/khadem/issues)
- 💡 **Feature Requests**: [GitHub Discussions](https://github.com/khedrmahmoud/khadem/discussions)
- 💬 **Community**: Join our growing community of Dart backend developers

### Getting Help
1. **Check the README** - Most common questions are answered here
2. **Browse [existing issues](https://github.com/khedrmahmoud/khadem/issues)** - Your question might already be answered
3. **Create a new issue** - For bugs, include code examples and error messages
4. **Start a discussion** - For feature requests and general questions

---

**Built with ❤️ for the Dart community by [Khedr Mahmoud](https://github.com/khedrmahmoud)**

> *"Empowering developers to build powerful backend applications with the elegance and performance of Dart"*

---