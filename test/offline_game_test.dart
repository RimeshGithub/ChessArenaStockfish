import 'package:chess_arena/ai/ai_engine.dart';
import 'package:chess_arena/ai/ai_service.dart';
import 'package:chess_arena/ai/minimax_engine.dart';
import 'package:chess_arena/chess/models.dart';
import 'package:chess_arena/chess/move_validation.dart';
import 'package:chess_arena/chess/notation.dart';
import 'package:chess_arena/offline/offline_game.dart';
import 'package:flutter_test/flutter_test.dart';

Board emptyBoard() =>
    List.generate(8, (_) => List<ChessPiece?>.filled(8, null));
ChessPiece wp(PieceType t) => ChessPiece(t, PieceColor.white);
ChessPiece bp(PieceType t) => ChessPiece(t, PieceColor.black);
Position sq(String s) => algebraicToPosition(s);

bool play(OfflineGame g, String from, String to) => g.tryMove(sq(from), sq(to));

void main() {
  group('OfflineGame rules', () {
    test('rejects illegal moves and wrong-colour moves', () {
      final g = OfflineGame();
      expect(play(g, 'e2', 'e5'), isFalse); // pawn can't jump three
      expect(play(g, 'e7', 'e5'), isFalse); // Black piece on White's turn
      expect(play(g, 'e2', 'e4'), isTrue);
      expect(g.turn, equals(PieceColor.black));
    });

    test("fool's mate is checkmate and Black wins", () {
      final g = OfflineGame();
      play(g, 'f2', 'f3');
      play(g, 'e7', 'e5');
      play(g, 'g2', 'g4');
      play(g, 'd8', 'h4');
      expect(g.end, equals(GameEnd.checkmate));
      expect(g.winner, equals(PieceColor.black));
      expect(g.moves.last.isCheckmate, isTrue);
      expect(g.checkedKing == null, isFalse);
      expect(play(g, 'a2', 'a3'), isFalse); // game over: no more moves
    });

    test('stalemate is a draw with no winner', () {
      final b = emptyBoard();
      b[0][7] = bp(PieceType.king); // h8
      b[1][5] = wp(PieceType.king); // f7
      b[7][6] = wp(PieceType.queen); // g1
      final g = OfflineGame.fromPosition(b, PieceColor.white);
      expect(play(g, 'g1', 'g6'), isTrue); // Qg6: Black not in check, no moves
      expect(g.end, equals(GameEnd.stalemate));
      expect(g.winner == null, isTrue);
    });

    test('insufficient material', () {
      final kk = emptyBoard();
      kk[7][4] = wp(PieceType.king);
      kk[0][4] = bp(PieceType.king);
      expect(isInsufficientMaterial(kk), isTrue);

      final kn = emptyBoard();
      kn[7][4] = wp(PieceType.king);
      kn[0][4] = bp(PieceType.king);
      kn[4][4] = wp(PieceType.knight);
      expect(isInsufficientMaterial(kn), isTrue);

      final kr = emptyBoard();
      kr[7][4] = wp(PieceType.king);
      kr[0][4] = bp(PieceType.king);
      kr[4][4] = wp(PieceType.rook);
      expect(isInsufficientMaterial(kr), isFalse);

      // bishops on the same colour complex -> dead; on opposite -> not dead
      final same = emptyBoard();
      same[7][4] = wp(PieceType.king);
      same[0][4] = bp(PieceType.king);
      same[7][2] = wp(PieceType.bishop); // c1 (dark)
      same[0][5] = bp(PieceType.bishop); // f8 (dark)
      expect(isInsufficientMaterial(same), isTrue);
      same[0][5] = null;
      same[0][2] = bp(PieceType.bishop); // c8 (light)
      expect(isInsufficientMaterial(same), isFalse);
    });

    test('capturing down to bare kings ends the game as a draw', () {
      final b = emptyBoard();
      b[7][4] = wp(PieceType.king);
      b[0][0] = bp(PieceType.king);
      b[6][4] = bp(PieceType.knight); // e2, takeable by the king
      b[5][0] = wp(PieceType.knight); // a3... then K x N leaves K+N v K: also dead
      final g = OfflineGame.fromPosition(b, PieceColor.white);
      expect(g.isOver, isFalse);
      expect(play(g, 'e1', 'e2'), isTrue);
      expect(g.end, equals(GameEnd.insufficientMaterial));
    });

    test('threefold repetition', () {
      final g = OfflineGame();
      for (var i = 0; i < 2; i++) {
        play(g, 'g1', 'f3');
        play(g, 'g8', 'f6');
        play(g, 'f3', 'g1');
        expect(g.isOver, isFalse);
        play(g, 'f6', 'g8');
      }
      expect(g.end, equals(GameEnd.threefoldRepetition));
    });

    test('fifty-move rule', () {
      final b = emptyBoard();
      b[7][4] = wp(PieceType.king);
      b[0][4] = bp(PieceType.king);
      b[7][0] = wp(PieceType.rook);
      final g = OfflineGame.fromPosition(b, PieceColor.white, halfmoveClock: 99);
      expect(play(g, 'a1', 'a2'), isTrue);
      expect(g.end, equals(GameEnd.fiftyMoveRule));
    });

    test('pawn promotion auto-queens', () {
      final b = emptyBoard();
      b[7][4] = wp(PieceType.king);
      b[0][0] = bp(PieceType.king);
      b[1][6] = wp(PieceType.pawn); // g7
      final g = OfflineGame.fromPosition(b, PieceColor.white);
      expect(play(g, 'g7', 'g8'), isTrue);
      expect(g.board[0][6]!.type, equals(PieceType.queen));
    });

    test('undo restores board, turn, history and repetition counts', () {
      final g = OfflineGame();
      final start = g.board;
      play(g, 'e2', 'e4');
      play(g, 'e7', 'e5');
      expect(g.moves.length, equals(2));
      expect(g.undoPly(), isTrue);
      expect(g.turn, equals(PieceColor.black));
      expect(g.moves.length, equals(1));
      expect(g.board[3][4] == null, isTrue); // e5 empty again
      expect(g.undoPly(), isTrue);
      expect(identical(g.board, start), isTrue);
      expect(g.turn, equals(PieceColor.white));
      expect(g.lastFrom == null, isTrue);
      expect(g.undoPly(), isFalse);
      // after undoing everything the start position is counted exactly once
      expect(g.positionCounts.values.fold(0, (a, b) => a + b), equals(1));
    });

    test('undo after checkmate reopens the game', () {
      final g = OfflineGame();
      play(g, 'f2', 'f3');
      play(g, 'e7', 'e5');
      play(g, 'g2', 'g4');
      play(g, 'd8', 'h4');
      expect(g.isOver, isTrue);
      expect(g.undoPly(), isTrue);
      expect(g.isOver, isFalse);
      expect(play(g, 'a7', 'a6'), isTrue);
    });
  });

  group('AI engine', () {
    test('finds mate in one at every difficulty', () {
      final b = emptyBoard();
      b[7][6] = wp(PieceType.king); // g1
      b[7][0] = wp(PieceType.rook); // a1
      b[0][6] = bp(PieceType.king); // g8
      b[1][5] = bp(PieceType.pawn);
      b[1][6] = bp(PieceType.pawn);
      b[1][7] = bp(PieceType.pawn);
      for (final d in AiDifficulty.values) {
        final m = MinimaxEngine.searchSync(AiRequest(
            board: b, sideToMove: PieceColor.white, difficulty: d, seed: 1));
        expect(m == null, isFalse);
        expect(positionToAlgebraic(m!.from) + positionToAlgebraic(m.to),
            equals('a1a8'));
      }
    });

    test('returns null when there is no legal move', () {
      final g = OfflineGame();
      play(g, 'f2', 'f3');
      play(g, 'e7', 'e5');
      play(g, 'g2', 'g4');
      play(g, 'd8', 'h4');
      final m = MinimaxEngine.searchSync(AiRequest(
          board: g.board,
          sideToMove: g.turn,
          difficulty: AiDifficulty.level3));
      expect(m == null, isTrue);
    });

    test('takes a free queen', () {
      final b = emptyBoard();
      b[7][4] = wp(PieceType.king);
      b[0][4] = bp(PieceType.king);
      b[4][3] = wp(PieceType.pawn); // d4
      b[3][4] = bp(PieceType.queen); // e5
      final m = MinimaxEngine.searchSync(AiRequest(
          board: b,
          sideToMove: PieceColor.white,
          difficulty: AiDifficulty.level5,
          seed: 2));
      expect(positionToAlgebraic(m!.to), equals('e5'));
    });

    test('its move generator matches ChessArena\'s rules', () {
      // Opening position plus a position with a pin and a check.
      final g = OfflineGame();
      play(g, 'e2', 'e4');
      play(g, 'd7', 'd5');
      play(g, 'f1', 'b5'); // Bb5+ : Black is in check
      for (final side in PieceColor.values) {
        final ref = <String>{};
        for (var r = 0; r < 8; r++) {
          for (var c = 0; c < 8; c++) {
            final p = g.board[r][c];
            if (p != null && p.color == side) {
              for (final t in getLegalMoves(g.board, Position(r, c), side)) {
                ref.add('$r$c${t.row}${t.col}');
              }
            }
          }
        }
        final eng = {
          for (final (f, t) in MinimaxEngine.legalMoves(g.board, side))
            '${f.row}${f.col}${t.row}${t.col}'
        };
        expect(eng.length, equals(ref.length));
        expect(ref.containsAll(eng), isTrue);
      }
    });
  });

  group('AiService', () {
    test('plays a legal move from the real engine (in a background isolate)',
        () async {
      final g = OfflineGame();
      final m = await AiService().chooseMove(AiRequest(
          board: g.board,
          sideToMove: g.turn,
          difficulty: AiDifficulty.level1));
      expect(m == null, isFalse);
      expect(getLegalMoves(g.board, m!.from, g.turn).contains(m.to), isTrue);
    });

    test('replaces an illegal engine move with a legal one', () async {
      final g = OfflineGame();
      final service = AiService(engine: _BrokenEngine());
      final m = await service.chooseMove(AiRequest(
          board: g.board,
          sideToMove: g.turn,
          difficulty: AiDifficulty.level3));
      expect(getLegalMoves(g.board, m!.from, g.turn).contains(m.to), isTrue);
    });

    test('survives an engine that throws', () async {
      final g = OfflineGame();
      final m = await AiService(engine: _ThrowingEngine()).chooseMove(
          AiRequest(
              board: g.board,
              sideToMove: g.turn,
              difficulty: AiDifficulty.level3));
      expect(m == null, isFalse);
    });
  });
}

class _BrokenEngine implements ChessAiEngine {
  @override
  String get name => 'broken';
  @override
  Future<AiMove?> chooseMove(AiRequest r) async =>
      const AiMove(Position(0, 0), Position(5, 5)); // a8 -> f3: never legal
}

class _ThrowingEngine implements ChessAiEngine {
  @override
  String get name => 'throws';
  @override
  Future<AiMove?> chooseMove(AiRequest r) async => throw StateError('boom');
}
