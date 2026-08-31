import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

enum EngineStatus { stopped, connecting, ready, failed }

class EngineException implements Exception {
  EngineException(this.code, this.message, [this.details]);
  final String code;
  final String message;
  final String? details;
  @override
  String toString() => details == null ? message : '$message\n$details';
}

class EngineNotification {
  const EngineNotification(this.method, this.params);
  final String method;
  final Map<String, dynamic> params;
}

class EngineService extends ChangeNotifier {
  Process? _process;
  StreamSubscription<String>? _stdoutSubscription;
  StreamSubscription<String>? _stderrSubscription;
  final _notifications = StreamController<EngineNotification>.broadcast();
  final Map<int, Completer<Map<String, dynamic>>> _pending = {};
  int _nextId = 1;
  bool _closing = false;

  EngineStatus status = EngineStatus.stopped;
  String? errorMessage;
  String? interruptionMessage;
  String engineName = 'Windows Utility Engine';
  String engineVersion = '';
  String protocolVersion = '';
  int? enginePid;
  int startupMilliseconds = 0;
  List<String> capabilities = const [];
  String stderrTail = '';

  Stream<EngineNotification> get notifications => _notifications.stream;
  bool get isReady => status == EngineStatus.ready;

  Future<void> start() async {
    if (status == EngineStatus.connecting || isReady) return;
    await _stopProcess();
    _closing = false;
    status = EngineStatus.connecting;
    errorMessage = null;
    notifyListeners();
    final stopwatch = Stopwatch()..start();

    try {
      final launch = await _resolveLaunch();
      _process = await Process.start(
        launch.$1,
        [...launch.$2, '--parent-pid', '$pid'],
        workingDirectory: launch.$3,
        runInShell: false,
      );
      final process = _process!;
      _stdoutSubscription = process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(_handleLine, onError: _handleTransportError);
      _stderrSubscription = process.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
            stderrTail = ('$stderrTail\n$line').trim();
            if (stderrTail.length > 2000)
              stderrTail = stderrTail.substring(stderrTail.length - 2000);
          });
      unawaited(process.exitCode.then((code) => _handleExit(process, code)));

      final hello = await request('protocol.hello', timeout: launch.$4);
      protocolVersion = hello['protocolVersion'] as String? ?? '';
      if (protocolVersion.split('.').first != '1')
        throw EngineException(
          'PROTOCOL_MISMATCH',
          'This UI requires protocol 1.x; the engine reported $protocolVersion.',
        );
      capabilities = (hello['capabilities'] as List<dynamic>? ?? const [])
          .cast<String>();
      const required = {'protocol.hello', 'ping', 'engine.shutdown'};
      if (!capabilities.toSet().containsAll(required))
        throw EngineException(
          'CAPABILITY_MISMATCH',
          'The engine is missing required foundation capabilities.',
        );
      final engine =
          (hello['engine'] as Map?)?.cast<String, dynamic>() ?? const {};
      engineName = engine['name'] as String? ?? engineName;
      engineVersion = engine['version'] as String? ?? '';
      enginePid = (engine['pid'] as num?)?.toInt();
      final pong = await request('ping', timeout: launch.$4);
      if (pong['message'] != 'pong')
        throw EngineException(
          'PING_FAILED',
          'The engine health check returned an unexpected response.',
        );

