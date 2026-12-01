import 'package:chess_arena/chess/chess_clock.dart';
import 'package:chess_arena/chess/initial_board.dart';
import 'package:chess_arena/chess/models.dart';
import 'package:chess_arena/chess/time_control.dart';
import 'package:chess_arena/chess/timeout_rules.dart';
import 'package:flutter_test/flutter_test.dart';

const w = PieceColor.white;
const b = PieceColor.black;

void main() {
  late int t;
  int now() => t;

  setUp(() => t = 0);

  group('ChessClock', () {
    test('starts stopped with the full time on both sides', () {
      final c = ChessClock(TimeControl.blitz5, nowMs: now);
      expect(c.isRunning, isFalse);
      expect(c.remainingMs(w), equals(300000));
      expect(c.remainingMs(b), equals(300000));
      t = 5000;
      expect(c.remainingMs(w), equals(300000)); // not running: no change
    });

    test('only the side to move counts down', () {
      final c = ChessClock(TimeControl.blitz5, nowMs: now)..start();
      t = 4000;
      expect(c.remainingMs(w), equals(296000));
      expect(c.remainingMs(b), equals(300000));
    });

    test('completeMove switches immediately and applies the increment', () {
      final c = ChessClock(TimeControl.bullet2, nowMs: now)..start(); // 2+1
      t = 3000;
      expect(c.completeMove(), isTrue);
      expect(c.turn, equals(b));
      expect(c.remainingMs(w), equals(120000 - 3000 + 1000));
      t = 5000; // black thinks for 2s
      expect(c.remainingMs(b), equals(118000));
      expect(c.remainingMs(w), equals(118000)); // frozen
      expect(c.completeMove(), isTrue);
      expect(c.remainingMs(b), equals(118000 + 1000));
      expect(c.turn, equals(w));
    });

    test('no increment for 0-increment controls', () {
      final c = ChessClock(TimeControl.blitz3, nowMs: now)..start();
      t = 1000;
      c.completeMove();
      expect(c.remainingMs(w), equals(179000));
    });

    test('pause banks elapsed time and stops the countdown', () {
      final c = ChessClock(TimeControl.blitz5, nowMs: now)..start();
      t = 10000;
      c.pause();
      expect(c.isRunning, isFalse);
      t = 60000;
      expect(c.remainingMs(w), equals(290000));
      c.start(); // resume
      t = 61000;
      expect(c.remainingMs(w), equals(289000));
    });

    test('flag falls when the running clock reaches zero', () {
      final c = ChessClock(TimeControl.bullet1, nowMs: now)..start();
      t = 59999;
      expect(c.flagged, isNull);
      t = 60000;
      expect(c.flagged, equals(w));
      expect(c.remainingMs(w), equals(0));
      t = 90000;
      expect(c.remainingMs(w), equals(0)); // never negative
    });

    test('a move after the flag fell is refused', () {
      final c = ChessClock(TimeControl.bullet1, nowMs: now)..start();
      t = 61000;
      expect(c.completeMove(), isFalse);
      expect(c.turn, equals(w));
      expect(c.isRunning, isFalse);
      expect(c.flagged, equals(w));
    });

    test('a stopped clock never flags a player who still has time', () {
      final c = ChessClock(TimeControl.bullet1, nowMs: now);
      t = 999999;
      expect(c.flagged, isNull);
    });

    test('snapshot and restore', () {
      final c = ChessClock(TimeControl.bullet2, nowMs: now)..start();
      t = 2000;
      final snap = c.snapshot();
      c.completeMove();
      t = 9000;
      c.restore(snap);
      expect(c.isRunning, isFalse);
      expect(c.turn, equals(w));
      expect(c.remainingMs(w), equals(118000));
      expect(c.remainingMs(b), equals(120000));
    });

    test('sync adopts the server values and re-anchors', () {
      final c = ChessClock(TimeControl.blitz5, nowMs: now);
      t = 7000;
      c.sync(whiteMs: 250000, blackMs: 200000, turn: b, running: true);
      expect(c.remainingMs(w), equals(250000));
      expect(c.remainingMs(b), equals(200000));
      t = 9000;
      expect(c.remainingMs(b), equals(198000));
      expect(c.remainingMs(w), equals(250000));
      c.sync(whiteMs: 250000, blackMs: 198000, turn: b, running: false);
      t = 20000;
      expect(c.remainingMs(b), equals(198000));
    });
  });

  group('timeout rules', () {
    Board bare({
      List<(PieceType, PieceColor)> extra = const [],
    }) {
      final board = List<List<ChessPiece?>>.generate(
          8, (_) => List<ChessPiece?>.filled(8, null));
      board[7][4] = const ChessPiece(PieceType.king, PieceColor.white);
      board[0][4] = const ChessPiece(PieceType.king, PieceColor.black);
      var col = 0;
      for (final (type, color) in extra) {
        final row = color == PieceColor.white ? 6 : 1;
        board[row][col++] = ChessPiece(type, color);
      }
      return board;
    }

    test('full material can mate', () {
      final board = createInitialBoard();
      expect(hasMatingMaterial(board, w), isTrue);
      expect(timeoutWinner(board, w), equals(b));
      expect(timeoutWinner(board, b), equals(w));
    });

    test('a bare king, or king + one minor, cannot mate', () {
      expect(hasMatingMaterial(bare(), b), isFalse);
      expect(
          hasMatingMaterial(bare(extra: [(PieceType.knight, b)]), b), isFalse);
      expect(
          hasMatingMaterial(bare(extra: [(PieceType.bishop, b)]), b), isFalse);
    });

    test('two minors, a pawn, rook or queen can mate', () {
      expect(
          hasMatingMaterial(
              bare(extra: [(PieceType.knight, b), (PieceType.knight, b)]), b),
          isTrue);
      expect(hasMatingMaterial(bare(extra: [(PieceType.pawn, b)]), b), isTrue);
      expect(hasMatingMaterial(bare(extra: [(PieceType.rook, b)]), b), isTrue);
      expect(hasMatingMaterial(bare(extra: [(PieceType.queen, b)]), b), isTrue);
    });

    test('timeout is a draw if the opponent cannot ever mate', () {
      // White flags; Black has only king + knight.
      final board = bare(extra: [(PieceType.knight, b), (PieceType.queen, w)]);
      expect(timeoutWinner(board, w), isNull);
      // Black flags; White (with a queen) wins.
      expect(timeoutWinner(board, b), equals(w));
    });
  });
}
