import 'package:chess_arena/ai/minimax_engine.dart';
import 'package:chess_arena/ai/position_analysis.dart';
import 'package:chess_arena/analysis/analysis_models.dart';
import 'package:chess_arena/analysis/game_analyzer.dart';
import 'package:chess_arena/analysis/move_class.dart';
import 'package:chess_arena/analysis/move_classifier.dart';
import 'package:chess_arena/analysis/san.dart';
import 'package:chess_arena/analysis/win_chance.dart';
import 'package:chess_arena/chess/initial_board.dart';
import 'package:chess_arena/chess/models.dart';
import 'package:chess_arena/chess/notation.dart';
import 'package:chess_arena/offline/offline_game.dart';
import 'package:flutter_test/flutter_test.dart';

/// Board from a FEN piece-placement string ("6k1/r4ppp/8/..."), White on top
/// of the string's last ranks as usual.
Board fen(String placement) {
  const types = {
    'p': PieceType.pawn,
    'r': PieceType.rook,
    'n': PieceType.knight,
    'b': PieceType.bishop,
    'q': PieceType.queen,
    'k': PieceType.king,
  };
  return [
    for (final rank in placement.split('/'))
      [
        for (final ch in rank.split(''))
          ...(int.tryParse(ch) != null
              ? List<ChessPiece?>.filled(int.parse(ch), null)
              : [
                  ChessPiece(
                    types[ch.toLowerCase()]!,
                    ch == ch.toUpperCase()
                        ? PieceColor.white
                        : PieceColor.black,
                  ),
                ]),
      ],
  ];
}

Position sq(String s) => algebraicToPosition(s);

AnalyzableGame custom(String placement, List<String> moves) => AnalyzableGame(
  startBoard: fen(placement),
  moves: [
    for (final m in moves)
      GameMove(sq(m.substring(0, 2)), sq(m.substring(2, 4))),
  ],
);

AnalyzableGame standard(List<String> moves) {
  final g = OfflineGame();
  for (final m in moves) {
    expect(
      g.tryMove(sq(m.substring(0, 2)), sq(m.substring(2, 4))),
      isTrue,
      reason: 'illegal test move $m',
    );
  }
  return AnalyzableGame(
    startBoard: g.startBoard,
    moves: [
      for (final m in g.moves) GameMove(m.from, m.to, promotion: m.promotion),
    ],
  );
}

MoveFacts facts({
  double winBefore = 0.5,
  double winAfter = 0.5,
  bool playedBest = false,
  int legalMoves = 30,
  double? secondWin,
  bool bestIsMate = false,
  bool playedIsMate = false,
  int materialSwing = 0,
  int materialLead = 0,
  bool isCapture = false,
  bool isRecapture = false,
  double statusQuoWin = 0.5,
  bool givesCheckmate = false,
}) => MoveFacts(
  winBefore: winBefore,
  winAfter: winAfter,
  playedBest: playedBest,
  legalMoves: legalMoves,
  secondWin: secondWin,
  bestIsMate: bestIsMate,
  playedIsMate: playedIsMate,
  materialSwing: materialSwing,
  materialLead: materialLead,
  isCapture: isCapture,
  isRecapture: isRecapture,
  statusQuoWin: statusQuoWin,
  givesCheckmate: givesCheckmate,
);

