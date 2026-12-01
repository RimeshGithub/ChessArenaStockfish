import 'dart:io' show Platform;

import 'package:chess_arena/ai/uci/windows_stockfish_transport.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('resolveStockfishExecutable', () {
    String? find(Set<String> existing, {Map<String, String>? env}) =>
        resolveStockfishExecutable(
          appDir: 'APP',
          workingDir: 'CWD',
          env: env,
          exists: existing.contains,
        );

    final sep = Platform.pathSeparator;

    test('finds stockfish.exe next to the app', () {
      expect(find({'APP${sep}stockfish.exe'}), equals('APP${sep}stockfish.exe'));
    });

    test('falls back to the project folder', () {
      final p = 'CWD${sep}windows${sep}stockfish${sep}stockfish.exe';
      expect(find({p}), equals(p));
    });

    test('the environment variable wins when that file exists', () {
      expect(
        find({'X:/sf.exe', 'APP${sep}stockfish.exe'},
            env: {'CHESSARENA_STOCKFISH': 'X:/sf.exe'}),
        equals('X:/sf.exe'),
      );
    });

    test('a stale environment variable is ignored', () {
      expect(
        find({'APP${sep}stockfish.exe'},
            env: {'CHESSARENA_STOCKFISH': 'X:/missing.exe'}),
        equals('APP${sep}stockfish.exe'),
      );
    });

    test('returns null when there is no exe anywhere', () {
      expect(find({}), isNull);
      expect(find({}, env: {'CHESSARENA_STOCKFISH': ''}), isNull);
    });
  });
}
