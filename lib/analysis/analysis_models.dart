import '../ai/position_analysis.dart';
import '../chess/models.dart';
import 'move_class.dart';
import 'win_chance.dart';

/// How hard the engine works on every position.
///
/// Deeper sees more tactics (so brilliant moves and missed wins are found more
/// reliably) but takes longer. The node budget makes the result identical on
/// every device; only the waiting time differs.
enum AnalysisLevel {
  quick('Quick', 'A few seconds · fast overview', 4, 120000),
  standard('Standard', 'Balanced speed and accuracy', 6, 400000),
  deep('Deep', 'Slower, sharper verdicts', 8, 1500000);

  const AnalysisLevel(this.label, this.description, this.depth, this.maxNodes);

  final String label;
  final String description;
  final int depth;
  final int maxNodes;
}

/// One move of a finished game, as the analyser needs it.
class GameMove {
  const GameMove(this.from, this.to, {this.promotion});

  final Position from;
  final Position to;

  /// What a pawn became; null when the move is not a promotion.
  final PieceType? promotion;
}

/// A finished (or at least recorded) game in a neutral form that every game
/// mode — offline, pass-and-play, LAN and online — can produce.
class AnalyzableGame {
  const AnalyzableGame({
    required this.startBoard,
    required this.moves,
    this.startTurn = PieceColor.white,
    this.whiteName = 'White',
    this.blackName = 'Black',
    this.winner,
    this.isOver = true,
  });

  /// The position the game began from (the normal start or a custom board).
  final Board startBoard;
  final List<GameMove> moves;
  final PieceColor startTurn;
  final String whiteName;
  final String blackName;

  /// The winner, or null for a draw / unknown result.
  final PieceColor? winner;
  final bool isOver;

  String nameOf(PieceColor c) => c == PieceColor.white ? whiteName : blackName;

  /// The side that makes move number [ply] (0-based).
  PieceColor sideAt(int ply) => ply.isEven ? startTurn : startTurn.opposite;

  /// Identifies this exact game (start position + moves), e.g. as a cache key.
  String get signature {
    final b = StringBuffer(startTurn == PieceColor.white ? 'w' : 'b');
    for (final row in startBoard) {
      for (final p in row) {
        b.write(
          p == null
              ? '.'
              : '${p.color == PieceColor.white ? 'w' : 'b'}${p.type.index}',
        );
      }
    }
    for (final m in moves) {
      b.write(
        '|${m.from.row}${m.from.col}${m.to.row}${m.to.col}${m.promotion?.index ?? ''}',
      );
    }
    return b.toString();
  }
}

/// An evaluation from White's point of view.
class Eval {
  const Eval(this.cp, {this.mate});

  /// A game that is already decided by checkmate.
  const Eval.checkmate(PieceColor winner)
    : cp = winner == PieceColor.white ? 10000 : -10000,
      mate = 0;

  /// Converts an engine score (side to move's point of view) to White's.
  factory Eval.fromScore(int score, PieceColor sideToMove) {
    final sign = sideToMove == PieceColor.white ? 1 : -1;
    final m = mateMoves(score);
    if (m != null) {
      return Eval(sign * (score > 0 ? 10000 : -10000), mate: sign * m);
    }
    return Eval(sign * score.clamp(-9999, 9999));
  }

  /// Centipawns, positive = good for White. Mates are +/-10000.
  final int cp;

  /// Moves to a forced mate: positive = White mates, negative = Black mates,
  /// 0 = checkmate has just been delivered. Null for an ordinary evaluation.
  final int? mate;

  bool get isMate => mate != null;

  /// White's win chance, 0..1.
  double get whiteWin {
    if (isMate) return cp > 0 ? 1.0 : 0.0;
    return winChance(cp);
  }

  /// Win chance (0..1) for [side].
  double winFor(PieceColor side) =>
      side == PieceColor.white ? whiteWin : 1 - whiteWin;

  /// "+0.3", "-1.2", "M3", "-M2", or the result for a delivered mate.
  String get text {
    final m = mate;
    if (m != null) {
      if (m == 0) return cp > 0 ? '1-0' : '0-1';
      return m > 0 ? 'M$m' : '-M${-m}';
    }
    final v = cp / 100;
    final s = v.abs().toStringAsFixed(1);
    if (cp == 0 || s == '0.0') return '0.0';
    return cp > 0 ? '+$s' : '-$s';
  }

  @override
  String toString() => text;
}

/// Everything known about one move of the game.
class MoveAnalysis {
  const MoveAnalysis({
    required this.ply,
    required this.color,
    required this.from,
    required this.to,
    required this.piece,
    required this.captured,
    required this.promotion,
    required this.isCheck,
    required this.isCheckmate,
    required this.san,
    required this.cls,
    required this.winBefore,
    required this.winAfter,
    required this.cpLoss,
    required this.accuracy,
    required this.evalBefore,
    required this.evalAfter,
    required this.legalMoves,
    required this.playedBest,
    required this.materialSwing,
    this.bestFrom,
    this.bestTo,
    this.bestSan,
    this.missedText,
  });

