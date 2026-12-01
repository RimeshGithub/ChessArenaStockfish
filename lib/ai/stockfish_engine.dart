import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math';

import '../analysis/analysis_models.dart' show AnalysisLevel;
import '../chess/dartchess_bridge.dart' show boardToFen;
import '../chess/models.dart';
import '../chess/move_validation.dart';
import 'ai_engine.dart';
import 'minimax_engine.dart';
import 'position_analysis.dart';
import 'uci/uci_session.dart';
import 'uci/uci_transport.dart';

// =========================================================================
// Move and position helpers (pure, unit-tested)
// =========================================================================

/// A move as a pair of squares.
typedef SquarePair = (Position, Position);

/// `Position(6, 4)` -> `e2`. ChessArena row 0 is rank 8, column 0 is file a.
String squareName(Position p) =>
    '${String.fromCharCode(0x61 + p.col)}${8 - p.row}';

/// Parses `e2` into a [Position]; null when malformed.
Position? parseSquare(String s) {
  if (s.length != 2) return null;
  final col = s.codeUnitAt(0) - 0x61;
  final rank = s.codeUnitAt(1) - 0x30;
  if (col < 0 || col > 7 || rank < 1 || rank > 8) return null;
  return Position(8 - rank, col);
}

/// `e2e4`, or `e7e8q` for a promotion ([promotion] defaults to a queen).
String uciMove(
  Board board,
  Position from,
  Position to, {
  PieceType? promotion,
}) {
  final base = '${squareName(from)}${squareName(to)}';
  if (!isPromotionMove(board, from, to)) return base;
  return switch (promotion ?? PieceType.queen) {
    PieceType.rook => '${base}r',
    PieceType.bishop => '${base}b',
    PieceType.knight => '${base}n',
    _ => '${base}q',
  };
}

/// Parses `e2e4` / `e7e8q` into squares (the promotion letter is ignored:
/// the computer always promotes to a queen). Null when malformed.
SquarePair? parseUciMove(String s) {
  if (s.length < 4) return null;
  final from = parseSquare(s.substring(0, 2));
  final to = parseSquare(s.substring(2, 4));
  if (from == null || to == null) return null;
  return (from, to);
}

/// Every legal move under ChessArena's own rules.
List<SquarePair> legalMovePairs(Board board, PieceColor side) {
  final out = <SquarePair>[];
  for (var r = 0; r < 8; r++) {
    for (var c = 0; c < 8; c++) {
      final p = board[r][c];
      if (p == null || p.color != side) continue;
      final from = Position(r, c);
      for (final to in getLegalMoves(board, from, side)) {
        out.add((from, to));
      }
    }
  }
  return out;
}

/// Whether Stockfish can be trusted with [board].
///
/// ChessArena lets people build custom boards with "any number of pieces".
/// Stockfish's neural network tracks at most 32 pieces, so a crowded board
/// could crash the native engine; it also assumes exactly one king per side
/// and no pawns on the back ranks. Anything outside that goes to the built-in
/// engine instead.
bool isStockfishSafe(Board board) {
  var pieces = 0;
  var whiteKings = 0;
  var blackKings = 0;
  for (var r = 0; r < 8; r++) {
    for (var c = 0; c < 8; c++) {
      final p = board[r][c];
      if (p == null) continue;
      pieces++;
      if (p.type == PieceType.king) {
        p.color == PieceColor.white ? whiteKings++ : blackKings++;
      }
      if (p.type == PieceType.pawn && (r == 0 || r == 7)) return false;
    }
  }
  return pieces <= 32 && whiteKings == 1 && blackKings == 1;
}

/// FEN for [board] with the real fifty-move counter. (`boardToFen` always
/// writes `0 1`; en passant is always `-` because ChessArena has no en
/// passant.)
String stockfishFen(Board board, PieceColor side, {int halfmoveClock = 0}) {
  final fen = boardToFen(board, side);
  return fen.replaceFirst(RegExp(r' \d+ \d+$'), ' $halfmoveClock 1');
}

// =========================================================================
// Difficulty
// =========================================================================

/// How one [AiDifficulty] is realised with Stockfish.
///
/// Weak levels use Stockfish's own strength limiter (`UCI_Elo`, which weakens
/// the engine by choosing among its candidate moves) rather than a shallow
/// search, so the mistakes look like a human's. The Elo numbers are
/// Stockfish's calibration against engine pools, not FIDE or chess.com
/// ratings: treat them as relative levels.
class StockfishProfile {
  const StockfishProfile({
    required this.movetimeMs,
    required this.options,
    this.randomMoveChance = 0,
  });

