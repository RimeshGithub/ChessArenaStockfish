import 'package:chess_arena/ai/ai_engine.dart';
import 'package:chess_arena/ai/ai_service.dart';
import 'package:chess_arena/chess/models.dart';
import 'package:chess_arena/chess/initial_board.dart';
import 'package:chess_arena/chess/notation.dart';
import 'package:chess_arena/offline/offline_controller.dart';
import 'package:flutter_test/flutter_test.dart';

Position sq(String s) => algebraicToPosition(s);

/// Engine stub: answers after [delay], so tests control timing precisely.
class _SlowEngine implements ChessAiEngine {
  _SlowEngine(this.delay);
  final Duration delay;
  int calls = 0;
  @override
  String get name => 'slow';
  @override
  Future<AiMove?> chooseMove(AiRequest r) async {
    calls++;
    await Future<void>.delayed(delay);
    return null; // AiService falls back to a random legal move
  }
}

OfflineGameController make(PieceColor color, {int ms = 20, _SlowEngine? engine}) =>
    OfflineGameController(
      playerColor: color,
      difficulty: AiDifficulty.level3,
      ai: AiService(engine: engine ?? _SlowEngine(Duration(milliseconds: ms))),
      minThinkTime: Duration.zero,
    );

Future<void> settle([int ms = 200]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  group('OfflineGameController', () {
    test('custom board: starts from it and restart returns to it', () async {
      final custom = createInitialBoard();
      custom[6][4] = null; // a board with White's e-pawn missing
      final c = OfflineGameController(
        playerColor: PieceColor.white,
        difficulty: AiDifficulty.level3,
        initialBoard: custom,
        ai: AiService(engine: _SlowEngine(const Duration(milliseconds: 20))),
        minThinkTime: Duration.zero,
      );
      expect(c.game.board[6][4], isNull);
      expect(c.playerMove(sq('d2'), sq('d4')), isTrue);
      await settle();
      c.restart();
      expect(c.game.moves, isEmpty);
      expect(c.game.board[6][4], isNull);
      expect(c.game.board[6][3], isNotNull); // d-pawn back home
      c.dispose();
    });

    test('White: player moves, then the computer answers with a legal move',
        () async {
      final c = make(PieceColor.white);
      expect(c.isPlayerTurn, isTrue);
      expect(c.playerMove(sq('e2'), sq('e4')), isTrue);
      expect(c.isThinking, isTrue);
      expect(c.playerMove(sq('d2'), sq('d4')), isFalse); // not your turn
      await settle();
      expect(c.isThinking, isFalse);
      expect(c.game.moves.length, equals(2));
      expect(c.game.moves.last.color, equals(PieceColor.black));
      expect(c.isPlayerTurn, isTrue);
      c.dispose();
    });

    test('Black: the computer opens the game', () async {
      final c = make(PieceColor.black);
      expect(c.isThinking, isTrue);
      expect(c.isPlayerTurn, isFalse);
      await settle();
      expect(c.game.moves.length, equals(1));
      expect(c.game.moves.first.color, equals(PieceColor.white));
      expect(c.isPlayerTurn, isTrue);
      c.dispose();
    });

    test('illegal moves are rejected without side effects', () async {
      final c = make(PieceColor.white);
      expect(c.playerMove(sq('e2'), sq('e5')), isFalse);
      expect(c.playerMove(sq('e7'), sq('e5')), isFalse);
      expect(c.game.moves.isEmpty, isTrue);
      expect(c.isThinking, isFalse);
      c.dispose();
    });

    test('undo takes back both the move and the reply', () async {
      final c = make(PieceColor.white);
      c.playerMove(sq('e2'), sq('e4'));
      await settle();
      expect(c.game.moves.length, equals(2));
      expect(c.canUndo, isTrue);
      c.undo();
      expect(c.game.moves.length, equals(0));
      expect(c.game.turn, equals(PieceColor.white));
      expect(c.canUndo, isFalse);
      c.dispose();
    });

    test('undo while the computer is thinking cancels its move', () async {
      final c = make(PieceColor.white, ms: 150);
      c.playerMove(sq('e2'), sq('e4'));
      expect(c.isThinking, isTrue);
      c.undo(); // before the engine answered
      expect(c.isThinking, isFalse);
      expect(c.game.moves.length, equals(0));
      await settle(400); // the stale result arrives and must be ignored
      expect(c.game.moves.length, equals(0));
      expect(c.isPlayerTurn, isTrue);
      c.dispose();
    });

    test('as Black, undo never removes the computer\'s opening move', () async {
      final c = make(PieceColor.black);
      await settle();
      expect(c.canUndo, isFalse); // nothing of the player's to take back
      c.undo();
      expect(c.game.moves.length, equals(1));
      c.playerMove(sq('e7'), sq('e5'));
      await settle();
      expect(c.game.moves.length, equals(3));
      c.undo();
      expect(c.game.moves.length, equals(1));
      expect(c.game.turn, equals(PieceColor.black));
      c.dispose();
    });

    test('restart clears the game; a stale AI result is ignored', () async {
      final c = make(PieceColor.white, ms: 150);
      c.playerMove(sq('e2'), sq('e4'));
      c.restart();
      expect(c.game.moves.isEmpty, isTrue);
      await settle(400);
      expect(c.game.moves.isEmpty, isTrue);
      expect(c.isPlayerTurn, isTrue);
      c.dispose();
    });

    test('restart as Black makes the computer open again', () async {
      final c = make(PieceColor.black);
      await settle();
      c.playerMove(sq('e7'), sq('e5'));
      await settle();
      c.restart();
      expect(c.isThinking, isTrue);
      await settle();
      expect(c.game.moves.length, equals(1));
      c.dispose();
    });

    test('a finished game stops the computer and blocks moves', () async {
      final c = make(PieceColor.white);
      // Fool's mate: force the computer's replies by playing both sides'
      // moves through the game object the controller owns.
      c.playerMove(sq('f2'), sq('f3'));
      c.undo(); // cancel the reply so we can script the position
      final g = c.game;
      g.tryMove(sq('f2'), sq('f3'));
      g.tryMove(sq('e7'), sq('e5'));
      g.tryMove(sq('g2'), sq('g4'));
      g.tryMove(sq('d8'), sq('h4'));
      expect(g.isOver, isTrue);
      expect(c.isPlayerTurn, isFalse);
      expect(c.playerMove(sq('a2'), sq('a3')), isFalse);
      c.dispose();
    });

    test('disposing mid-search is safe', () async {
      final c = make(PieceColor.white, ms: 100);
      c.playerMove(sq('e2'), sq('e4'));
      c.dispose();
      await settle(300); // must not throw
    });
  });
}