      stopwatch.stop();
      startupMilliseconds = stopwatch.elapsedMilliseconds;
      status = EngineStatus.ready;
      notifyListeners();
    } catch (error) {
      stopwatch.stop();
      startupMilliseconds = stopwatch.elapsedMilliseconds;
      status = EngineStatus.failed;
      errorMessage = error is EngineException
          ? error.toString()
          : 'Could not start the engine. $error';
      await _stopProcess();
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>> request(
    String method, {
    Map<String, dynamic>? params,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final process = _process;
    if (process == null)
      throw EngineException('ENGINE_OFFLINE', 'The engine is not running.');
    final id = _nextId++;
    final completer = Completer<Map<String, dynamic>>();
    _pending[id] = completer;
    process.stdin.writeln(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': id,
        'method': method,
        'params': params ?? <String, dynamic>{},
      }),
    );
    try {
      return await completer.future.timeout(
        timeout,
        onTimeout: () {
          throw EngineException(
            'REQUEST_TIMEOUT',
            '$method did not complete within ${timeout.inSeconds} seconds.',
          );
        },
      );
    } finally {
      _pending.remove(id);
    }
  }

  void _handleLine(String line) {
    try {
      final value = jsonDecode(line);
      if (value is! Map<String, dynamic>) return;
      if (value['method'] case final String method) {
        final params =
            (value['params'] as Map?)?.cast<String, dynamic>() ??
            <String, dynamic>{};
        _notifications.add(EngineNotification(method, params));
        return;
      }
      final id = (value['id'] as num?)?.toInt();
      final completer = id == null ? null : _pending[id];
      if (completer == null || completer.isCompleted) return;
      final error = value['error'];
      if (error is Map) {
        final map = error.cast<String, dynamic>();
        completer.completeError(
          EngineException(
            '${map['code'] ?? 'ENGINE_ERROR'}',
            '${map['message'] ?? 'Engine request failed.'}',
            map['details'] as String?,
          ),
        );
      } else {
        completer.complete(
          (value['result'] as Map?)?.cast<String, dynamic>() ??
              <String, dynamic>{},
        );
      }
    } catch (error) {
      _handleTransportError(
        EngineException(
          'MALFORMED_RESPONSE',
          'The engine returned malformed JSON.',
          '$error',
        ),
      );
    }
  }

  void _handleTransportError(Object error) {
    if (_closing) return;
    interruptionMessage =
        'The engine connection was interrupted. Any active operation was stopped or has an unknown outcome.';
    errorMessage = '$error';
    status = EngineStatus.failed;
    _failPending(EngineException('ENGINE_EXITED', interruptionMessage!));
    notifyListeners();
  }

  void _handleExit(Process process, int code) {
    if (!identical(process, _process)) return;
    _process = null;
    if (_closing) return;
    interruptionMessage =
        'The engine exited unexpectedly (code $code). Active scan and review data were discarded.';
    errorMessage = interruptionMessage;
    status = EngineStatus.failed;
    _failPending(EngineException('ENGINE_EXITED', interruptionMessage!));
    notifyListeners();
  }

  void dismissInterruption() {
    interruptionMessage = null;
    notifyListeners();
  }

  Future<void> restart() async {
    interruptionMessage = null;
    await start();
  }

  Future<void> close() async {
    if (_closing) return;
    _closing = true;
    try {
      if (_process != null)
        await request('engine.shutdown', timeout: const Duration(seconds: 2));
    } catch (_) {}
    await _stopProcess();
    status = EngineStatus.stopped;
  }

  Future<void> _stopProcess() async {
    await _stdoutSubscription?.cancel();
    await _stderrSubscription?.cancel();
    _stdoutSubscription = null;
    _stderrSubscription = null;
    _process?.kill();
    _process = null;
    _failPending(EngineException('ENGINE_EXITED', 'The engine process ended.'));
  }

  void _failPending(Object error) {
    for (final completer in _pending.values.toList()) {
      if (!completer.isCompleted) completer.completeError(error);
    }
    _pending.clear();
  }

  Future<(String, List<String>, String?, Duration)> _resolveLaunch() async {
    final executableDir = File(Platform.resolvedExecutable).parent.path;
    final cwd = Directory.current.path;
    final candidates = <String>[
      '$executableDir${Platform.pathSeparator}windows_engine.exe',
      '$executableDir${Platform.pathSeparator}engine${Platform.pathSeparator}windows_engine.exe',
      '$cwd${Platform.pathSeparator}..${Platform.pathSeparator}windows_engine${Platform.pathSeparator}bin${Platform.pathSeparator}Release${Platform.pathSeparator}net10.0${Platform.pathSeparator}win-x64${Platform.pathSeparator}publish${Platform.pathSeparator}windows_engine.exe',
      '$cwd${Platform.pathSeparator}..${Platform.pathSeparator}windows_engine${Platform.pathSeparator}bin${Platform.pathSeparator}Debug${Platform.pathSeparator}net10.0${Platform.pathSeparator}windows_engine.exe',
    ];
    for (final candidate in candidates) {
      if (await File(candidate).exists())
        return (
          File(candidate).absolute.path,
          <String>[],
          null,
          const Duration(seconds: 3),
        );
    }
    final project = Directory(
      '$cwd${Platform.pathSeparator}..${Platform.pathSeparator}windows_engine',
    ).absolute.path;
    if (await File(
      '$project${Platform.pathSeparator}windows_engine.csproj',
    ).exists()) {
      return (
        'dotnet',
        ['run', '--project', project, '--no-restore'],
        project,
        const Duration(seconds: 15),
      );
    }
    throw EngineException(
      'ENGINE_NOT_FOUND',
      'windows_engine.exe was not found. Publish the engine and place it beside the Flutter executable or in its engine folder.',
    );
  }
}