  /// Thinking time per move.
  final int movetimeMs;

  /// Every option this level needs (all of them, always, so switching between
  /// levels and analysis leaves nothing stale).
  final Map<String, String> options;

  /// Chance of ignoring the engine and playing a random legal move (the lowest levels).
  final double randomMoveChance;

  String get go => 'movetime $movetimeMs';

  /// Search time plus a margin for the engine to answer.
  Duration get timeout => Duration(milliseconds: movetimeMs + 6000);

  static Map<String, String> _limited(int elo, {int threads = 1}) => {
        'UCI_LimitStrength': 'true',
        'UCI_Elo': '$elo',
        'Skill Level': '20',
        'Threads': '$threads',
        'Hash': '32',
      };

  static const Map<String, String> fullStrengthOptions = {
    'UCI_LimitStrength': 'false',
    'Skill Level': '20',
    'Threads': '1',
    'Hash': '32',
  };

  static const Map<String, String> _skillZero = {
    'UCI_LimitStrength': 'false',
    'Skill Level': '0',
    'Threads': '1',
    'Hash': '32',
  };

  static StockfishProfile of(AiDifficulty d) {
    switch (d) {
      case AiDifficulty.level1:
        return const StockfishProfile(
          movetimeMs: 100,
          options: _skillZero,
          randomMoveChance: 0.30,
        );
      case AiDifficulty.level2:
        return const StockfishProfile(
          movetimeMs: 150,
          options: _skillZero,
          randomMoveChance: 0.12,
        );
      case AiDifficulty.level3:
        return StockfishProfile(movetimeMs: 250, options: _limited(1350));
      case AiDifficulty.level4:
        return StockfishProfile(movetimeMs: 300, options: _limited(1500));
      case AiDifficulty.level5:
        return StockfishProfile(movetimeMs: 500, options: _limited(1700));
      case AiDifficulty.level6:
        return StockfishProfile(movetimeMs: 600, options: _limited(1900));
      case AiDifficulty.level7:
        return StockfishProfile(movetimeMs: 800, options: _limited(2100));
      case AiDifficulty.level8:
        return StockfishProfile(movetimeMs: 1000, options: _limited(2400));
      case AiDifficulty.level9:
        return StockfishProfile(movetimeMs: 1500, options: _limited(2800));
      case AiDifficulty.level10:
        return StockfishProfile(
          movetimeMs: 2000,
          options: {
            ...fullStrengthOptions,
            'Threads': '${max(1, min(4, Platform.numberOfProcessors ~/ 2))}',
          },
        );
    }
  }
}

/// How many nodes Stockfish may search per position in a game review.
///
/// Node limits (not time limits) make a review give the same numbers on every
/// device: with one thread and a cleared hash, a node-limited search is
/// deterministic. These budgets are roughly depth 14 / 18 / 22.
extension AnalysisLevelStockfish on AnalysisLevel {
  int get stockfishNodes => switch (this) {
        AnalysisLevel.quick => 40000,
        AnalysisLevel.standard => 150000,
        AnalysisLevel.deep => 600000,
      };
}

// =========================================================================
// The engine
// =========================================================================

/// Creates the channel to the engine; called once, lazily.
typedef UciTransportFactory = Future<UciTransport> Function();

/// Stockfish as a [ChessAiEngine] — for "vs computer" — and as the analyser
/// behind game review.
///
/// * One engine process serves both jobs; searches are queued, and a new move
///   request makes a running one stop early, so Undo / Restart never wait for
///   the old search to finish.
/// * Every move is checked against ChessArena's rules by `AiService`; the
///   engine only ever sees a position FEN, which has no en passant square, so
///   it cannot suggest a capture the board would refuse. (Deeper in its
///   search it still assumes en passant exists, a small inaccuracy.)
/// * If Stockfish cannot start, dies, times out, or the position is outside
///   what it can handle ([isStockfishSafe]), the built-in minimax engine
///   answers instead, so the game never stalls.
class StockfishEngine implements ChessAiEngine {
  StockfishEngine({
    required UciTransportFactory transportFactory,
    ChessAiEngine fallback = const MinimaxEngine(),
    Random? random,
  })  : _transportFactory = transportFactory,
        _fallback = fallback,
        _random = random ?? Random();

