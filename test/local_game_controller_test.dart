import 'package:chess_arena/chess/models.dart';
import 'package:chess_arena/chess/notation.dart';
import 'package:chess_arena/offline/local_game_controller.dart';
import 'package:chess_arena/offline/offline_game.dart';
import 'package:flutter_test/flutter_test.dart';

Position sq(String s) => algebraicToPosition(s);

void main() {
  group('LocalGameController', () {
    test('players alternate and each move notifies listeners', () {
      final c = LocalGameController();
      var notified = 0;
      c.addListener(() => notified++);

      expect(c.turn, equals(PieceColor.white));
      expect(c.move(sq('e2'), sq('e4')), isTrue);
      expect(c.turn, equals(PieceColor.black));
      expect(c.move(sq('e7'), sq('e5')), isTrue);
      expect(c.turn, equals(PieceColor.white));
      expect(notified, equals(2));
    });

    test('illegal and wrong-side moves are rejected silently', () {
      final c = LocalGameController();
      var notified = 0;
      c.addListener(() => notified++);

      expect(c.move(sq('e2'), sq('e5')), isFalse); // illegal
      expect(c.move(sq('e7'), sq('e5')), isFalse); // Black piece, White's turn
      expect(c.game.moves.isEmpty, isTrue);
      expect(c.turn, equals(PieceColor.white));
      expect(notified, equals(0));
    });

    test('undo steps back one move at a time, for either player', () {
      final c = LocalGameController();
      expect(c.canUndo, isFalse);
      c.move(sq('e2'), sq('e4'));
      c.move(sq('e7'), sq('e5'));
      c.move(sq('g1'), sq('f3'));
      expect(c.turn, equals(PieceColor.black));

      c.undo(); // takes back White's Nf3
      expect(c.turn, equals(PieceColor.white));
      expect(c.game.moves.length, equals(2));
      c.undo(); // takes back Black's ...e5
      expect(c.turn, equals(PieceColor.black));
      c.undo();
      expect(c.turn, equals(PieceColor.white));
      expect(c.canUndo, isFalse);
      c.undo(); // nothing left: harmless
      expect(c.game.moves.isEmpty, isTrue);
    });

    test('the last-move highlight follows undo', () {
      final c = LocalGameController();
      c.move(sq('e2'), sq('e4'));
      c.move(sq('d7'), sq('d5'));
      expect(c.game.lastTo == sq('d5'), isTrue);
      c.undo();
      expect(c.game.lastFrom == sq('e2'), isTrue);
      expect(c.game.lastTo == sq('e4'), isTrue);
    });

    test("fool's mate ends the game; undo reopens it", () {
      final c = LocalGameController();
      c.move(sq('f2'), sq('f3'));
      c.move(sq('e7'), sq('e5'));
      c.move(sq('g2'), sq('g4'));
      c.move(sq('d8'), sq('h4'));
      expect(c.game.end, equals(GameEnd.checkmate));
      expect(c.game.winner, equals(PieceColor.black));
      expect(c.move(sq('a2'), sq('a3')), isFalse);
      c.undo(); // takes back ...Qh4#, so it is Black's move again
      expect(c.game.isOver, isFalse);
      expect(c.turn, equals(PieceColor.black));
      expect(c.move(sq('a7'), sq('a6')), isTrue);
    });

    test('draw rules apply here too (threefold repetition)', () {
      final c = LocalGameController();
      for (var i = 0; i < 2; i++) {
        c.move(sq('g1'), sq('f3'));
        c.move(sq('g8'), sq('f6'));
        c.move(sq('f3'), sq('g1'));
        c.move(sq('f6'), sq('g8'));
      }
      expect(c.game.end, equals(GameEnd.threefoldRepetition));
    });

    test('restart starts a fresh game with White to move', () {
      final c = LocalGameController();
      var notified = 0;
      c.addListener(() => notified++);
      c.move(sq('e2'), sq('e4'));
      c.restart();
      expect(c.game.moves.isEmpty, isTrue);
      expect(c.turn, equals(PieceColor.white));
      expect(notified, equals(2));
    });
  });
}
