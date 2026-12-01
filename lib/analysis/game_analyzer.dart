import 'dart:async';
import 'dart:io' show Platform;
import 'dart:isolate';
import 'dart:math' as math;

import '../ai/minimax_engine.dart';
import '../ai/position_analysis.dart';
import '../ai/stockfish_engine.dart';
import '../chess/models.dart';
import '../chess/move_validation.dart';
import 'analysis_models.dart';
import 'move_class.dart';
import 'move_classifier.dart';
import 'san.dart';
import 'win_chance.dart';

// =========================================================================
// Replaying the game
// =========================================================================

/// The position after 0, 1, 2 … moves of [game]. Throws a [FormatException]
/// if a recorded move is not legal, so a corrupt game fails loudly instead of
/// producing nonsense.
List<Board> replayBoards(AnalyzableGame game) {
  final boards = <Board>[copyBoard(game.startBoard)];
  for (var i = 0; i < game.moves.length; i++) {
    final m = game.moves[i];
    final board = boards.last;
    final side = game.sideAt(i);
    final piece = board[m.from.row][m.from.col];
    if (piece == null ||
        piece.color != side ||
        !getLegalMoves(board, m.from, side).contains(m.to)) {
      throw FormatException('Move ${i + 1} of the game is not legal.');
    }
    boards.add(
      applyMove(board, m.from, m.to, promotion: m.promotion ?? PieceType.queen),
    );
  }
  return boards;
}

/// The engine requests for every move of [game] (one per position *before* a
/// move, carrying the move that was played there).
List<AnalysisRequest> _requestsFor(
  AnalyzableGame game,
  List<Board> boards,
  AnalysisLevel level,
) {
  return [
    for (var i = 0; i < game.moves.length; i++)
      AnalysisRequest(
        board: boards[i],
        sideToMove: game.sideAt(i),
        maxDepth: level.depth,
        maxNodes: level.maxNodes,
        playedFrom: game.moves[i].from,
        playedTo: game.moves[i].to,
        playedPromotion: game.moves[i].promotion,
      ),
  ];
}

// =========================================================================
// Turning engine results into a review
// =========================================================================