  /// The app-wide instance, set up in `main.dart`. Null in tests (and on
  /// platforms without the plugin), in which case the built-in engine is used.
  static StockfishEngine? shared;

  final UciTransportFactory _transportFactory;
  final ChessAiEngine _fallback;
  final Random _random;

  UciSession? _session;
  Future<UciSession?>? _starting;
  bool _unavailable = false;

  @override
  String get name => _unavailable
      ? '${_fallback.name} (Stockfish unavailable)'
      : (_session?.engineName ?? 'Stockfish');

  /// True once Stockfish failed for good and the built-in engine is in use.
  bool get isUnavailable => _unavailable;

  // ----------------------------------------------------------- lifecycle

  Future<UciSession?> _ensureSession() {
    if (_unavailable) return Future.value(null);
    final existing = _session;
    if (existing != null) {
      if (existing.isDead) {
        _markUnavailable();
        return Future.value(null);
      }
      return Future.value(existing);
    }
    return _starting ??= _startSession();
  }

  Future<UciSession?> _startSession() async {
    try {
      final transport = await _transportFactory();
      final session = UciSession(transport);
      await session.start();
      _session = session;
      return session;
    } on Object {
      _markUnavailable();
      return null;
    } finally {
      _starting = null;
    }
  }

  void _markUnavailable() {
    _unavailable = true;
    final s = _session;
    _session = null;
    if (s != null) unawaited(s.dispose());
  }

  /// Starts the engine in the background so the first move is not delayed by
  /// loading it. Never throws.
  Future<void> warmUp() => _ensureSession().then((_) {});

  /// True when Stockfish is running (starting it if needed).
  Future<bool> ensureAvailable() async => (await _ensureSession()) != null;

  /// Stops the engine. Call when the app closes.
  Future<void> dispose() async {
    _unavailable = true;
    final s = _session;
    _session = null;
    if (s != null) await s.dispose();
  }

  // ------------------------------------------------------------- playing

  @override
  Future<AiMove?> chooseMove(AiRequest request) async {
    if (!isStockfishSafe(request.board)) return _fallback.chooseMove(request);
    final session = await _ensureSession();
    if (session == null) return _fallback.chooseMove(request);
    try {
      return await _choose(session, request);
    } on Object {
      if (session.isDead) _markUnavailable();
      return _fallback.chooseMove(request);
    }
  }

  Future<AiMove?> _choose(UciSession session, AiRequest r) async {
    final board = r.board;
    final side = r.sideToMove;
    final legal = legalMovePairs(board, side);
    if (legal.isEmpty) return null;

    final profile = StockfishProfile.of(r.difficulty);
    final rng = r.seed == null ? _random : Random(r.seed);

    // Lowest levels: now and then, just play something.
    if (profile.randomMoveChance > 0 &&
        rng.nextDouble() < profile.randomMoveChance) {
      final m = legal[rng.nextInt(legal.length)];
      return AiMove(m.$1, m.$2);
    }
    if (legal.length == 1) return AiMove(legal.first.$1, legal.first.$2);

    final fen = stockfishFen(board, side, halfmoveClock: r.halfmoveClock);
    final legalSet = legal.toSet();

    // A newer request supersedes anything still thinking (Undo / Restart).
    session.stopSearch();
    var result = await session.search(
      fen: fen,
      go: profile.go,
      options: profile.options,
      timeout: profile.timeout,
    );
    var move = _legalBest(result, legalSet);
    if (move == null) {
      // Should not happen; ask again, restricted to moves we know are legal.
      result = await session.search(
        fen: fen,
        go: profile.go,
        options: profile.options,
        searchMoves: [for (final m in legal) _uci(board, m)],
        timeout: profile.timeout,
      );
      move = _legalBest(result, legalSet);
      if (move == null) throw const UciException('No legal move returned');
    }
    var score = result.best?.score ?? 0;
    var depth = result.best?.depth ?? 0;

    // Stockfish does not see the game's history. If its move would make a
    // third repetition (a draw here), only accept it when it is not doing
    // better than roughly level anyway.
    if (r.positionCounts.isNotEmpty) {
      final repeats = _repeatingMoves(r, legal);
      if (repeats.contains(move) && score > -100) {
        final others = [
          for (final m in legal)
            if (!repeats.contains(m)) m,
        ];
        if (others.isNotEmpty) {
          final alt = await session.search(
            fen: fen,
            go: profile.go,
            options: profile.options,
            searchMoves: [for (final m in others) _uci(board, m)],
            timeout: profile.timeout,
          );
          final altMove = _legalBest(alt, others.toSet());
          if (altMove != null) {
            move = altMove;
            score = alt.best?.score ?? score;
            depth = alt.best?.depth ?? depth;
          }
        }
      }
    }
    return AiMove(move.$1, move.$2, score: score, depth: depth);
  }

