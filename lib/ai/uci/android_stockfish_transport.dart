import 'dart:convert';
import 'dart:io';

import 'process_transport.dart';
import 'uci_transport.dart';

/// Finds the folder Android unpacked this app's native libraries into, from
/// the text of `/proc/self/maps` (every mapped file is listed there, and
/// `libflutter.so` always lives in that folder).
///
/// Returns null when the libraries are still inside the APK (a path with
/// `!`), which means they were not extracted and nothing can be executed
/// from there; see `useLegacyPackaging` in `android/app/build.gradle.kts`.
String? nativeLibraryDirFromMaps(String maps) {
  for (final line in maps.split('\n')) {
    final start = line.indexOf('/');
    if (start < 0) continue;
    final path = line.substring(start).trim();
    if (path.endsWith('/libflutter.so') || path.endsWith('/libapp.so')) {
      if (path.contains('!')) return null;
      return path.substring(0, path.lastIndexOf('/'));
    }
  }
  return null;
}

/// Android transport: runs the official Stockfish arm64 executable, shipped
/// inside the APK as `libstockfish.so` (see `tool/get_stockfish.ps1`), as a
/// child process and speaks UCI over its stdin / stdout.
///
/// Android lets an app execute files from its native-library folder, which is
/// why the executable is packaged as a "library". If anything is missing (a
/// 32-bit phone, an emulator, the download step skipped), `StockfishEngine`
/// falls back to the built-in engine.
class AndroidStockfishTransport {
  const AndroidStockfishTransport._();

  static Future<UciTransport> start() async {
    final String maps;
    try {
      maps = latin1.decode(await File('/proc/self/maps').readAsBytes());
    } on Object catch (e) {
      throw UciException('Cannot read the app\'s memory map: $e');
    }
    final dir = nativeLibraryDirFromMaps(maps);
    if (dir == null) {
      throw const UciException(
        'Native libraries were not extracted from the APK '
        '(set packaging.jniLibs.useLegacyPackaging = true).',
      );
    }
    final exe = '$dir/libstockfish.so';
    if (!File(exe).existsSync()) {
      throw UciException(
        'libstockfish.so is not in $dir. Run tool/get_stockfish.ps1 and '
        'rebuild (only 64-bit ARM phones are supported).',
      );
    }
    return ProcessUciTransport.start(exe);
  }
}