/// Builds the finished review from the engine's verdict on every position.
/// Pure and quick (no searching): [roots] has one entry per move.
GameAnalysis buildGameAnalysis(
  AnalyzableGame game,
  List<Board> boards,
  List<RootAnalysis> roots,
  AnalysisLevel level,
) {
  final n = game.moves.length;
  assert(roots.length == n && boards.length == n + 1);

  final moves = <MoveAnalysis>[];
  final evals = <Eval>[];
  Position? lastCaptureSquare; // where the previous move captured, if it did
  var statusQuo = 0.5; // the mover's chances before the opponent's last move

  for (var i = 0; i < n; i++) {
    final r = roots[i];
    final gm = game.moves[i];
    final board = boards[i];
    final mover = game.sideAt(i);
    final piece = board[gm.from.row][gm.from.col]!;
    final captured = board[gm.to.row][gm.to.col]?.type;

    // Played score: searched at the same depth as the best move. (Falls back
    // to the next position's verdict if the move could not be found.)
    final playedScore =
        r.playedScore ?? (i + 1 < n ? -roots[i + 1].bestScore : r.bestScore);
    // The best move can never be worse than the one played.
    final bestScore = math.max(r.bestScore, playedScore);

    final winBefore = scoreToWinChance(bestScore);
    final winAfter = scoreToWinChance(playedScore);
    final second = r.secondScore;
    final secondWin = second == null ? null : scoreToWinChance(second);
    final playedBest = r.bestFrom == gm.from && r.bestTo == gm.to;

    final san = moveToSan(board, gm.from, gm.to, promotion: gm.promotion);
    final isMate = san.endsWith('#');
    final isCheck = isMate || san.endsWith('+');

    final facts = MoveFacts(
      winBefore: winBefore,
      winAfter: winAfter,
      playedBest: playedBest,
      legalMoves: r.legalMoves,
      secondWin: secondWin,
      bestIsMate: isMateScore(bestScore) && bestScore > 0,
      playedIsMate: isMateScore(playedScore) && playedScore > 0,
      materialSwing: r.materialSwing,
      materialLead: r.materialLead,
      isCapture: captured != null,
      isRecapture: captured != null && lastCaptureSquare == gm.to,
      statusQuoWin: statusQuo,
      givesCheckmate: isMate,
    );
    final cls = classifyMove(facts);

    String? bestSan;
    if (r.bestFrom != null && r.bestTo != null) {
      bestSan = playedBest ? san : moveToSan(board, r.bestFrom!, r.bestTo!);
    }

    final evalBefore = Eval.fromScore(bestScore, mover);
    final evalAfter = isMate
        ? Eval.checkmate(mover)
        : Eval.fromScore(playedScore, mover);
    if (i == 0) evals.add(evalBefore);
    evals.add(evalAfter);

    String? missed;
    if (!playedBest && bestSan != null) {
      missed = _missedText(
        cls: cls,
        board: board,
        bestScore: bestScore,
        bestSan: bestSan,
        bestTo: r.bestTo,
        evalBefore: evalBefore,
      );
    }

    moves.add(
      MoveAnalysis(
        ply: i,
        color: mover,
        from: gm.from,
        to: gm.to,
        piece: piece.type,
        captured: captured,
        promotion: gm.promotion,
        isCheck: isCheck,
        isCheckmate: isMate,
        san: san,
        cls: cls,
        winBefore: winBefore,
        winAfter: winAfter,
        cpLoss: math.max(0, scoreToCp(bestScore) - scoreToCp(playedScore)),
        accuracy: moveAccuracy(winBefore, winAfter),
        evalBefore: evalBefore,
        evalAfter: evalAfter,
        legalMoves: r.legalMoves,
        playedBest: playedBest,
        materialSwing: r.materialSwing,
        bestFrom: r.bestFrom,
        bestTo: r.bestTo,
        bestSan: bestSan,
        missedText: missed,
      ),
    );

    lastCaptureSquare = captured != null ? gm.to : null;
    statusQuo = 1 - winBefore; // the next mover's "before" is our best play
  }

  // ---- accuracy per player
  final percents = [for (final e in evals) e.whiteWin * 100];
  final weights = volatilityWeights(percents);

  double? accuracyFor(PieceColor c) {
    final acc = <double>[];
    final w = <double>[];
    for (final m in moves) {
      if (m.color != c) continue;
      acc.add(m.accuracy);
      w.add(weights[m.ply]);
    }
    return gameAccuracy(acc, w);
  }

  double? acplFor(PieceColor c) {
    final losses = [
      for (final m in moves)
        if (m.color == c) m.cpLoss,
    ];
    if (losses.isEmpty) return null;
    return losses.reduce((a, b) => a + b) / losses.length;
  }

  return GameAnalysis(
    game: game,
    level: level,
    moves: moves,
    boards: boards,
    evals: evals,
    whiteAccuracy: accuracyFor(PieceColor.white),
    blackAccuracy: accuracyFor(PieceColor.black),
    whiteAcpl: acplFor(PieceColor.white),
    blackAcpl: acplFor(PieceColor.black),
  );
}

/// Explains what a mistake / miss threw away, when there is something
/// concrete to say.
String? _missedText({
  required MoveClass cls,
  required Board board,
  required int bestScore,
  required String bestSan,
  required Position? bestTo,
  required Eval evalBefore,
}) {
  if (!cls.isError) return null;
  final mate = mateMoves(bestScore);
  if (mate != null && mate > 0) {
    return 'Missed a forced mate in $mate — $bestSan was best.';
  }
  if (cls != MoveClass.miss) return '$bestSan was best.';

  final target = bestTo == null ? null : board[bestTo.row][bestTo.col];
  if (target != null &&
      target.type != PieceType.pawn &&
      target.type != PieceType.king) {
    return 'Missed winning material: $bestSan captures the '
        '${target.type.name}.';
  }
  return 'Missed a winning chance — $bestSan was best '
      '(${evalBefore.text}).';
}

