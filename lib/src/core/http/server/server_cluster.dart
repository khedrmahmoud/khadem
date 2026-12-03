import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import '../../../../logging.dart';
import '../../../application/khadem.dart';
import '../../../contracts/exceptions/exception_handler_contract.dart';
import '../../../support/providers/core_service_provider.dart';
import 'server.dart';
import 'tls_config.dart';

class _ClusterWorkerHandle {
  final int slot;
  final int workerId;
  final SendPort commandPort;
  final ReceivePort exitPort;
  final ReceivePort errorPort;
  bool isRetiring = false;

  _ClusterWorkerHandle({
    required this.slot,
    required this.workerId,
    required this.commandPort,
    required this.exitPort,
    required this.errorPort,
  });

  void closeSupervisorPorts() {
    exitPort.close();
    errorPort.close();
  }
}

/// High-performance cluster-aware HTTP/HTTPS server with isolate supervision,
/// native TLS support, and zero-downtime graceful rolling restarts.
class ServerCluster {
  /// Target TCP port (`0` selects an OS-assigned ephemeral port shared across workers).
  final int port;

  /// Optional bind host (e.g. `'127.0.0.1'` or `'0.0.0.0'`).
  final String? host;

  /// Number of worker isolates (`0` defaults to [Platform.numberOfProcessors]).
  final int instances;

  /// Optional TLS configuration shared across all cluster worker isolates.
  final TlsConfig? tls;

  /// Maximum time allowed for a retiring worker to finish in-flight requests.
  final Duration drainTimeout;

  /// Whether unexpected worker crashes are automatically restarted.
  final bool autoRestart;

  /// Optional callback invoked on the main isolate once workers are listening.
  final FutureOr<void> Function()? globalBootstrap;

  /// Top-level or static callback invoked inside each worker isolate to configure [Server].
  final void Function(Server server)? onInit;

  final Map<int, _ClusterWorkerHandle> _workers = <int, _ClusterWorkerHandle>{};
  int _nextWorkerId = 1;
  int? _boundPort;
  bool _isRunning = false;
  bool _isStopping = false;
  Future<void>? _rollingRestartInFlight;

  /// Creates a [ServerCluster].
  ServerCluster({
    this.port = 8080,
    this.host,
    this.instances = 0,
    this.tls,
    this.drainTimeout = const Duration(seconds: 10),
    this.autoRestart = true,
    this.globalBootstrap,
    this.onInit,
  });

  /// Actual bound port once started (especially useful when `port == 0`), or `null`.
  int? get boundPort => _boundPort;

  /// Number of currently active worker isolates.
  int get workerCount => _workers.length;

  /// Whether the cluster has active workers.
  bool get isRunning => _isRunning;

  /// Starts all cluster worker isolates and waits until each worker is listening.
  Future<void> start() async {
    if (_isRunning) return;

    tls?.validate();
    _isStopping = false;
    final count = instances > 0 ? instances : Platform.numberOfProcessors;

    for (var i = 0; i < count; i++) {
      final handle = await _spawnWorker(i);
      _workers[i] = handle;
    }

    _isRunning = true;

    if (globalBootstrap != null) {
      await globalBootstrap!.call();
    }

    final scheme = tls != null ? 'https' : 'http';
    final displayHost = host ?? 'localhost';
    final displayPort = _boundPort ?? port;
    _logInfo(
      '🔥 Server cluster started on $scheme://$displayHost:$displayPort with $count isolate(s) [PID: $pid]',
    );
  }

  /// Performs a zero-downtime graceful rolling restart across all worker isolates.
  ///
  /// For each worker slot sequentially:
  /// 1. Spawns a replacement worker and waits until it is bound and ready.
  /// 2. Signals the old worker to stop accepting new connections and drain in-flight requests.
  /// 3. Proceeds to the next slot only after the replacement is serving traffic.
  Future<void> rollingRestart({Duration? drainTimeout}) async {
    if (_rollingRestartInFlight != null) {
      return _rollingRestartInFlight!;
    }
    if (!_isRunning || _isStopping) {
      return;
    }

    final future = _performRollingRestart(drainTimeout ?? this.drainTimeout);
    _rollingRestartInFlight = future;
    try {
      await future;
    } finally {
      _rollingRestartInFlight = null;
    }
  }

  Future<void> _performRollingRestart(Duration timeout) async {
    final slots = _workers.keys.toList()..sort();
    _logInfo(
      '🔄 Starting graceful rolling restart across ${slots.length} worker(s)...',
    );

    for (final slot in slots) {
      if (_isStopping) break;

      final oldHandle = _workers[slot];
      if (oldHandle == null) continue;

      // 1. Spawn replacement and wait until it is accepting connections.
      final replacement = await _spawnWorker(slot);
      _workers[slot] = replacement;

      // 2. Gracefully drain & retire the previous worker without triggering respawn.
      await _drainAndRetireWorker(oldHandle, timeout);
    }

    _logInfo('✅ Graceful rolling restart completed.');
  }

  /// Triggers a zero-downtime rolling restart of all cluster workers.
  Future<void> reload({Duration? drainTimeout}) =>
      rollingRestart(drainTimeout: drainTimeout);

  /// Gracefully drains and shuts down all cluster worker isolates.
  Future<void> stop({Duration? drainTimeout}) async {
    if (!_isRunning && _workers.isEmpty) return;

    _isStopping = true;
    final timeout = drainTimeout ?? this.drainTimeout;

    final handles = _workers.values.toList();
    _workers.clear();

    await Future.wait(
      handles.map((handle) => _drainAndRetireWorker(handle, timeout)),
    );

    _boundPort = null;
    _isRunning = false;
  }