  /// 0-based index of the move in the game (0 = White's first move).
  final int ply;
  final PieceColor color;

  final Position from;
  final Position to;
  final PieceType piece;
  final PieceType? captured;
  final PieceType? promotion;
  final bool isCheck;
  final bool isCheckmate;

  /// Standard algebraic notation, e.g. "Nf3", "exd5", "O-O", "Qxh7#".
  final String san;

  final MoveClass cls;

  /// The mover's win chance (0..1) with the best move, and after the move that
  /// was played.
  final double winBefore;
  final double winAfter;

  /// Expected points lost: how much win chance the move gave away (0..1).
  /// This is what the classes are based on.
  double get expectedPointsLost =>
      winBefore > winAfter ? winBefore - winAfter : 0;

  /// Centipawns lost compared with the best move (mates count as 1000).
  final int cpLoss;

  /// Accuracy of this single move, 0..100.
  final double accuracy;

  /// Evaluation (White's point of view) before the move if the best move had
  /// been played, and after the move that really was played.
  final Eval evalBefore;
  final Eval evalAfter;

  final int legalMoves;

  /// True when the move played is the engine's first choice.
  final bool playedBest;

  /// Material given up (negative) or won (positive) by the move, after the
  /// obvious exchanges that follow it, in centipawns.
  final int materialSwing;

  /// The engine's preferred move, as coordinates and in algebraic notation.
  final Position? bestFrom;
  final Position? bestTo;
  final String? bestSan;

  /// For misses and mistakes: what was missed, in words.
  final String? missedText;

  int get moveNumber => ply ~/ 2 + 1;

  bool get isForced => legalMoves == 1;

  bool get isSacrifice => materialSwing <= -150;

  /// Long form of the move number: "12." for White, "12..." for Black.
  String get numberedSan =>
      color == PieceColor.white ? '$moveNumber. $san' : '$moveNumber... $san';

  /// A short sentence about the move ("Nf3 is the best move").
  String get headline {
    switch (cls) {
      case MoveClass.brilliant:
        return '$san is brilliant';
      case MoveClass.great:
        return '$san is a great move';
      case MoveClass.best:
        return isForced ? '$san is forced' : '$san is the best move';
      case MoveClass.excellent:
        return '$san is excellent';
      case MoveClass.good:
        return '$san is good';
      case MoveClass.inaccuracy:
        return '$san is an inaccuracy';
      case MoveClass.mistake:
        return '$san is a mistake';
      case MoveClass.blunder:
        return '$san is a blunder';
      case MoveClass.miss:
        return '$san is a miss';
    }
  }

  /// A second line that explains the class, or null when there is nothing to
  /// add.
  String? get detail {
    switch (cls) {
      case MoveClass.brilliant:
        return 'A sound sacrifice: you gave up material for a stronger '
            'position.';
      case MoveClass.great:
        return 'The only move that holds the position together — the '
            'alternatives are clearly worse.';
      case MoveClass.best:
      case MoveClass.excellent:
      case MoveClass.good:
        return null;
      case MoveClass.inaccuracy:
      case MoveClass.mistake:
      case MoveClass.blunder:
      case MoveClass.miss:
        final best = bestSan;
        final missed = missedText;
        if (missed != null) return missed;
        return best == null ? null : '$best was best.';
    }
  }
}

/// The finished review of a game.
class GameAnalysis {
  const GameAnalysis({
    required this.game,
    required this.level,
    required this.moves,
    required this.boards,
    required this.evals,
    required this.whiteAccuracy,
    required this.blackAccuracy,
    required this.whiteAcpl,
    required this.blackAcpl,
  });

  final AnalyzableGame game;
  final AnalysisLevel level;

  /// One entry per move.
  final List<MoveAnalysis> moves;

  /// The position after `k` moves, for k = 0..moves.length.
  final List<Board> boards;

  /// The evaluation (White's point of view) after `k` moves, k = 0..n.
  final List<Eval> evals;

  /// Accuracy (0..100) of each player; null when that player made no move.
  final double? whiteAccuracy;
  final double? blackAccuracy;

  /// Average centipawn loss per move (lower is better).
  final double? whiteAcpl;
  final double? blackAcpl;

  double? accuracyOf(PieceColor c) =>
      c == PieceColor.white ? whiteAccuracy : blackAccuracy;

  double? acplOf(PieceColor c) => c == PieceColor.white ? whiteAcpl : blackAcpl;

  /// How many moves of each class [c] played.
  Map<MoveClass, int> countsOf(PieceColor c) {
    final out = {for (final k in MoveClass.values) k: 0};
    for (final m in moves) {
      if (m.color == c) out[m.cls] = out[m.cls]! + 1;
    }
    return out;
  }

  /// Moves where a clearly better option was passed over: every miss, plus
  /// mistakes and blunders.
  List<MoveAnalysis> get missedOpportunities => [
    for (final m in moves)
      if (m.cls == MoveClass.miss ||
          m.cls == MoveClass.mistake ||
          m.cls == MoveClass.blunder)
        m,
  ];
}
