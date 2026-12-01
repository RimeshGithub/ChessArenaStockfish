import 'package:chess_arena/chess/models.dart';
import 'package:chess_arena/chess/notation.dart';
import 'package:chess_arena/chess/time_control.dart';
import 'package:chess_arena/offline/local_game_controller.dart';
import 'package:flutter_test/flutter_test.dart';

Position sq(String s) => algebraicToPosition(s);

const w = PieceColor.white;
const b = PieceColor.black;

void main() {
  late int t;
  int now() => t;
  setUp(() => t = 0);

  LocalGameController timed(TimeControl tc) =>
      LocalGameController(timeControl: tc, nowMs: now);

  group('untimed (classical) mode is unchanged', () {
    test('no clock, never times out', () {
      final c = LocalGameController();
      expect(c.isTimed, isFalse);
      expect(c.clock, isNull);
      expect(c.checkTimeout(), isFalse);
      expect(c.timedOut, isNull);
      expect(c.isOver, isFalse);
      c.pause(); // harmless
      expect(c.isPaused, isFalse);
      expect(c.move(sq('e2'), sq('e4')), isTrue);
    });
  });

  group('timed pass-and-play', () {
    test("White's clock runs from the start, then the clocks swap", () {
      final c = timed(TimeControl.blitz5);
      final clock = c.clock!;
      expect(clock.isRunning, isTrue);
      t = 3000;
      expect(clock.remainingMs(w), equals(297000));
      expect(clock.remainingMs(b), equals(300000));

      expect(c.move(sq('e2'), sq('e4')), isTrue);
      t = 5000;
      expect(clock.remainingMs(w), equals(297000)); // stopped on the move
      expect(clock.remainingMs(b), equals(298000)); // Black's now running

      expect(c.move(sq('e7'), sq('e5')), isTrue);
      t = 6000;
      expect(clock.remainingMs(b), equals(298000));
      expect(clock.remainingMs(w), equals(296000));
    });

    test('increment is added after each completed move', () {
      final c = timed(TimeControl.bullet2); // 2+1
      t = 4000;
      c.move(sq('e2'), sq('e4'));
      expect(c.clock!.remainingMs(w), equals(120000 - 4000 + 1000));
      t = 6000;
      c.move(sq('e7'), sq('e5'));
      expect(c.clock!.remainingMs(b), equals(120000 - 2000 + 1000));
    });

    test('an illegal move does not touch the clocks', () {
      final c = timed(TimeControl.blitz5);
      t = 2000;
      expect(c.move(sq('e2'), sq('e5')), isFalse);
      expect(c.clock!.turn, equals(w));
      expect(c.clock!.remainingMs(w), equals(298000));
    });

    test('running out of time ends the game and the opponent wins', () {
      final c = timed(TimeControl.bullet1);
      var notified = 0;
      c.addListener(() => notified++);
      c.move(sq('e2'), sq('e4'));
      t = 59000;
      expect(c.checkTimeout(), isFalse); // Black still has 1 s
      t = 60000;
      expect(c.checkTimeout(), isTrue);
      expect(c.timedOut, equals(b));
      expect(c.winner, equals(w));
      expect(c.timeoutIsDraw, isFalse);
      expect(c.isOver, isTrue);
      expect(c.clock!.isRunning, isFalse);
      expect(notified >= 2, isTrue);
      // The board is locked and it can't fire twice.
      expect(c.move(sq('e7'), sq('e5')), isFalse);
      expect(c.checkTimeout(), isFalse);
    });

    test('a move attempted after the flag fell is rejected and ends the game',
        () {
      final c = timed(TimeControl.bullet1);
      t = 61000; // White never moved
      expect(c.move(sq('e2'), sq('e4')), isFalse);
      expect(c.timedOut, equals(w));
      expect(c.winner, equals(b));
      expect(c.game.moves.isEmpty, isTrue);
    });

    test('checkmate stops the clocks', () {
      final c = timed(TimeControl.blitz5);
      c.move(sq('f2'), sq('f3'));
      c.move(sq('e7'), sq('e5'));
      c.move(sq('g2'), sq('g4'));
      c.move(sq('d8'), sq('h4'));
      expect(c.game.isOver, isTrue);
      expect(c.clock!.isRunning, isFalse);
      final frozen = c.clock!.remainingMs(w);
      t = 500000; // lots of time passes
      expect(c.clock!.remainingMs(w), equals(frozen));
      expect(c.checkTimeout(), isFalse);
      expect(c.timedOut, isNull);
    });

    test('pause freezes both clocks and blocks moves; resume continues', () {
      final c = timed(TimeControl.blitz5);
      t = 10000;
      c.pause();
      expect(c.isPaused, isTrue);
      t = 100000;
      expect(c.clock!.remainingMs(w), equals(290000));
      expect(c.move(sq('e2'), sq('e4')), isFalse);
      expect(c.checkTimeout(), isFalse);
      c.resume();
      expect(c.isPaused, isFalse);
      t = 105000;
      expect(c.clock!.remainingMs(w), equals(285000));
      expect(c.move(sq('e2'), sq('e4')), isTrue);
    });

    test('pause does nothing in a finished game', () {
      final c = timed(TimeControl.bullet1);
      t = 61000;
      c.checkTimeout();
      c.pause();
      expect(c.isPaused, isFalse);
    });

    test('undo restores the clocks to just before the undone move', () {
      final c = timed(TimeControl.bullet2);
      t = 5000;
      c.move(sq('e2'), sq('e4')); // White: 120 - 5 + 1 = 116 s
      t = 9000;
      c.move(sq('e7'), sq('e5')); // Black: 120 - 4 + 1 = 117 s
      c.undo(); // takes back ...e5
      expect(c.turn, equals(b));
      expect(c.clock!.isRunning, isTrue);
      // Clocks return to the instant just before ...e5 was played: Black's
      // 4 s of thinking stay spent, and Black's clock runs again.
      expect(c.clock!.remainingMs(w), equals(116000));
      expect(c.clock!.remainingMs(b), equals(116000));
      t = 10000;
      expect(c.clock!.remainingMs(b), equals(115000));
    });

    test('undo while paused stays paused', () {
      final c = timed(TimeControl.blitz5);
      c.move(sq('e2'), sq('e4'));
      c.pause();
      c.undo();
      expect(c.isPaused, isTrue);
      expect(c.clock!.isRunning, isFalse);
    });

    test('undo reopens a game that ended on time', () {
      final c = timed(TimeControl.bullet1);
      t = 10000;
      c.move(sq('e2'), sq('e4'));
      t = 70000; // Black flags
      c.checkTimeout();
      expect(c.isOver, isTrue);
      c.undo();
      expect(c.isOver, isFalse);
      expect(c.timedOut, isNull);
      expect(c.turn, equals(w));
      expect(c.clock!.isRunning, isTrue);
      expect(c.clock!.remainingMs(w), equals(50000)); // 10 s were spent
    });

    test('restart resets the clocks and clears a timeout', () {
      final c = timed(TimeControl.bullet1);
      t = 61000;
      c.checkTimeout();
      expect(c.isOver, isTrue);
      c.restart();
      expect(c.isOver, isFalse);
      expect(c.clock!.remainingMs(w), equals(60000));
      expect(c.clock!.remainingMs(b), equals(60000));
      expect(c.clock!.isRunning, isTrue);
      t = 62000;
      expect(c.clock!.remainingMs(w), equals(59000));
    });
  });
}
