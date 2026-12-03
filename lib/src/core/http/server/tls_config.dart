import 'dart:io';

/// Native TLS / HTTPS configuration for Khadem [Server] and [ServerCluster].
///
/// Supports certificate chains and private keys from either filesystem paths or
/// in-memory bytes (all fields are isolate-sendable for [ServerCluster]).
class TlsConfig {
  /// Filesystem path to the PEM/PKCS12 certificate chain file.
  final String? certificateChainPath;

  /// In-memory bytes for the certificate chain (alternative to [certificateChainPath]).
  final List<int>? certificateChainBytes;

  /// Filesystem path to the PEM/PKCS12 private key file.
  final String? privateKeyPath;

  /// In-memory bytes for the private key (alternative to [privateKeyPath]).
  final List<int>? privateKeyBytes;

  /// Optional passphrase protecting the private key or certificate archive.
  final String? password;

  /// Optional filesystem path to trusted CA certificates for client verification.
  final String? trustedCertificatesPath;

  /// Optional in-memory trusted CA certificate bytes for client verification.
  final List<int>? trustedCertificatesBytes;

  /// Whether the server requests a TLS client certificate during handshake.
  final bool requestClientCertificate;

  /// Whether to include default system trusted root certificates.
  final bool withTrustedRoots;

  /// Whether to restrict binding to IPv6 sockets only.
  final bool v6Only;

  /// Whether multiple isolates may bind to the same address and port (`shared: true`).
  final bool shared;

  /// Operating system listen socket backlog size (`0` lets the OS pick the default).
  final int backlog;

  /// ALPN protocols advertised during TLS negotiation (e.g. `h2`, `http/1.1`).
  final List<String> alpnProtocols;

  /// Creates a [TlsConfig] with explicit certificate sources and socket options.
  const TlsConfig({
    this.certificateChainPath,
    this.certificateChainBytes,
    this.privateKeyPath,
    this.privateKeyBytes,
    this.password,
    this.trustedCertificatesPath,
    this.trustedCertificatesBytes,
    this.requestClientCertificate = false,
    this.withTrustedRoots = true,
    this.v6Only = false,
    this.shared = true,
    this.backlog = 0,
    this.alpnProtocols = const <String>['h2', 'http/1.1'],
  });

  /// Convenience constructor loading certificate and key files from disk.
  factory TlsConfig.fromFiles({
    required String certificateChainPath,
    required String privateKeyPath,
    String? password,
    String? trustedCertificatesPath,
    bool requestClientCertificate = false,
    bool shared = true,
    List<String> alpnProtocols = const <String>['h2', 'http/1.1'],
  }) {
    return TlsConfig(
      certificateChainPath: certificateChainPath,
      privateKeyPath: privateKeyPath,
      password: password,
      trustedCertificatesPath: trustedCertificatesPath,
      requestClientCertificate: requestClientCertificate,
      shared: shared,
      alpnProtocols: alpnProtocols,
    );
  }

  /// Convenience constructor using in-memory certificate and private key bytes.
  factory TlsConfig.fromBytes({
    required List<int> certificateChainBytes,
    required List<int> privateKeyBytes,
    String? password,
    List<int>? trustedCertificatesBytes,
    bool requestClientCertificate = false,
    bool shared = true,
    List<String> alpnProtocols = const <String>['h2', 'http/1.1'],
  }) {
    return TlsConfig(
      certificateChainBytes: certificateChainBytes,
      privateKeyBytes: privateKeyBytes,
      password: password,
      trustedCertificatesBytes: trustedCertificatesBytes,
      requestClientCertificate: requestClientCertificate,
      shared: shared,
      alpnProtocols: alpnProtocols,
    );
  }

  /// Validates that required certificate and key sources are configured and readable.
  ///
  /// Throws [ArgumentError] if certificate/key configuration is incomplete, or
  /// [FileSystemException] if a configured file path does not exist.
  void validate() {
    final hasCert =
        certificateChainPath != null || certificateChainBytes != null;
    if (!hasCert) {
      throw ArgumentError(
        'TlsConfig requires either certificateChainPath or certificateChainBytes.',
      );
    }

    final hasKey = privateKeyPath != null || privateKeyBytes != null;
    if (!hasKey) {
      throw ArgumentError(
        'TlsConfig requires either privateKeyPath or privateKeyBytes.',
      );
    }

    if (certificateChainPath != null &&
        !File(certificateChainPath!).existsSync()) {
      throw FileSystemException(
        'TLS certificate chain file not found',
        certificateChainPath,
      );
    }

    if (privateKeyPath != null && !File(privateKeyPath!).existsSync()) {
      throw FileSystemException(
        'TLS private key file not found',
        privateKeyPath,
      );
    }

    if (trustedCertificatesPath != null &&
        !File(trustedCertificatesPath!).existsSync()) {
      throw FileSystemException(
        'TLS trusted certificates file not found',
        trustedCertificatesPath,
      );
    }
  }

  /// Builds a configured `dart:io` [SecurityContext] for `HttpServer.bindSecure`.
  SecurityContext buildSecurityContext() {
    validate();

    final context = SecurityContext(withTrustedRoots: withTrustedRoots);

    if (certificateChainPath != null) {
      context.useCertificateChain(certificateChainPath!, password: password);
    } else if (certificateChainBytes != null) {
      context.useCertificateChainBytes(
        certificateChainBytes!,
        password: password,
      );
    }

    if (privateKeyPath != null) {
      context.usePrivateKey(privateKeyPath!, password: password);
    } else if (privateKeyBytes != null) {
      context.usePrivateKeyBytes(privateKeyBytes!, password: password);
    }

    if (trustedCertificatesPath != null) {
      context.setTrustedCertificates(
        trustedCertificatesPath!,
        password: password,
      );
    } else if (trustedCertificatesBytes != null) {
      context.setTrustedCertificatesBytes(
        trustedCertificatesBytes!,
        password: password,
      );
    }

    if (alpnProtocols.isNotEmpty) {
      context.setAlpnProtocols(alpnProtocols, false);
    }

    return context;
  }
}