// =========================================================================
// Running the engine
// =========================================================================

/// Analyses [game] on the calling isolate, one position after another. Fine
/// for tests and short games; the app uses [GameAnalysisJob] so the screen
/// stays smooth.
GameAnalysis analyzeGameSync(
  AnalyzableGame game, {
  AnalysisLevel level = AnalysisLevel.standard,
}) {
  final boards = replayBoards(game);
  final roots = [
    for (final r in _requestsFor(game, boards, level))
      MinimaxEngine.analyzePosition(r),
  ];
  return buildGameAnalysis(game, boards, roots, level);
}

/// Thrown by [GameAnalysisJob.result] when the job was cancelled.
class AnalysisCancelled implements Exception {
  const AnalysisCancelled();
  @override
  String toString() => 'Analysis cancelled';
}

class _PlyJob {
  const _PlyJob(this.index, this.request);
  final int index;
  final AnalysisRequest request;
}

class _WorkerInit {
  const _WorkerInit(this.port, this.jobs);
  final SendPort port;
  final List<_PlyJob> jobs;
}

class _PlyResult {
  const _PlyResult(this.index, this.analysis);
  final int index;
  final RootAnalysis analysis;
}

/// Body of a worker isolate: analyses its share of the positions and sends
/// each result back as soon as it is ready.
void _analysisWorker(_WorkerInit init) {
  for (final job in init.jobs) {
    init.port.send(
      _PlyResult(job.index, MinimaxEngine.analyzePosition(job.request)),
    );
  }
}

/// A game analysis running in the background.
///
/// The positions are independent, so they are shared out between a few worker
/// isolates (one fewer than the CPU cores, at most four). Listen to
/// [progress] for a 0..1 value and await [result] for the finished review;
/// [cancel] stops everything.
class GameAnalysisJob {
  GameAnalysisJob._(this.game, this.level) {
    _completer.future.ignore(); // an unwatched cancel is not an error
  }

  final AnalyzableGame game;
  final AnalysisLevel level;

  final StreamController<double> _progress =
      StreamController<double>.broadcast();
  final Completer<GameAnalysis> _completer = Completer<GameAnalysis>();
  final List<Isolate> _isolates = [];
  ReceivePort? _port;
  bool _finished = false;
  double _lastProgress = 0;

  /// Starts analysing [game]. [workers] overrides the number of isolates.
  static GameAnalysisJob start(
    AnalyzableGame game, {
    AnalysisLevel level = AnalysisLevel.standard,
    int? workers,
  }) {
    final job = GameAnalysisJob._(game, level);
    unawaited(job._run(workers));
    return job;
  }

  /// Fraction done, 0..1 (broadcast; the latest value is [progressNow]).
  Stream<double> get progress => _progress.stream;
  double get progressNow => _lastProgress;

  Future<GameAnalysis> get result => _completer.future;

  bool get isFinished => _finished;

  void cancel() {
    if (_finished) return;
    _fail(const AnalysisCancelled());
  }

  static int _defaultWorkers() {
    final cores = Platform.numberOfProcessors;
    return math.max(1, math.min(4, cores - 1));
  }

