import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'uci_transport.dart';

/// Talks to a Stockfish executable running as a child process.
///
/// Not used on Android (apps cannot exec arbitrary binaries there); it exists
/// so the engine layer can be tested against a real Stockfish, and so a
/// Windows build can ship `stockfish.exe` instead of the plugin if wanted.
class ProcessUciTransport implements UciTransport {
  ProcessUciTransport._(this._process)
      : lines = _process.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter()) {
    // An undrained stderr pipe can block the engine.
    unawaited(_process.stderr.drain<void>());
  }

  final Process _process;
  bool _disposed = false;

  @override
  final Stream<String> lines;

  static Future<ProcessUciTransport> start(
    String executable, {
    List<String> args = const [],
  }) async {
    try {
      return ProcessUciTransport._(await Process.start(executable, args));
    } on ProcessException catch (e) {
      throw UciException('Could not start $executable: ${e.message}');
    }
  }

  @override
  void send(String command) {
    if (_disposed) return;
    _process.stdin.writeln(command);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    try {
      _process.stdin.writeln('quit');
      await _process.stdin.flush();
    } on Object {
      // The pipe is already closed.
    }
    final exited = await _process.exitCode
        .timeout(const Duration(seconds: 2), onTimeout: () => -1);
    if (exited == -1) _process.kill();
  }
}
