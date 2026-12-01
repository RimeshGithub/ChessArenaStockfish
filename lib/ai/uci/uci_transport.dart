/// A raw text channel to a UCI chess engine.
///
/// Everything above this file ([UciSession], `StockfishEngine`) speaks the UCI
/// protocol and does not care *how* the text travels. Production launches the
/// official Stockfish executable as a child process (see
/// `process_transport.dart`, used by the Windows and Android transports);
/// tests use a scripted fake.
abstract class UciTransport {
  /// Engine output, one line per event, without the trailing newline.
  Stream<String> get lines;

  /// Sends one UCI command (no trailing newline needed).
  void send(String command);

  /// Releases the engine. Safe to call more than once.
  Future<void> dispose();
}

/// The engine could not be started, stopped answering, or exited.
class UciException implements Exception {
  const UciException(this.message);
  final String message;

  @override
  String toString() => 'UciException: $message';
}