  Future<void> _run(int? requested) async {
    try {
      final boards = replayBoards(game);
      final requests = _requestsFor(game, boards, level);
      final n = requests.length;
      if (n == 0) {
        _finish(buildGameAnalysis(game, boards, const [], level));
        return;
      }

      // Stockfish first, when it is available and every position is one it
      // can handle; otherwise (or if it fails part-way) the built-in engine
      // reviews the game on background isolates, exactly as before.
      final stockfish = StockfishEngine.shared;
      if (stockfish != null && boards.every(isStockfishSafe)) {
        if (await _runStockfish(stockfish, boards, requests)) return;
        if (_finished) return;
      }

      final count = math.max(1, math.min(n, requested ?? _defaultWorkers()));
      final results = List<RootAnalysis?>.filled(n, null);
      var done = 0;
      var exited = 0;
      final allDone = Completer<void>();

      final port = ReceivePort();
      _port = port;
      port.listen((Object? msg) {
        if (_finished) return;
        if (msg is _PlyResult) {
          if (results[msg.index] == null) {
            results[msg.index] = msg.analysis;
            done++;
            _emit(done / n);
          }
          if (done == n && !allDone.isCompleted) allDone.complete();
        } else if (msg is List) {
          // An uncaught error inside a worker: [error, stackTrace].
          if (!allDone.isCompleted) {
            allDone.completeError(StateError('Analysis failed: ${msg.first}'));
          }
        } else if (msg == null) {
          // A worker finished. If results are still missing, it died early.
          exited++;
          if (exited == count && done < n && !allDone.isCompleted) {
            allDone.completeError(StateError('Analysis stopped early.'));
          }
        }
      });

      try {
        for (var w = 0; w < count; w++) {
          final mine = [
            for (var i = w; i < n; i += count) _PlyJob(i, requests[i]),
          ];
          final iso = await Isolate.spawn<_WorkerInit>(
            _analysisWorker,
            _WorkerInit(port.sendPort, mine),
            onError: port.sendPort,
            onExit: port.sendPort,
            errorsAreFatal: true,
          );
          if (_finished) {
            iso.kill(priority: Isolate.immediate);
            return;
          }
          _isolates.add(iso);
        }
      } on Object catch (e) {
        if (e is AnalysisCancelled) rethrow;
        // Isolates are not available here: do the work on this isolate, a
        // position at a time so the UI keeps breathing.
        _teardown();
        await _runInline(boards, requests);
        return;
      }

      await allDone.future;
      if (_finished) return;
      _finish(
        buildGameAnalysis(game, boards, [for (final r in results) r!], level),
      );
    } on Object catch (e, st) {
      _fail(e, st);
    }
  }

  /// Reviews the game with Stockfish, one position at a time (there is one
  /// engine, and its node-limited search is already quick). Returns true when
  /// the job is settled (finished or cancelled) and false when Stockfish could
  /// not do it, so the caller should use the built-in engine instead.
  Future<bool> _runStockfish(
    StockfishEngine engine,
    List<Board> boards,
    List<AnalysisRequest> requests,
  ) async {
    try {
      if (!await engine.ensureAvailable()) return false;
      final results = <RootAnalysis>[];
      for (var i = 0; i < requests.length; i++) {
        if (_finished) return true;
        results.add(
          await engine.analyzePosition(requests[i], nodes: level.stockfishNodes),
        );
        _emit((i + 1) / requests.length);
      }
      if (_finished) return true;
      _finish(buildGameAnalysis(game, boards, results, level));
      return true;
    } on Object {
      return _finished; // cancelled -> settled; a Stockfish failure -> fall back
    }
  }

  Future<void> _runInline(
    List<Board> boards,
    List<AnalysisRequest> requests,
  ) async {
    final results = <RootAnalysis>[];
    for (var i = 0; i < requests.length; i++) {
      if (_finished) return;
      results.add(MinimaxEngine.analyzePosition(requests[i]));
      _emit((i + 1) / requests.length);
      await Future<void>.delayed(Duration.zero);
    }
    if (_finished) return;
    _finish(buildGameAnalysis(game, boards, results, level));
  }

  void _emit(double p) {
    _lastProgress = p;
    if (!_progress.isClosed) _progress.add(p);
  }

  void _teardown() {
    for (final iso in _isolates) {
      iso.kill(priority: Isolate.immediate);
    }
    _isolates.clear();
    _port?.close();
    _port = null;
  }

  void _finish(GameAnalysis analysis) {
    if (_finished) return;
    _finished = true;
    _teardown();
    _emit(1);
    if (!_completer.isCompleted) _completer.complete(analysis);
    unawaited(_progress.close());
  }

  void _fail(Object error, [StackTrace? stack]) {
    if (_finished) return;
    _finished = true;
    _teardown();
    if (!_completer.isCompleted) _completer.completeError(error, stack);
    unawaited(_progress.close());
  }
}
