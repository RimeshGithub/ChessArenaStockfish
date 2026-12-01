import 'package:chess_arena/ai/ai_engine.dart';
import 'package:chess_arena/ai/minimax_engine.dart';
import 'package:chess_arena/ai/position_analysis.dart';
import 'package:chess_arena/ai/stockfish_engine.dart';
import 'package:chess_arena/ai/uci/uci_transport.dart';
import 'package:chess_arena/analysis/analysis_models.dart';
import 'package:chess_arena/chess/dartchess_bridge.dart';
import 'package:chess_arena/chess/initial_board.dart';
import 'package:chess_arena/chess/models.dart';
import 'package:chess_arena/chess/move_validation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'uci_test_utils.dart';

Position sq(String s) => parseSquare(s)!;

Board place(Map<String, ChessPiece> pieces) {
  final b = createEmptyBoard();
  pieces.forEach((s, p) {
    final pos = sq(s);
    b[pos.row][pos.col] = p;
  });
  return b;
}

const wK = ChessPiece(PieceType.king, PieceColor.white);
const bK = ChessPiece(PieceType.king, PieceColor.black);
const wP = ChessPiece(PieceType.pawn, PieceColor.white);
const wQ = ChessPiece(PieceType.queen, PieceColor.white);

AiRequest request(
  Board board, {
  PieceColor side = PieceColor.white,
  AiDifficulty difficulty = AiDifficulty.level8,
  Map<String, int> counts = const {},
  int clock = 0,
}) =>
    AiRequest(
      board: board,
      sideToMove: side,
      difficulty: difficulty,
      positionCounts: counts,
      halfmoveClock: clock,
      seed: 1,
    );

StockfishEngine engineFor(FakeUci fake, {ChessAiEngine? fallback}) =>
    StockfishEngine(
      transportFactory: () async => fake,
      fallback: fallback ?? const MinimaxEngine(),
    );

String name(AiMove m) => '${squareName(m.from)}${squareName(m.to)}';

