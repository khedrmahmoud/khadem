import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

/// Executes transient Dart scripts for CLI tooling without `dart:mirrors`.
///
/// Prefers `Isolate.spawnUri` in JIT environments for low latency, and falls
/// back to `dart run` in AOT-compiled CLI binaries.
class DartScriptRunner {
  DartScriptRunner._();

  /// Runs [scriptSource] (which must expose `Future<void> main(List<String> args, SendPort? replyTo)`)
  /// inside [projectRoot] and returns the decoded message sent via [SendPort]
  /// or parsed from stdout when running via subprocess fallback.
  static Future<dynamic> runJsonScript({
    required String projectRoot,
    required String scriptSource,
    String filePrefix = 'khadem_runner',
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final baseDir = _resolveTempBase(projectRoot);
    final tempDir = await baseDir.createTemp('${filePrefix}_');
    final scriptFile = File(p.join(tempDir.path, '$filePrefix.dart'));

    try {
      await scriptFile.writeAsString(scriptSource);

      final isDartJit =
          p.basenameWithoutExtension(Platform.executable).toLowerCase() ==
          'dart';
      if (isDartJit) {
        final receivePort = ReceivePort();
        try {
          await Isolate.spawnUri(
            scriptFile.absolute.uri,
            const <String>[],
            receivePort.sendPort,
            packageConfig: _resolvePackageConfigUri(projectRoot),
          );
          return await receivePort.first.timeout(timeout);
        } finally {
          receivePort.close();
        }
      }

      return await _runViaProcess(
        projectRoot: projectRoot,
        scriptPath: scriptFile.path,
        timeout: timeout,
      );
    } finally {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  }

  /// Runs a fire-and-forget CLI helper [scriptSource] inheriting stdout/stderr
  /// when running external project code (such as custom commands or seeders).
  static Future<int> runProcessScript({
    required String projectRoot,
    required String scriptSource,
    List<String> args = const [],
    String filePrefix = 'khadem_exec',
  }) async {
    final baseDir = _resolveTempBase(projectRoot);
    final tempDir = await baseDir.createTemp('${filePrefix}_');
    final scriptFile = File(p.join(tempDir.path, '$filePrefix.dart'));

    try {
      await scriptFile.writeAsString(scriptSource);
      final process = await Process.start(
        'dart',
        _buildSubprocessArgs(projectRoot, scriptFile.path, args),
        workingDirectory: projectRoot,
        mode: ProcessStartMode.inheritStdio,
      );
      return await process.exitCode;
    } finally {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  }

  static Future<dynamic> _runViaProcess({
    required String projectRoot,
    required String scriptPath,
    required Duration timeout,
  }) async {
    final execArgs = _buildSubprocessArgs(projectRoot, scriptPath, const []);
    final result = await Process.run(
      'dart',
      execArgs,
      workingDirectory: projectRoot,
    ).timeout(timeout);

    if (result.exitCode != 0) {
      throw ProcessException(
        'dart',
        execArgs,
        result.stderr.toString(),
        result.exitCode,
      );
    }

    final output = result.stdout.toString().trim();
    if (output.isEmpty) return null;
    return jsonDecode(output);
  }

  static List<String> _buildSubprocessArgs(
    String projectRoot,
    String scriptPath,
    List<String> trailingArgs,
  ) {
    final pkgFile = File(
      p.join(projectRoot, '.dart_tool', 'package_config.json'),
    );
    if (pkgFile.existsSync()) {
      return [
        '--packages=${pkgFile.absolute.path}',
        scriptPath,
        ...trailingArgs,
      ];
    }
    return ['run', scriptPath, ...trailingArgs];
  }

  static Directory _resolveTempBase(String projectRoot) {
    final dartTool = Directory(p.join(projectRoot, '.dart_tool'));
    if (dartTool.existsSync()) {
      return dartTool;
    }
    return Directory.systemTemp;
  }

  static Uri? _resolvePackageConfigUri(String projectRoot) {
    final file = File(p.join(projectRoot, '.dart_tool', 'package_config.json'));
    if (file.existsSync()) {
      return file.absolute.uri;
    }
    return null;
  }
}
