import 'dart:io' show Platform;

import 'android_stockfish_transport.dart';
import 'uci_transport.dart';
import 'windows_stockfish_transport.dart';

/// The way to reach Stockfish on this platform: the same official Stockfish
/// executable, run as a child process, on Windows and on Android. Other
/// platforms have no engine and use the built-in one.
Future<UciTransport> startDefaultTransport() {
  if (Platform.isWindows) return WindowsStockfishTransport.start();
  if (Platform.isAndroid) return AndroidStockfishTransport.start();
  return Future.error(
    const UciException('No Stockfish build for this platform'),
  );
}