void main() {
  group('win chance and accuracy', () {
    test('level game is 50%, and the curve is symmetric and increasing', () {
      expect(winChance(0), closeTo(0.5, 1e-9));
      expect(winChance(100) + winChance(-100), closeTo(1.0, 1e-9));
      expect(winChance(300), greaterThan(winChance(100)));
    });

    test('mates are certain', () {
      expect(scoreToWinChance(kMateScore - 3), 1.0);
      expect(scoreToWinChance(-kMateScore + 4), 0.0);
      expect(mateMoves(kMateScore - 3), 2);
      expect(mateMoves(-kMateScore + 2), -1);
      expect(mateMoves(250), isNull);
    });

    test('move accuracy falls as more win chance is given away', () {
      expect(moveAccuracy(0.5, 0.5), 100);
      expect(moveAccuracy(0.5, 0.55), 100);
      final small = moveAccuracy(0.5, 0.45);
      final big = moveAccuracy(0.5, 0.2);
      expect(small, lessThan(100));
      expect(big, lessThan(small));
      expect(big, greaterThanOrEqualTo(0));
    });

    test('one weight per move; game accuracy stays within 0..100', () {
      final series = <double>[50, 52, 48, 70, 30, 55, 50];
      final w = volatilityWeights(series);
      expect(w.length, series.length - 1);
      final acc = gameAccuracy([100.0, 90.0, 40.0], [1.0, 2.0, 3.0])!;
      expect(acc, inInclusiveRange(0, 100));
      expect(gameAccuracy([], []), isNull);
    });
  });

  group('Eval text', () {
    test('formats centipawns and mates from White\'s point of view', () {
      expect(Eval.fromScore(40, PieceColor.white).text, '+0.4');
      expect(Eval.fromScore(40, PieceColor.black).text, '-0.4');
      expect(Eval.fromScore(0, PieceColor.white).text, '0.0');
      expect(Eval.fromScore(kMateScore - 3, PieceColor.white).text, 'M2');
      expect(Eval.fromScore(kMateScore - 3, PieceColor.black).text, '-M2');
      expect(const Eval.checkmate(PieceColor.black).text, '0-1');
    });
  });

  group('SAN', () {
    test('pawn, knight, capture, castling, mate', () {
      final start = createInitialBoard();
      expect(moveToSan(start, sq('e2'), sq('e4')), 'e4');
      expect(moveToSan(start, sq('g1'), sq('f3')), 'Nf3');

      final g = standard('e2e4 e7e5 g1f3 b8c6 f1c4 g8f6'.split(' '));
      final b = replayBoards(g).last;
      expect(moveToSan(b, sq('e1'), sq('g1')), 'O-O');
      expect(moveToSan(b, sq('f3'), sq('e5')), 'Nxe5');

      final mate = standard('f2f3 e7e5 g2g4 d8h4'.split(' '));
      expect(moveToSan(replayBoards(mate)[3], sq('d8'), sq('h4')), 'Qh4#');
    });

    test('disambiguates identical pieces and writes promotions', () {
      final b = fen('4k3/8/8/8/8/8/8/1N1K1N2');
      // Both knights can go to d2 (b1 and f1).
      expect(moveToSan(b, sq('b1'), sq('d2')), 'Nbd2');
      final p = fen('8/P7/8/8/8/8/8/k6K');
      expect(
        moveToSan(p, sq('a7'), sq('a8'), promotion: PieceType.knight),
        'a8=N',
      );
    });
  });

  group('classifier', () {
    test('a forced move is simply best', () {
      expect(classifyMove(facts(legalMoves: 1, winAfter: 0.1)), MoveClass.best);
    });

    test('loss bands follow the expected-points thresholds', () {
      MoveClass c(double loss) =>
          classifyMove(facts(winBefore: 0.5, winAfter: 0.5 - loss));
      expect(c(0.0), MoveClass.best); // as good as the best move
      expect(c(0.01), MoveClass.excellent);
      expect(c(0.03), MoveClass.good);
      expect(c(0.07), MoveClass.inaccuracy);
      expect(c(0.15), MoveClass.mistake);
      expect(c(0.30), MoveClass.blunder);
      expect(
        classifyMove(facts(playedBest: true, winBefore: 0.5, winAfter: 0.5)),
        MoveClass.best,
      );
    });

    test('brilliant needs a sound sacrifice nobody forced', () {
      final sac = facts(
        playedBest: true,
        winBefore: 0.9,
        winAfter: 0.9,
        materialSwing: -320,
      );
      expect(classifyMove(sac), MoveClass.brilliant);
      // Pawn sacrifices don't count.
      expect(
        classifyMove(facts(playedBest: true, materialSwing: -100)),
        MoveClass.best,
      );
      // Already winning anyway: no brilliancy.
      expect(
        classifyMove(
          facts(
            playedBest: true,
            winBefore: 0.97,
            winAfter: 0.97,
            materialSwing: -320,
            statusQuoWin: 0.95,
          ),
        ),
        isNot(MoveClass.brilliant),
      );
      // A sacrifice that leaves you losing is not brilliant.
      expect(
        classifyMove(facts(winBefore: 0.3, winAfter: 0.3, materialSwing: -320)),
        isNot(MoveClass.brilliant),
      );
    });

    test('great is the only move that holds the position', () {
      expect(
        classifyMove(
          facts(
            playedBest: true,
            winBefore: 0.5,
            winAfter: 0.5,
            secondWin: 0.2,
          ),
        ),
        MoveClass.great,
      );
      // Runner-up nearly as good: just best.
      expect(
        classifyMove(
          facts(
            playedBest: true,
            winBefore: 0.5,
            winAfter: 0.5,
            secondWin: 0.45,
          ),
        ),
        MoveClass.best,
      );
      // Recaptures and mating blows are not "great".
      expect(
        classifyMove(
          facts(
            playedBest: true,
            winBefore: 0.5,
            winAfter: 0.5,
            secondWin: 0.1,
            isRecapture: true,
          ),
        ),
        MoveClass.best,
      );
      expect(
        classifyMove(
          facts(
            playedBest: true,
            winBefore: 1,
            winAfter: 1,
            secondWin: 0.5,
            givesCheckmate: true,
          ),
        ),
        MoveClass.best,
      );
    });

    test('miss lets a win slip; blunder throws the game away', () {
      expect(
        classifyMove(facts(winBefore: 0.95, winAfter: 0.60)),
        MoveClass.miss,
      );
      expect(
        classifyMove(facts(winBefore: 0.95, winAfter: 0.20)),
        MoveClass.blunder,
      );
      // The same loss from an equal position is a mistake, not a miss.
      expect(
        classifyMove(facts(winBefore: 0.5, winAfter: 0.35)),
        MoveClass.mistake,
      );
      // Missing a forced mate is a miss even if still clearly better.
      expect(
        classifyMove(facts(winBefore: 1, winAfter: 0.92, bestIsMate: true)),
        MoveClass.miss,
      );
    });
  });

  group('engine analysis', () {
    test('finds mate in one and scores the played move at the same depth', () {
      final r = MinimaxEngine.analyzePosition(
        AnalysisRequest(
          board: fen('6k1/r4ppp/8/8/8/8/P4PPP/4R1K1'),
          sideToMove: PieceColor.white,
          maxDepth: 4,
          playedFrom: sq('a2'),
          playedTo: sq('a3'),
        ),
      );
      expect(r.bestFrom, sq('e1'));
      expect(r.bestTo, sq('e8'));
      expect(mateMoves(r.bestScore), 1);
      expect(r.playedScore, isNotNull);
      expect(r.playedScore!, lessThan(r.bestScore));
      expect(r.secondScore, isNotNull);
    });

    test('is deterministic and reports no moves when the game is over', () {
      AnalysisRequest req() => AnalysisRequest(
        board: createInitialBoard(),
        sideToMove: PieceColor.white,
        maxDepth: 5,
      );
      final a = MinimaxEngine.analyzePosition(req());
      final b = MinimaxEngine.analyzePosition(req());
      expect(a.bestScore, b.bestScore);
      expect(a.bestFrom, b.bestFrom);
      expect(a.nodes, b.nodes);

      final mated = MinimaxEngine.analyzePosition(
        AnalysisRequest(
          board: fen('R5k1/5ppp/8/8/8/8/8/6K1'),
          sideToMove: PieceColor.black,
        ),
      );
      expect(mated.legalMoves, 0);
      expect(mateMoves(mated.bestScore), isNotNull);
    });
  });

  group('whole-game analysis', () {
    test('a missed back-rank mate is a Miss and names the mate', () {
      final a = analyzeGameSync(
        custom('6k1/r4ppp/8/8/8/8/P4PPP/4R1K1', ['a2a3']),
        level: AnalysisLevel.quick,
      );
      final m = a.moves.single;
      expect(m.cls, MoveClass.miss);
      expect(m.bestSan, 'Re8#');
      expect(m.missedText, contains('mate'));
      expect(a.missedOpportunities, hasLength(1));
    });

    test('a smothered-mate queen sacrifice is Brilliant', () {
      final a = analyzeGameSync(
        custom('3q1r1k/pp4pp/7N/8/8/1Q6/5PPP/6K1', ['b3g8', 'f8g8', 'h6f7']),
        level: AnalysisLevel.standard,
      );
      expect(a.moves[0].san, 'Qg8+');
      expect(a.moves[0].cls, MoveClass.brilliant);
      expect(a.moves[0].isSacrifice, isTrue);
      expect(a.moves[2].isCheckmate, isTrue);
      expect(a.moves[2].evalAfter.text, '1-0');
    });

    test('hanging the queen is a blunder; taking a free queen is best', () {
      final bad = analyzeGameSync(
        custom('4k3/8/2p5/3p4/8/8/3Q4/4K3', ['d2d5']),
        level: AnalysisLevel.quick,
      );
      expect(bad.moves.single.cls, MoveClass.blunder);
      final good = analyzeGameSync(
        custom('4k3/8/8/3q4/8/8/3Q4/4K3', ['d2d5']),
        level: AnalysisLevel.quick,
      );
      expect(good.moves.single.cls, MoveClass.best);
    });

    test('the player who blunders gets the lower accuracy', () {
      final a = analyzeGameSync(
        standard('e2e4 e7e5 d1h5 b8c6 f1c4 g8f6 h5f7'.split(' ')),
        level: AnalysisLevel.quick,
      );
      expect(a.moves[5].cls, MoveClass.blunder); // ...Nf6?? allows Qxf7#
      expect(a.whiteAccuracy!, greaterThan(a.blackAccuracy!));
      expect(a.countsOf(PieceColor.black)[MoveClass.blunder], 1);
      expect(a.evals.length, a.moves.length + 1);
      expect(a.boards.length, a.moves.length + 1);
    });

    test('the background job agrees with the synchronous analysis', () async {
      final game = standard('e2e4 e7e5 g1f3 b8c6 f1b5 a7a6'.split(' '));
      final sync = analyzeGameSync(game, level: AnalysisLevel.quick);
      final job = GameAnalysisJob.start(
        game,
        level: AnalysisLevel.quick,
        workers: 2,
      );
      final seen = <double>[];
      job.progress.listen(seen.add);
      final async = await job.result;
      expect(seen, isNotEmpty);
      expect(seen.last, 1.0);
      for (var i = 0; i < sync.moves.length; i++) {
        expect(async.moves[i].cls, sync.moves[i].cls);
        expect(async.moves[i].winAfter, sync.moves[i].winAfter);
        expect(async.moves[i].san, sync.moves[i].san);
      }
      expect(async.whiteAccuracy, sync.whiteAccuracy);
    });

    test('cancelling fails the job with AnalysisCancelled', () async {
      final game = standard('e2e4 e7e5 g1f3 b8c6'.split(' '));
      final job = GameAnalysisJob.start(game, level: AnalysisLevel.deep);
      job.cancel();
      await expectLater(job.result, throwsA(isA<AnalysisCancelled>()));
    });

    test(
      'an empty game analyses to nothing; an illegal one is rejected',
      () async {
        final empty = await GameAnalysisJob.start(standard([])).result;
        expect(empty.moves, isEmpty);
        expect(empty.whiteAccuracy, isNull);

        final bogus = AnalyzableGame(
          startBoard: createInitialBoard(),
          moves: [GameMove(sq('e2'), sq('e5'))],
        );
        expect(() => replayBoards(bogus), throwsFormatException);
      },
    );
  });
}