  Future<_ClusterWorkerHandle> _spawnWorker(int slot) async {
    final workerId = _nextWorkerId++;
    final handshakePort = ReceivePort();
    final exitPort = ReceivePort();
    final errorPort = ReceivePort();

    final commandCompleter = Completer<SendPort>();
    final readyCompleter = Completer<int>();
    late final StreamSubscription<Object?> handshakeSub;

    handshakeSub = handshakePort.listen((Object? message) {
      if (message is Map) {
        final type = message['type'];
        if (type == 'init' && !commandCompleter.isCompleted) {
          commandCompleter.complete(message['commandPort'] as SendPort);
        } else if (type == 'ready' && !readyCompleter.isCompleted) {
          readyCompleter.complete(message['port'] as int);
        } else if (type == 'error' && !readyCompleter.isCompleted) {
          readyCompleter.completeError(
            StateError('Worker $workerId failed to start: ${message['error']}'),
          );
        }
      } else if (message is SendPort && !commandCompleter.isCompleted) {
        commandCompleter.complete(message);
      }
    });

    final targetPort = _boundPort ?? port;

    await Isolate.spawn(
      _startInstance,
      <String, Object?>{
        'port': targetPort,
        'host': host,
        'tls': tls,
        'onInit': onInit,
        'index': slot,
        'workerId': workerId,
        'handshakePort': handshakePort.sendPort,
      },
      onExit: exitPort.sendPort,
      onError: errorPort.sendPort,
    );

    final SendPort workerCommandPort;
    final int listeningPort;
    try {
      workerCommandPort = await commandCompleter.future;
      listeningPort = await readyCompleter.future;
    } finally {
      await handshakeSub.cancel();
      handshakePort.close();
    }

    _boundPort ??= listeningPort;

    final handle = _ClusterWorkerHandle(
      slot: slot,
      workerId: workerId,
      commandPort: workerCommandPort,
      exitPort: exitPort,
      errorPort: errorPort,
    );

    exitPort.listen((Object? _) async {
      handle.closeSupervisorPorts();
      if (_isStopping || handle.isRetiring || !autoRestart) {
        return;
      }

      _logWarning(
        '⚠️ Worker $slot (#${handle.workerId}) exited. Restarting...',
      );
      try {
        final replacement = await _spawnWorker(slot);
        if (!_isStopping && _workers[slot] == handle) {
          _workers[slot] = replacement;
        } else {
          await _drainAndRetireWorker(replacement, const Duration(seconds: 2));
        }
      } catch (e) {
        _logError('❌ Failed to restart worker $slot: $e');
      }
    });

    errorPort.listen((Object? message) {
      _logError('❌ Worker $slot (#${handle.workerId}) error: $message');
    });

    return handle;
  }

  Future<void> _drainAndRetireWorker(
    _ClusterWorkerHandle handle,
    Duration timeout,
  ) async {
    handle.isRetiring = true;
    final replyPort = ReceivePort();
    try {
      handle.commandPort.send(<String, Object?>{
        'type': 'drain',
        'timeoutMs': timeout.inMilliseconds,
        'replyPort': replyPort.sendPort,
      });

      await replyPort.first.timeout(
        timeout + const Duration(seconds: 2),
        onTimeout: () => 'timeout',
      );
    } catch (error) {
      _logWarning(
        'Worker ${handle.slot} (#${handle.workerId}) drain command ended early: $error',
      );
    } finally {
      replyPort.close();
      handle.closeSupervisorPorts();
    }
  }

  static Future<void> _startInstance(Map<String, Object?> args) async {
    final port = args['port']! as int;
    final host = args['host'] as String?;
    final tls = args['tls'] as TlsConfig?;
    final onInit = args['onInit'] as void Function(Server server)?;
    final handshakePort = args['handshakePort']! as SendPort;

    if (!Khadem.container.has<ExceptionHandlerContract>()) {
      CoreServiceProvider().register(Khadem.container);
    }

    final server = Server();
    final commandPort = ReceivePort();

    handshakePort.send(<String, Object?>{
      'type': 'init',
      'commandPort': commandPort.sendPort,
    });

    commandPort.listen((Object? message) async {
      if (message == 'reload') {
        await server.reload();
      } else if (message is Map && message['type'] == 'drain') {
        final timeoutMs = (message['timeoutMs'] as int?) ?? 10000;
        final replyPort = message['replyPort'] as SendPort?;
        await server.gracefulStop(
          drainTimeout: Duration(milliseconds: timeoutMs),
        );
        commandPort.close();
        replyPort?.send('drained');
      }
    });

    try {
      onInit?.call(server);
      await server.start(
        port: port,
        host: host,
        tls: tls,
        handleSignals: false,
        onListening: (int boundPort) {
          handshakePort.send(<String, Object?>{
            'type': 'ready',
            'port': boundPort,
          });
        },
      );
    } catch (e) {
      handshakePort.send(<String, Object?>{
        'type': 'error',
        'error': e.toString(),
      });
      commandPort.close();
    }
  }

  static void _logInfo(String message) {
    if (Khadem.container.has<Logger>()) {
      Khadem.logger.info(message);
    }
  }

  static void _logWarning(String message) {
    if (Khadem.container.has<Logger>()) {
      Khadem.logger.warning(message);
    }
  }

  static void _logError(String message) {
    if (Khadem.container.has<Logger>()) {
      Khadem.logger.error(message);
    }
  }
}