  String _uci(Board board, SquarePair m) => uciMove(board, m.$1, m.$2);

  SquarePair? _legalBest(UciSearchResult r, Set<SquarePair> legal) {
    final text = r.bestMove;
    if (text == null) return null;
    final m = parseUciMove(text);
    return m != null && legal.contains(m) ? m : null;
  }

  /// Moves after which the position would have occurred three times.
  Set<SquarePair> _repeatingMoves(AiRequest r, List<SquarePair> legal) {
    final out = <SquarePair>{};
    for (final m in legal) {
      final next = applyMove(r.board, m.$1, m.$2, promotion: PieceType.queen);
      final key = boardToFen(next, r.sideToMove.opposite);
      if ((r.positionCounts[key] ?? 0) >= 2) out.add(m);
    }
    return out;
  }

  // ----------------------------------------------------------- reviewing

  /// Analyses one position for the game review: best move, runner-up, and the
  /// move that was played, each scored at the same search budget.
  ///
  /// Throws [UciException] when Stockfish is not available; the caller then
  /// falls back to `MinimaxEngine.analyzePosition`.
  Future<RootAnalysis> analyzePosition(
    AnalysisRequest req, {
    required int nodes,
  }) async {
    final session = await _ensureSession();
    if (session == null) {
      throw const UciException('Stockfish is not available');
    }
    try {
      return await _analyze(session, req, nodes);
    } on Object {
      if (session.isDead) _markUnavailable();
      rethrow;
    }
  }

  Future<RootAnalysis> _analyze(
    UciSession session,
    AnalysisRequest req,
    int nodes,
  ) async {
    final board = req.board;
    final side = req.sideToMove;
    final facts = MinimaxEngine.materialFacts(req);
    final legal = legalMovePairs(board, side);

    if (legal.isEmpty) {
      return RootAnalysis(
        legalMoves: 0,
        bestScore: isKingInCheck(board, side) ? -kMateScore : 0,
        depth: 0,
        nodes: 0,
        materialLead: facts.lead,
      );
    }

    final fen = stockfishFen(board, side);
    const options = StockfishProfile.fullStrengthOptions;
    final timeout = Duration(seconds: 30 + nodes ~/ 20000);

    // Best and second-best, from one search, so both are from the same depth.
    session.stopSearch();
    final res = await session.search(
      fen: fen,
      go: 'nodes $nodes',
      multiPv: legal.length > 1 ? 2 : 1,
      options: options,
      newGame: true,
      timeout: timeout,
    );
    final top = res.best;
    final bestText = res.bestMove ?? top?.pv.first;
    if (top == null || bestText == null) {
      throw const UciException('The engine returned no score');
    }
    final best = parseUciMove(bestText);

    // The played move: reuse its line when it is in the top two, otherwise
    // search just that move with the same budget.
    int? playedScore;
    final pf = req.playedFrom;
    final pt = req.playedTo;
    if (pf != null && pt != null && legal.contains((pf, pt))) {
      final playedText =
          uciMove(board, pf, pt, promotion: req.playedPromotion);
      for (final line in res.lines.values) {
        if (line.pv.first == playedText) playedScore = line.score;
      }
      if (playedScore == null) {
        final only = await session.search(
          fen: fen,
          go: 'nodes $nodes',
          searchMoves: [playedText],
          options: options,
          newGame: true,
          timeout: timeout,
        );
        playedScore = only.best?.score;
      }
    }

    return RootAnalysis(
      legalMoves: legal.length,
      bestScore: top.score,
      bestFrom: best?.$1,
      bestTo: best?.$2,
      secondScore: res.lines[2]?.score,
      playedScore: playedScore,
      materialSwing: facts.swing,
      materialLead: facts.lead,
      depth: top.depth,
      nodes: top.nodes,
    );
  }
}
