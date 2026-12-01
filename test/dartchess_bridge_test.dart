import 'package:chess_arena/chess/dartchess_bridge.dart';
import 'package:chess_arena/chess/initial_board.dart';
import 'package:chess_arena/chess/models.dart';
import 'package:chess_arena/chess/notation.dart';
import 'package:dartchess/dartchess.dart' as dc;
import 'package:flutter_test/flutter_test.dart';

Board emptyBoard() =>
    List.generate(8, (_) => List<ChessPiece?>.filled(8, null));

void main() {
  group('square mapping', () {
    test('matches ChessArena algebraic notation on all 64 squares', () {
      for (var r = 0; r < 8; r++) {
        for (var c = 0; c < 8; c++) {
          final pos = Position(r, c);
          expect(positionToSquare(pos).name, equals(positionToAlgebraic(pos)));
        }
      }
    });

    test('round-trips Position -> Square -> Position', () {
      for (var r = 0; r < 8; r++) {
        for (var c = 0; c < 8; c++) {
          final pos = Position(r, c);
          expect(squareToPosition(positionToSquare(pos)) == pos, isTrue);
        }
      }
    });

    test('corners and king squares land where chess says they do', () {
      expect(positionToSquare(const Position(0, 0)), equals(dc.Square.a8));
      expect(positionToSquare(const Position(7, 7)), equals(dc.Square.h1));
      expect(positionToSquare(const Position(7, 4)), equals(dc.Square.e1));
      expect(positionToSquare(const Position(0, 4)), equals(dc.Square.e8));
    });
  });

  group('piece kinds', () {
    test('all 12 colour/type combinations map to 12 distinct kinds', () {
      final kinds = <dc.PieceKind>{};
      for (final color in PieceColor.values) {
        for (final type in PieceType.values) {
          final kind = pieceKindOf(type, color);
          expect(kind.side, equals(sideOf(color)));
          expect(kind.role, equals(roleOf(type)));
          kinds.add(kind);
        }
      }
      expect(kinds.length, equals(12));
    });
  });

  group('FEN', () {
    test('initial position', () {
      expect(
        boardToFen(createInitialBoard(), PieceColor.white),
        equals('rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w - - 0 1'),
      );
    });

    test('after 1. e4 with black to move', () {
      final b = createInitialBoard();
      b[4][4] = b[6][4];
      b[6][4] = null;
      expect(
        boardToFen(b, PieceColor.black),
        equals('rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b - - 0 1'),
      );
    });

    test('dartchess reads back exactly the pieces we wrote', () {
      // A lopsided position so a mirrored/rotated mapping can't pass by luck.
      final b = emptyBoard();
      b[0][1] = const ChessPiece(PieceType.knight, PieceColor.black); // b8
      b[3][6] = const ChessPiece(PieceType.queen, PieceColor.white); // g5
      b[7][4] = const ChessPiece(PieceType.king, PieceColor.white); // e1
      b[0][4] = const ChessPiece(PieceType.king, PieceColor.black); // e8
      b[6][0] = const ChessPiece(PieceType.pawn, PieceColor.white); // a2
      b[2][7] = const ChessPiece(PieceType.rook, PieceColor.black); // h6

      final setup = dc.Setup.parseFen(boardToFen(b, PieceColor.white));
      var seen = 0;
      for (var r = 0; r < 8; r++) {
        for (var c = 0; c < 8; c++) {
          final ours = b[r][c];
          final theirs = setup.board.pieceAt(positionToSquare(Position(r, c)));
          if (ours == null) {
            expect(theirs == null, isTrue);
          } else {
            seen++;
            expect(theirs == null, isFalse);
            expect(theirs!.role, equals(roleOf(ours.type)));
            expect(theirs.color, equals(sideOf(ours.color)));
          }
        }
      }
      expect(seen, equals(6));
    });
  });

  group('legal move map', () {
    int destinations(Map<dc.Square, Set<dc.Square>> m) =>
        m.values.fold(0, (sum, s) => sum + s.length);

    test('white and black each have 20 opening moves from 10 pieces', () {
      final b = createInitialBoard();
      for (final color in PieceColor.values) {
        final map = legalMoveMap(b, color);
        expect(destinations(map), equals(20));
        expect(map.length, equals(10));
      }
    });

    test('only contains the requested colour', () {
      final map = legalMoveMap(createInitialBoard(), PieceColor.white);
      for (final from in map.keys) {
        // White pieces start on ranks 1 and 2.
        expect(from.rank.value <= 1, isTrue);
      }
    });

    test('a pinned piece has no legal moves', () {
      final b = emptyBoard();
      b[7][4] = const ChessPiece(PieceType.king, PieceColor.white); // e1
      b[6][4] = const ChessPiece(PieceType.bishop, PieceColor.white); // e2
      b[0][4] = const ChessPiece(PieceType.rook, PieceColor.black); // e8
      b[0][0] = const ChessPiece(PieceType.king, PieceColor.black); // a8
      final map = legalMoveMap(b, PieceColor.white);
      expect(map.containsKey(dc.Square.e2), isFalse);
      expect(map.containsKey(dc.Square.e1), isTrue);
    });
  });
}
