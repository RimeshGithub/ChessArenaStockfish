import 'move_class.dart';

/// Every number that decides a move's class lives here, so the behaviour can
/// be tuned in one place.
///
/// All thresholds are in **expected points** (win chance, 0..1) lost by the
/// move compared with the engine's best move. The first five bands follow the
/// ones Chess.com publishes for its "expected points" model.
class ClassifierThresholds {
  const ClassifierThresholds._();

  /// Below this a move that is not the engine's first choice still counts as
  /// "Best" (it is as good as the best move).
  static const double bestEpl = 0.005;

  /// Up to here: Excellent. Then Good, Inaccuracy, Mistake, Blunder.
  static const double excellentEpl = 0.02;
  static const double goodEpl = 0.05;
  static const double inaccuracyEpl = 0.10;
  static const double mistakeEpl = 0.20;

  // ------------------------------------------------------------ brilliant

  /// A brilliant move may lose at most this much compared with the best move.
  static const double brilliantMaxEpl = 0.02;

  /// ...must give up at least this much material (centipawns): a minor piece
  /// for a pawn, or the exchange. Pawn sacrifices don't count.
  static const int brilliantMinSacrifice = 150;

  /// ...must not leave the mover worse than roughly level.
  static const double brilliantMinWinAfter = 0.45;

  /// ...is not awarded when the mover was already winning without it (win
  /// chance before the sacrifice) or is far ahead in material.
  static const double brilliantMaxStatusQuo = 0.90;
  static const int brilliantMaxMaterialLead = 600;

  // ---------------------------------------------------------------- great

  /// A great move is (essentially) the best move *and* the runner-up is at
  /// least this much worse: it is the only move that holds the position.
  static const double greatMaxEpl = 0.01;
  static const double greatMinGap = 0.15;

  /// Taking material for free is not "great", it is just best.
  static const int freeCaptureSwing = 100;

  // ----------------------------------------------------------------- miss

  /// A miss is a move that lets a winning chance slip: the best move was
  /// clearly winning (at least this win chance)...
  static const double missMinBestWin = 0.70;

  /// ...the move lost at least this much...
  static const double missMinEpl = inaccuracyEpl;

  /// ...but is still at least roughly level afterwards; throwing the game
  /// away is a blunder, not a miss.
  static const double missMinWinAfter = 0.45;

  /// Missing a forced mate counts as a miss from this much lost win chance.
  static const double missedMateMinEpl = 0.02;
}

/// What the classifier needs to know about one move.
class MoveFacts {
  const MoveFacts({
    required this.winBefore,
    required this.winAfter,
    required this.playedBest,
    required this.legalMoves,
    required this.secondWin,
    required this.bestIsMate,
    required this.playedIsMate,
    required this.materialSwing,
    required this.materialLead,
    required this.isCapture,
    required this.isRecapture,
    required this.statusQuoWin,
    this.givesCheckmate = false,
  });

  /// The mover's win chance (0..1) after the best move, and after the move
  /// actually played.
  final double winBefore;
  final double winAfter;

  /// The move played is the engine's first choice.
  final bool playedBest;

  /// Number of legal moves in the position (1 = the move was forced).
  final int legalMoves;

  /// Win chance (0..1) of the runner-up move; null if there is only one move.
  final double? secondWin;

  /// The best move forces mate for the mover / the move played does.
  final bool bestIsMate;
  final bool playedIsMate;

  /// Material given up (negative) or won (positive) by the move, after the
  /// exchanges that obviously follow, in centipawns.
  final int materialSwing;

  /// The mover's material lead before the move, in centipawns.
  final int materialLead;

  final bool isCapture;

  /// Takes back on the square where the opponent just captured.
  final bool isRecapture;

  /// The move delivers checkmate (obvious, so never "great").
  final bool givesCheckmate;

  /// The mover's win chance before the opponent's last move was answered, i.e.
  /// how good things looked *before* this move was available. (0.5 for the
  /// first move of the game.)
  final double statusQuoWin;

  /// Expected points lost by the move (0..1).
  double get epl => winBefore > winAfter ? winBefore - winAfter : 0;
}

/// Decides which [MoveClass] a move deserves.
///
/// Order of the checks matters: special classes first (they need a move that
/// is at, or almost at, the engine's best), then the "you let a win slip"
/// check, then the plain loss bands.
MoveClass classifyMove(MoveFacts f) {
  // A move with no alternative cannot be good or bad.
  if (f.legalMoves <= 1) return MoveClass.best;

  final epl = f.epl;
  final isBest = f.playedBest || epl < ClassifierThresholds.bestEpl;

  // Brilliant: a sound sacrifice nobody was forced into.
  if (epl <= ClassifierThresholds.brilliantMaxEpl &&
      f.materialSwing <= -ClassifierThresholds.brilliantMinSacrifice &&
      f.winAfter >= ClassifierThresholds.brilliantMinWinAfter &&
      f.statusQuoWin < ClassifierThresholds.brilliantMaxStatusQuo &&
      f.materialLead < ClassifierThresholds.brilliantMaxMaterialLead &&
      !f.isRecapture) {
    return MoveClass.brilliant;
  }

  // Great: the only move that keeps things together.
  final second = f.secondWin;
  if (epl <= ClassifierThresholds.greatMaxEpl &&
      second != null &&
      f.winBefore - second >= ClassifierThresholds.greatMinGap &&
      !f.isRecapture &&
      !f.givesCheckmate &&
      !(f.isCapture &&
          f.materialSwing >= ClassifierThresholds.freeCaptureSwing)) {
    return MoveClass.great;
  }

  // Miss: a winning chance was there and the move let it slip.
  final missedMate = f.bestIsMate && !f.playedIsMate;
  final bigLoss =
      epl >= ClassifierThresholds.missMinEpl ||
      (missedMate && epl >= ClassifierThresholds.missedMateMinEpl);
  if (bigLoss &&
      f.winBefore >= ClassifierThresholds.missMinBestWin &&
      f.winAfter >= ClassifierThresholds.missMinWinAfter) {
    return MoveClass.miss;
  }

  if (epl >= ClassifierThresholds.mistakeEpl) return MoveClass.blunder;
  if (epl >= ClassifierThresholds.inaccuracyEpl) return MoveClass.mistake;
  if (epl >= ClassifierThresholds.goodEpl) return MoveClass.inaccuracy;
  if (epl >= ClassifierThresholds.excellentEpl) return MoveClass.good;
  return isBest ? MoveClass.best : MoveClass.excellent;
}
