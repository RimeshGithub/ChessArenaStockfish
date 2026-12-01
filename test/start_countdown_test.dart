import 'package:chess_arena/chess/models.dart';
import 'package:chess_arena/chess/notation.dart';
import 'package:chess_arena/chess/time_control.dart';
import 'package:chess_arena/offline/local_game_controller.dart';
import 'package:chess_arena/widgets/start_countdown_overlay.dart';
import 'package:flutter_test/flutter_test.dart';

Position sq(String s) => algebraicToPosition(s);

void main() {
  group('pre-game countdown (local multiplayer)', () {
    late int now;
    LocalGameController make({TimeControl? tc}) => LocalGameController(
          timeControl: tc,
          countdownSeconds: 5,
          nowMs: () => now,
        );

    setUp(() => now = 0);

    test('no moves are accepted until the countdown has run out', () {
      final c = make();
      expect(c.isCountingDown, isTrue);
      expect(c.countdownLeft, 5);
      expect(c.move(sq('e2'), sq('e4')), isFalse);

      now = 4999;
      expect(c.tickCountdown(), isFalse);
      expect(c.countdownLeft, 1);
      expect(c.move(sq('e2'), sq('e4')), isFalse);

      now = 5000;
      expect(c.tickCountdown(), isTrue);
      expect(c.isCountingDown, isFalse);
      expect(c.move(sq('e2'), sq('e4')), isTrue);
    });

    test('counts 5, 4, 3, 2, 1', () {
      final c = make();
      final seen = <int>[];
      for (now = 0; now < 5000; now += 1000) {
        seen.add(c.countdownLeft);
      }
      expect(seen, [5, 4, 3, 2, 1]);
    });

    test('clocks do not run during the countdown, then start', () {
      final c = make(tc: TimeControl.blitz5);
      now = 4000;
      expect(c.clock!.remainingMs(PieceColor.white), 300000);
      now = 5000;
      c.tickCountdown();
      now = 8000; // 3 s after the game began
      expect(c.clock!.remainingMs(PieceColor.white), 297000);
      expect(c.clock!.remainingMs(PieceColor.black), 300000);
    });

    test('restart counts down again', () {
      final c = make();
      now = 5000;
      c.tickCountdown();
      c.move(sq('e2'), sq('e4'));

      c.restart();
      expect(c.isCountingDown, isTrue);
      expect(c.countdownLeft, 5);
      expect(c.game.moves, isEmpty);
      expect(c.move(sq('d2'), sq('d4')), isFalse);
    });

    test('pausing is ignored during the countdown', () {
      final c = make(tc: TimeControl.blitz5);
      c.pause();
      expect(c.isPaused, isFalse);
    });

    test('local multiplayer uses a 3-second countdown', () {
      expect(kLocalStartCountdownSeconds, 3);
      expect(kStartCountdownSeconds, 5);
    });

    test('without a countdown the game starts at once (existing behaviour)', () {
      final c = LocalGameController(nowMs: () => now);
      expect(c.isCountingDown, isFalse);
      expect(c.move(sq('e2'), sq('e4')), isTrue);
    });
  });
}
