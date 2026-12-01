import 'dart:io';

import 'process_transport.dart';
import 'uci_transport.dart';

/// Where to look for the Windows Stockfish executable, in order:
///
///  1. the `CHESSARENA_STOCKFISH` environment variable (a full path),
///  2. `stockfish.exe` next to the app (where the CMake install step puts it),
///  3. `windows/stockfish/stockfish.exe` under the working directory (handy
///     when running from the project folder).
///
/// Returns null when none exists. [exists] and [env] are injectable for tests.
String? resolveStockfishExecutable({
  required String appDir,
  required String workingDir,
  Map<String, String>? env,
  bool Function(String path)? exists,
}) {
  final has = exists ?? (String p) => File(p).existsSync();
  final sep = Platform.pathSeparator;
  final candidates = <String>[
    if (env?['CHESSARENA_STOCKFISH'] case final override?
        when override.isNotEmpty)
      override,
    '$appDir${sep}stockfish.exe',
    '$workingDir${sep}windows${sep}stockfish${sep}stockfish.exe',
  ];
  for (final c in candidates) {
    if (has(c)) return c;
  }
  return null;
}

/// Windows transport: runs the official prebuilt `stockfish.exe` as a child
/// process and speaks UCI over its stdin / stdout.
///
/// This avoids compiling Stockfish's C++ with Visual Studio (the Flutter
/// plugin's copy does not build there) and uses the official binary, which
/// picks the best CPU instructions at runtime. If the exe is missing or will
/// not start, `StockfishEngine` falls back to the built-in engine.
class WindowsStockfishTransport {
  const WindowsStockfishTransport._();

  static Future<UciTransport> start() async {
    final path = resolveStockfishExecutable(
      appDir: File(Platform.resolvedExecutable).parent.path,
      workingDir: Directory.current.path,
      env: Platform.environment,
    );
    if (path == null) {
      throw const UciException(
        'stockfish.exe not found next to the app. Run '
        'tool/get_stockfish.ps1 and rebuild.',
      );
    }
    return ProcessUciTransport.start(path);
  }
}
