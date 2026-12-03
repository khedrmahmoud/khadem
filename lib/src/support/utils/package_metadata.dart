import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:yaml/yaml.dart';

class KhademPackageMetadata {
  const KhademPackageMetadata({
    required this.version,
    required this.sdkConstraint,
    required this.documentation,
    required this.releaseDate,
  });

  final String version;
  final String sdkConstraint;
  final String documentation;
  final String releaseDate;
  String get author => 'Khedr Mahmoud';
}

class KhademPackageMetadataLoader {
  /// Compile-time fallback constants used only when package metadata cannot be
  /// resolved from package URIs or the filesystem (e.g., standalone AOT builds).
  static const String fallbackVersion = '2.3.0';
  static const String fallbackSdkConstraint = '>=3.10.0 <4.0.0';
  static const String fallbackDocumentation =
      'https://khadem-framework.github.io/khadem-docs/';
  static const String fallbackReleaseDate = '2026-12-03';

  static KhademPackageMetadata? _cached;

  static KhademPackageMetadata loadSync({bool forceReload = false}) {
    if (forceReload) {
      _cached = null;
    }
    return _cached ??= _loadSync();
  }

  static void clearCache() {
    _cached = null;
  }

  static KhademPackageMetadata _loadSync() {
    final pubspec = _tryLoadKhademPubspecYamlSync();

    final version = _string(pubspec, 'version') ?? fallbackVersion;

    final environment = pubspec['environment'];
    final sdkConstraint = environment is YamlMap
        ? (_string(environment, 'sdk') ?? fallbackSdkConstraint)
        : fallbackSdkConstraint;

    final documentation =
        _string(pubspec, 'documentation') ?? fallbackDocumentation;
    final releaseDate = _string(pubspec, 'release_date') ?? fallbackReleaseDate;

    return KhademPackageMetadata(
      version: version,
      sdkConstraint: sdkConstraint,
      documentation: documentation,
      releaseDate: releaseDate,
    );
  }

  static YamlMap _tryLoadKhademPubspecYamlSync() {
    final packageRoot = _tryResolveKhademPackageRootSync();
    if (packageRoot == null) {
      return YamlMap();
    }

    final pubspecFile = File(_joinUriPath(packageRoot, 'pubspec.yaml'));
    if (!pubspecFile.existsSync()) {
      return YamlMap();
    }

    return _parseYamlFileSync(pubspecFile) ?? YamlMap();
  }

  static Uri? _tryResolveKhademPackageRootSync() {
    // 1. Resolve via active Dart isolate's package: URI mapping. Works both inside
    // user projects and when invoked globally from any working directory.
    try {
      final packageLibUri = Isolate.resolvePackageUriSync(
        Uri.parse('package:khadem/khadem.dart'),
      );
      if (packageLibUri != null && packageLibUri.scheme == 'file') {
        final candidateRoot = File.fromUri(packageLibUri).parent.parent.uri;
        if (_isKhademPackageRoot(candidateRoot)) {
          return candidateRoot;
        }
      }
    } catch (_) {
      // Isolate.resolvePackageUriSync may be unavailable in standalone AOT runs.
    }

    // 2. Walk upwards from the running script/snapshot directory.
    try {
      final scriptUri = Platform.script;
      if (scriptUri.scheme == 'file') {
        final fromScript = _findPackageRootFromDirectory(
          File.fromUri(scriptUri).parent,
        );
        if (fromScript != null) {
          return fromScript;
        }
      }
    } catch (_) {
      // Ignore unresolvable Platform.script URIs.
    }

    // 3. Fallback: walk upwards from the current working directory.
    return _findPackageRootFromDirectory(Directory.current);
  }

  static Uri? _findPackageRootFromDirectory(Directory startDir) {
    final directPubspec = _findUpwardsPubspecSync(startDir);
    if (directPubspec != null) {
      return directPubspec.parent.uri;
    }

    final configFile = _findUpwardsSync(
      '.dart_tool/package_config.json',
      startDir: startDir,
    );
    if (configFile == null) {
      return null;
    }

    try {
      final raw = configFile.readAsStringSync();
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return null;
      }

      final packages = decoded['packages'];
      if (packages is! List) {
        return null;
      }

      final khadem = packages.cast<dynamic>().whereType<Map>().firstWhere(
        (p) => p['name'] == 'khadem',
        orElse: () => const {},
      );

      final rootUriValue = khadem['rootUri'];
      if (rootUriValue is! String) {
        return null;
      }

      final resolved = configFile.uri.resolve(rootUriValue);
      return _isKhademPackageRoot(resolved) ? resolved : null;
    } catch (_) {
      return null;
    }
  }

  static bool _isKhademPackageRoot(Uri rootUri) {
    if (rootUri.scheme != 'file') {
      return false;
    }
    final pubspecFile = File(_joinUriPath(rootUri, 'pubspec.yaml'));
    final yaml = _parseYamlFileSync(pubspecFile);
    return yaml != null && _string(yaml, 'name') == 'khadem';
  }

  static File? _findUpwardsPubspecSync(Directory startDir) {
    var current = startDir;
    while (true) {
      final candidate = File(
        '${current.path}${Platform.pathSeparator}pubspec.yaml',
      );
      final yaml = _parseYamlFileSync(candidate);
      if (yaml != null && _string(yaml, 'name') == 'khadem') {
        return candidate;
      }

      final parent = current.parent;
      if (parent.path == current.path) {
        return null;
      }
      current = parent;
    }
  }

  static YamlMap? _parseYamlFileSync(File file) {
    if (!file.existsSync()) {
      return null;
    }
    try {
      final yaml = loadYaml(file.readAsStringSync());
      return yaml is YamlMap ? yaml : null;
    } catch (_) {
      return null;
    }
  }

  static File? _findUpwardsSync(String relativePath, {Directory? startDir}) {
    var current = startDir ?? Directory.current;

    while (true) {
      final candidate = File(
        '${current.path}${Platform.pathSeparator}$relativePath',
      );
      if (candidate.existsSync()) {
        return candidate;
      }

      final parent = current.parent;
      if (parent.path == current.path) {
        return null;
      }
      current = parent;
    }
  }

  static String _joinUriPath(Uri base, String path) {
    // Ensure directory-like base.
    final normalizedBase = base.toString().endsWith('/')
        ? base
        : Uri.parse('${base.toString()}/');
    return normalizedBase.resolve(path).toFilePath();
  }

  static String? _string(YamlMap map, String key) {
    final value = map[key];
    return value is String ? value : null;
  }
}
