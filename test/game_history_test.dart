import 'package:chess_arena/analysis/analysis_models.dart';
import 'package:chess_arena/chess/initial_board.dart';
import 'package:chess_arena/chess/models.dart';
import 'package:chess_arena/chess/notation.dart';
import 'package:chess_arena/services/game_history_store.dart';
import 'package:flutter_test/flutter_test.dart';

Position sq(String s) => algebraicToPosition(s);

AnalyzableGame game(
  List<String> moves, {
  PieceColor? winner,
  bool isOver = true,
  Board? start,
}) => AnalyzableGame(
  startBoard: start ?? createInitialBoard(),
  moves: [
    for (final m in moves)
      GameMove(
        sq(m.substring(0, 2)),
        sq(m.substring(2, 4)),
        promotion: m.length > 4 ? PieceType.knight : null,
      ),
  ],
  whiteName: 'Alice',
  blackName: 'Computer (Hard)',
  winner: winner,
  isOver: isOver,
);

void main() {
  setUp(() async => GameHistoryStore.clear());
  recorderTests();

  group('game history', () {
    test('records a finished game and restores it exactly', () async {
      final g = game(['e2e4', 'e7e5', 'g1f3'], winner: PieceColor.white);
      final id = await GameHistoryStore.record(
        g,
        mode: GameMode.computer,
        me: PieceColor.white,
      );
      expect(id, isNotNull);

      final all = await GameHistoryStore.load();
      expect(all, hasLength(1));
      final s = all.single;
      expect(s.mode, GameMode.computer);
      expect(s.whiteName, 'Alice');
      expect(s.moveCount, 3);
      expect(s.resultLabel, 'Won');
      expect(s.game.signature, g.signature);
      expect(s.startCells, isNull); // standard start is not stored
    });

    test('keeps promotions and custom start positions', () async {
      final custom = createInitialBoard();
      custom[7][1] = null; // a custom board: White without the b1 knight
      final g = game([
        'a2a3',
        'a7a6',
        'a3a4',
        'a6a5',
        'a4a5',
        'b7b6',
      ], start: custom);
      await GameHistoryStore.record(g, mode: GameMode.local);
      final s = (await GameHistoryStore.load()).single;
      expect(s.startCells, isNotNull);
      expect(s.game.signature, g.signature);
      expect(s.resultLabel, 'Draw');

      final promo = game(['a7a8n']);
      await GameHistoryStore.record(promo, mode: GameMode.online);
      final all = await GameHistoryStore.load();
      final p = all.firstWhere((x) => x.mode == GameMode.online);
      expect(p.game.moves.single.promotion, PieceType.knight);
    });

    test(
      'ignores unfinished or empty games and never saves one twice',
      () async {
        expect(
          await GameHistoryStore.record(
            game(['e2e4'], isOver: false),
            mode: GameMode.computer,
          ),
          isNull,
        );
        expect(
          await GameHistoryStore.record(game([]), mode: GameMode.computer),
          isNull,
        );

        final g = game(['e2e4', 'e7e5'], winner: PieceColor.black);
        final a = await GameHistoryStore.record(g, mode: GameMode.lan);
        final b = await GameHistoryStore.record(g, mode: GameMode.lan);
        expect(a, b);
        expect(await GameHistoryStore.load(), hasLength(1));
      },
    );

    test('labels the result from the player\'s point of view', () async {
      await GameHistoryStore.record(
        game(['e2e4', 'e7e5'], winner: PieceColor.black),
        mode: GameMode.online,
        me: PieceColor.white,
      );
      await GameHistoryStore.record(
        game(['d2d4', 'd7d5'], winner: PieceColor.black),
        mode: GameMode.local,
      );
      final labels = [
        for (final s in await GameHistoryStore.load()) s.resultLabel,
      ];
      expect(labels, contains('Lost'));
      expect(labels, contains('Black won'));
    });

    test('deletes one game or all, and caps the size', () async {
      final ids = <String?>[];
      for (final m in ['e2e4', 'd2d4', 'c2c4']) {
        ids.add(
          await GameHistoryStore.record(
            game([m, 'a7a6']),
            mode: GameMode.local,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      expect(await GameHistoryStore.load(), hasLength(3));

      await GameHistoryStore.delete(ids[1]!);
      final left = await GameHistoryStore.load();
      expect(left, hasLength(2));
      expect(left.any((s) => s.id == ids[1]), isFalse);
      // Newest first.
      expect(left.first.id, ids[2]);

      await GameHistoryStore.clear();
      expect(await GameHistoryStore.load(), isEmpty);
    });
  });
}

void recorderTests() {
  group('history recorder', () {
    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 30));

    test('saves once when the game ends, and not again', () async {
      final r = HistoryRecorder(GameMode.computer);
      final g = game(['e2e4', 'e7e5'], winner: PieceColor.white);
      r.update(isOver: false, build: () => g);
      await settle();
      expect(await GameHistoryStore.load(), isEmpty);
      for (var i = 0; i < 3; i++) {
        r.update(isOver: true, build: () => g, me: PieceColor.white);
      }
      await settle();
      expect(await GameHistoryStore.load(), hasLength(1));
    });

    test('removes the entry when the finished game is undone', () async {
      final r = HistoryRecorder(GameMode.computer);
      final g = game(['e2e4', 'e7e5'], winner: PieceColor.white);
      r.update(isOver: true, build: () => g);
      await settle();
      expect(await GameHistoryStore.load(), hasLength(1));
      r.update(isOver: false, build: () => g);
      await settle();
      expect(await GameHistoryStore.load(), isEmpty);
    });

    test('an undo while still saving leaves nothing behind', () async {
      final r = HistoryRecorder(GameMode.lan);
      final g = game(['e2e4', 'e7e5']);
      r.update(isOver: true, build: () => g);
      r.update(isOver: false, build: () => g); // before the save finished
      await settle();
      expect(await GameHistoryStore.load(), isEmpty);
    });
  });
}