void main() {
  group('move notation', () {
    test('squares map between ChessArena rows and UCI ranks', () {
      expect(squareName(const Position(7, 0)), equals('a1'));
      expect(squareName(const Position(0, 7)), equals('h8'));
      expect(squareName(const Position(6, 4)), equals('e2'));
      expect(parseSquare('e2'), equals(const Position(6, 4)));
      expect(parseSquare('h8'), equals(const Position(0, 7)));
    });

    test('every square round-trips', () {
      for (var r = 0; r < 8; r++) {
        for (var c = 0; c < 8; c++) {
          final p = Position(r, c);
          expect(parseSquare(squareName(p)), equals(p));
        }
      }
    });

    test('rejects malformed squares and moves', () {
      expect(parseSquare('i1'), isNull);
      expect(parseSquare('a9'), isNull);
      expect(parseSquare('a'), isNull);
      expect(parseUciMove('e2'), isNull);
      expect(parseUciMove('(none)'), isNull);
    });

    test('promotion suffix is dropped when parsing', () {
      expect(parseUciMove('e7e8q'), equals((sq('e7'), sq('e8'))));
      expect(parseUciMove('e2e4'), equals((sq('e2'), sq('e4'))));
    });

    test('uciMove adds a promotion letter only for promotions', () {
      final board = place({'e7': wP, 'e1': wK, 'g3': bK});
      expect(uciMove(board, sq('e7'), sq('e8')), equals('e7e8q'));
      expect(uciMove(board, sq('e7'), sq('e8'), promotion: PieceType.knight),
          equals('e7e8n'));
      expect(uciMove(board, sq('e1'), sq('e2')), equals('e1e2'));
    });

    test('castling is the two-square king move, as UCI expects', () {
      final board = place({
        'e1': wK,
        'h1': const ChessPiece(PieceType.rook, PieceColor.white),
        'e8': bK,
      });
      final moves = legalMovePairs(board, PieceColor.white);
      expect(moves.contains((sq('e1'), sq('g1'))), isTrue);
    });
  });

  group('stockfishFen', () {
    test('carries the halfmove clock, castling, and no en passant', () {
      final start = createInitialBoard();
      expect(
        stockfishFen(start, PieceColor.white),
        equals('rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1'),
      );
      expect(
        stockfishFen(start, PieceColor.black, halfmoveClock: 37),
        equals('rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR b KQkq - 37 1'),
      );
    });
  });

  group('isStockfishSafe', () {
    test('accepts the standard position and sparse endgames', () {
      expect(isStockfishSafe(createInitialBoard()), isTrue);
      expect(isStockfishSafe(place({'e1': wK, 'e8': bK})), isTrue);
    });

    test('rejects more than 32 pieces', () {
      final b = createEmptyBoard();
      for (var r = 0; r < 8; r++) {
        for (var c = 0; c < 8; c++) {
          b[r][c] = wQ;
        }
      }
      b[0][0] = bK;
      b[7][7] = wK;
      expect(isStockfishSafe(b), isFalse);
    });

    test('rejects a missing king, two kings, and back-rank pawns', () {
      expect(isStockfishSafe(place({'e1': wK})), isFalse);
      expect(isStockfishSafe(place({'e1': wK, 'a1': wK, 'e8': bK})), isFalse);
      expect(isStockfishSafe(place({'e1': wK, 'e8': bK, 'a1': wP})), isFalse);
    });
  });

  group('StockfishProfile', () {
    test('levels 3-9 use the strength limiter, Level 10 does not', () {
      for (final d in [
        AiDifficulty.level3,
        AiDifficulty.level4,
        AiDifficulty.level5,
        AiDifficulty.level6,
        AiDifficulty.level7,
        AiDifficulty.level8,
        AiDifficulty.level9,
      ]) {
        final o = StockfishProfile.of(d).options;
        expect(o['UCI_LimitStrength'], equals('true'));
        expect(int.parse(o['UCI_Elo']!) >= 1320, isTrue); // Stockfish's floor
      }
      expect(StockfishProfile.of(AiDifficulty.level10).options['UCI_LimitStrength'],
          equals('false'));
      expect(StockfishProfile.of(AiDifficulty.level1).options['Skill Level'],
          equals('0'));
    });

    test('levels get stronger: Elo and thinking time never decrease', () {
      final levels = [
        AiDifficulty.level3,
        AiDifficulty.level4,
        AiDifficulty.level5,
        AiDifficulty.level6,
        AiDifficulty.level7,
        AiDifficulty.level8,
        AiDifficulty.level9,
      ].map(StockfishProfile.of).toList();
      for (var i = 1; i < levels.length; i++) {
        expect(
            int.parse(levels[i].options['UCI_Elo']!) >
                int.parse(levels[i - 1].options['UCI_Elo']!),
            isTrue);
        expect(levels[i].movetimeMs >= levels[i - 1].movetimeMs, isTrue);
      }
    });

    test('every level fits inside AiService\'s own time cap', () {
      for (final d in AiDifficulty.values) {
        final p = StockfishProfile.of(d);
        expect(p.movetimeMs < d.maxThinkMs, isTrue);
      }
    });

    test('every level sets the same option names (nothing goes stale)', () {
      final names = {
        for (final d in AiDifficulty.values)
          ...StockfishProfile.of(d).options.keys,
        ...StockfishProfile.fullStrengthOptions.keys,
      };
      for (final d in AiDifficulty.values) {
        expect(StockfishProfile.of(d).options.keys.toSet().containsAll(
            StockfishProfile.fullStrengthOptions.keys), isTrue);
      }
      expect(names.contains('UCI_Elo'), isTrue);
    });

    test('review budgets grow with the level', () {
      expect(AnalysisLevel.quick.stockfishNodes <
          AnalysisLevel.standard.stockfishNodes, isTrue);
      expect(AnalysisLevel.standard.stockfishNodes <
          AnalysisLevel.deep.stockfishNodes, isTrue);
    });
  });

  group('StockfishEngine.chooseMove', () {
    final start = createInitialBoard();

    test('plays the engine\'s move, with its score and depth', () async {
      final fake = FakeUci(
          responder: (go, fen) => [infoLine(1, 'e2e4', cp: 35), 'bestmove e2e4']);
      final m = (await engineFor(fake).chooseMove(request(start)))!;
      expect(name(m), equals('e2e4'));
      expect(m.score, equals(35));
      expect(m.depth, equals(12));
      expect(fake.goCommands.single, equals('go movetime 1000'));
      expect(fake.sent.contains('setoption name UCI_Elo value 2300'), isTrue);
    });

    test('sends the real FEN, including the fifty-move counter', () async {
      final fake = FakeUci(
          responder: (go, fen) => [infoLine(1, 'e2e4', cp: 0), 'bestmove e2e4']);
      await engineFor(fake).chooseMove(request(start, clock: 12));
      expect(fake.sent.any((c) => c.endsWith(' KQkq - 12 1')), isTrue);
    });

    test('an illegal bestmove is retried with only legal moves allowed', () async {
      var n = 0;
      final fake = FakeUci(responder: (go, fen) {
        n++;
        return n == 1
            ? [infoLine(1, 'e2e5', cp: 0), 'bestmove e2e5'] // not legal
            : [infoLine(1, 'd2d4', cp: 0), 'bestmove d2d4'];
      });
      final m = (await engineFor(fake).chooseMove(request(start)))!;
      expect(name(m), equals('d2d4'));
      expect(fake.goCommands.last.contains('searchmoves'), isTrue);
    });

    test('a promotion comes back as a plain from-to move', () async {
      final board = place({'e7': wP, 'e1': wK, 'g3': bK});
      final fake = FakeUci(
          responder: (go, fen) => [infoLine(1, 'e7e8q', cp: 900), 'bestmove e7e8q']);
      final m = (await engineFor(fake).chooseMove(request(board)))!;
      expect(name(m), equals('e7e8'));
    });

    test('a repeating move is replaced when the engine is not worse off', () async {
      final next = applyMove(start, sq('e2'), sq('e4'), promotion: PieceType.queen);
      final key = boardToFen(next, PieceColor.black);
      final fake = FakeUci(responder: (go, fen) => go.contains('searchmoves')
          ? [infoLine(1, 'd2d4', cp: 20), 'bestmove d2d4']
          : [infoLine(1, 'e2e4', cp: 30), 'bestmove e2e4']);
      final m = (await engineFor(fake)
          .chooseMove(request(start, counts: {key: 2})))!;
      expect(name(m), equals('d2d4'));
      final restricted = fake.goCommands.last;
      expect(restricted.contains('searchmoves'), isTrue);
      expect(restricted.contains('e2e4'), isFalse);
    });

    test('...but the draw is taken when the engine is clearly worse', () async {
      final next = applyMove(start, sq('e2'), sq('e4'), promotion: PieceType.queen);
      final key = boardToFen(next, PieceColor.black);
      final fake = FakeUci(
          responder: (go, fen) => [infoLine(1, 'e2e4', cp: -400), 'bestmove e2e4']);
      final m = (await engineFor(fake)
          .chooseMove(request(start, counts: {key: 2})))!;
      expect(name(m), equals('e2e4'));
      expect(fake.goCommands.length, equals(1));
    });

    test('a position with one legal move is answered without searching', () async {
      // White Ka1 is shut out of b1 and b2 by the rook on b8: only Ka2 is legal.
      final board = place({
        'a1': wK,
        'h8': bK,
        'b8': const ChessPiece(PieceType.rook, PieceColor.black),
      });
      final legal = legalMovePairs(board, PieceColor.white);
      expect(legal.length, equals(1));
      final fake = FakeUci(responder: (go, fen) => ['bestmove a1b1']);
      final m = await engineFor(fake).chooseMove(request(board));
      expect(name(m!), equals('a1a2'));
      expect(fake.goCommands, isEmpty);
    });

    test('no legal move gives null', () async {
      // White Kh1 is checkmated by Qg2 supported by Kg3.
      final board = place({
        'h1': wK,
        'g2': const ChessPiece(PieceType.queen, PieceColor.black),
        'g3': bK,
      });
      expect(legalMovePairs(board, PieceColor.white), isEmpty);
      final fake = FakeUci(responder: (go, fen) => ['bestmove (none)']);
      expect(await engineFor(fake).chooseMove(request(board)), isNull);
    });

    test('Stockfish unavailable: the built-in engine plays instead', () async {
      final e = StockfishEngine(
        transportFactory: () async => throw const UciException('no engine'),
      );
      final m = await e.chooseMove(request(start, difficulty: AiDifficulty.level3));
      expect(m, isNotNull);
      expect(e.isUnavailable, isTrue);
      expect(e.name.contains('unavailable'), isTrue);
    });

    test('a crowded custom board never reaches Stockfish', () async {
      final b = createEmptyBoard();
      for (var r = 0; r < 8; r++) {
        for (var c = 0; c < 8; c++) {
          b[r][c] = const ChessPiece(PieceType.rook, PieceColor.white);
        }
      }
      b[0][0] = bK;
      b[7][7] = wK;
      final fake = FakeUci(responder: (go, fen) => ['bestmove a1a2']);
      final e = engineFor(fake);
      await e.chooseMove(request(b, difficulty: AiDifficulty.level3));
      expect(fake.sent, isEmpty); // not even started
    });

    test('Level 1 sometimes plays a random legal move without asking', () async {
      final fake = FakeUci(
          responder: (go, fen) => [infoLine(1, 'e2e4', cp: 0), 'bestmove e2e4']);
      final e = engineFor(fake);
      var asked = 0;
      var skipped = 0;
      for (var seed = 0; seed < 40; seed++) {
        final before = fake.goCommands.length;
        final m = await e.chooseMove(AiRequest(
          board: start,
          sideToMove: PieceColor.white,
          difficulty: AiDifficulty.level1,
          seed: seed,
        ));
        expect(m, isNotNull);
        fake.goCommands.length > before ? asked++ : skipped++;
      }
      expect(skipped > 0 && asked > 0, isTrue);
    });
  });

  group('StockfishEngine.analyzePosition', () {
    final start = createInitialBoard();

    AnalysisRequest req({String? from, String? to}) => AnalysisRequest(
          board: start,
          sideToMove: PieceColor.white,
          playedFrom: from == null ? null : sq(from),
          playedTo: to == null ? null : sq(to),
        );

    test('best, second best, and a played move found in the top two', () async {
      final fake = FakeUci(responder: (go, fen) => [
            infoLine(1, 'd2d4', cp: 30),
            infoLine(2, 'e2e4', cp: 20),
            'bestmove d2d4',
          ]);
      final r = await engineFor(fake)
          .analyzePosition(req(from: 'e2', to: 'e4'), nodes: 5000);
      expect(r.legalMoves, equals(20));
      expect(r.bestScore, equals(30));
      expect(r.bestFrom, equals(sq('d2')));
      expect(r.bestTo, equals(sq('d4')));
      expect(r.secondScore, equals(20));
      expect(r.playedScore, equals(20)); // read from line 2, no extra search
      expect(fake.goCommands.length, equals(1));
      expect(fake.goCommands.single, equals('go nodes 5000'));
      expect(fake.sent.contains('setoption name MultiPV value 2'), isTrue);
      expect(fake.sent.contains('ucinewgame'), isTrue);
    });

    test('a played move outside the top two gets its own search', () async {
      final fake = FakeUci(responder: (go, fen) => go.contains('searchmoves g1h3')
          ? [infoLine(1, 'g1h3', cp: -45), 'bestmove g1h3']
          : [
              infoLine(1, 'd2d4', cp: 30),
              infoLine(2, 'e2e4', cp: 20),
              'bestmove d2d4',
            ]);
      final r = await engineFor(fake)
          .analyzePosition(req(from: 'g1', to: 'h3'), nodes: 5000);
      expect(r.playedScore, equals(-45));
      expect(fake.goCommands.length, equals(2));
      expect(fake.goCommands.last, equals('go nodes 5000 searchmoves g1h3'));
    });

    test('without a played move there is nothing extra to search', () async {
      final fake = FakeUci(responder: (go, fen) => [
            infoLine(1, 'd2d4', cp: 30),
            infoLine(2, 'e2e4', cp: 20),
            'bestmove d2d4',
          ]);
      final r = await engineFor(fake).analyzePosition(req(), nodes: 100);
      expect(r.playedScore, isNull);
      expect(fake.goCommands.length, equals(1));
    });

    test('mate scores are converted to the app convention', () async {
      final fake = FakeUci(responder: (go, fen) => [
            infoLine(1, 'd2d4', mate: 3),
            infoLine(2, 'e2e4', cp: 100),
            'bestmove d2d4',
          ]);
      final r = await engineFor(fake).analyzePosition(req(), nodes: 100);
      expect(isMateScore(r.bestScore), isTrue);
      expect(mateMoves(r.bestScore), equals(3));
    });

    test('a position with no legal moves is not sent to the engine', () async {
      // Black Ka8 is stalemated: Qb6 covers a7 and b7, the c7 pawn covers b8.
      final board = place({'a8': bK, 'h1': wK, 'b6': wQ, 'c7': wP});
      expect(legalMovePairs(board, PieceColor.black), isEmpty);
      final fake = FakeUci(responder: (go, fen) => ['bestmove (none)']);
      final r = await engineFor(fake).analyzePosition(
          AnalysisRequest(board: board, sideToMove: PieceColor.black),
          nodes: 100);
      expect(r.legalMoves, equals(0));
      expect(r.bestScore, equals(0)); // stalemate, not mate
      expect(fake.goCommands, isEmpty);
    });

    test('carries the material facts the classifier needs', () async {
      final fake = FakeUci(responder: (go, fen) => [
            infoLine(1, 'd2d4', cp: 30),
            infoLine(2, 'e2e4', cp: 20),
            'bestmove d2d4',
          ]);
      final r = await engineFor(fake)
          .analyzePosition(req(from: 'e2', to: 'e4'), nodes: 100);
      final facts = MinimaxEngine.materialFacts(req(from: 'e2', to: 'e4'));
      expect(r.materialLead, equals(facts.lead));
      expect(r.materialSwing, equals(facts.swing));
      expect(r.materialLead, equals(0)); // equal material at the start
    });

    test('throws (so the caller can fall back) when Stockfish is unavailable',
        () async {
      final e = StockfishEngine(
        transportFactory: () async => throw const UciException('no engine'),
      );
      await expectLater(
          e.analyzePosition(req(), nodes: 100), throwsA(isA<UciException>()));
    });
  });
}
