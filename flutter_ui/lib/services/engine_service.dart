import 'dart:async';
import 'dart:convert';
import 'dart:io';

enum EngineStatus {
  disconnected,
  connecting,
  connected,
  error,
}

class EngineService {
  Process? _process;

  final _statusController = StreamController<EngineStatus>.broadcast();

  Stream<EngineStatus> get statusStream => _statusController.stream;

  Future<void> start() async {
    try {
      _statusController.add(EngineStatus.connecting);

      _process = await Process.start(
        'dotnet',
        ['run'],
        workingDirectory: r'D:\task\WindowsUtility\windows_engine',
      );

      _process!.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
        print("ENGINE => $line");

        if (line.contains('"pong"')) {
          _statusController.add(EngineStatus.connected);
        }
      });

      _process!.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
        print("ENGINE ERROR => $line");
        _statusController.add(EngineStatus.error);
      });
    } catch (e) {
      _statusController.add(EngineStatus.error);
    }
  }

  void sendPing() {
    _process?.stdin.writeln(jsonEncode({
      "method": "ping",
    }));
  }

  void dispose() {
    _process?.kill();
    _statusController.close();
  }
}