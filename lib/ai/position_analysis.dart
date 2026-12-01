import '../chess/models.dart';

/// Score used by the built-in engine for "checkmate". A forced mate delivered
/// `k` plies from the root scores `kMateScore - k` for the side that mates.
const int kMateScore = 30000;

/// True when [score] (centipawns) really means "forced mate".
bool isMateScore(int score) => score.abs() >= kMateScore - 200;

/// For a mate [score] (see [isMateScore]) returns the number of *moves* the
/// mating side needs (1 = mate in one), negative when the side the score is
/// from is the one being mated. Null for ordinary scores.
int? mateMoves(int score) {
  if (!isMateScore(score)) return null;
  final plies = kMateScore - score.abs();
  final moves = (plies + 1) ~/ 2;
  return score > 0 ? moves : -moves;
}

/// One position to be analysed by `MinimaxEngine.analyzePosition`.
///
/// Contains only plain data so it can be sent to a background isolate.
class AnalysisRequest {
  const AnalysisRequest({
    required this.board,
    required this.sideToMove,
    this.maxDepth = 6,
    this.maxNodes = 400000,
    this.playedFrom,
    this.playedTo,
    this.playedPromotion,
  });

  final Board board;
  final PieceColor sideToMove;

  /// Deepest search, in plies.
  final int maxDepth;

  /// Safety cap on the number of nodes searched. Unlike a time limit it gives
  /// the same answer on every device. Depths 1 and 2 always finish, so there is
  /// always *some* result; a depth that does not finish within the cap is
  /// discarded and the previous one is used.
  final int maxNodes;

  /// The move that was actually played in this position, if known. Its score
  /// is then reported (searched to the same depth as the best move) in
  /// [RootAnalysis.playedScore].
  final Position? playedFrom;
  final Position? playedTo;

  /// What the pawn became, when the played move was a promotion (null means
  /// a queen). Lets an engine that distinguishes promotions score the move
  /// that was really played.
  final PieceType? playedPromotion;
}

/// What the engine found out about one position. All scores are centipawns
/// from the point of view of the side to move; a forced mate is
/// `±(kMateScore - plies)` (see [isMateScore], [mateMoves]).
class RootAnalysis {
  const RootAnalysis({
    required this.legalMoves,
    required this.bestScore,
    required this.depth,
    required this.nodes,
    this.bestFrom,
    this.bestTo,
    this.secondScore,
    this.playedScore,
    this.materialSwing = 0,
    this.materialLead = 0,
  });

  /// Number of legal moves. 0 means the game is over here (mate / stalemate).
  final int legalMoves;

  /// Score of the best move.
  final int bestScore;

  /// The engine's best move (null when there is no legal move).
  final Position? bestFrom;
  final Position? bestTo;

  /// Score of the second-best move; null when there is only one legal move.
  final int? secondScore;

  /// Score of the move that was actually played (searched to the same depth as
  /// the best move). Null when no played move was given or it was not found.
  final int? playedScore;

  /// How the played move changed the *material* balance, after the captures
  /// that obviously follow it, compared with doing nothing (centipawns from the
  /// mover's point of view). Strongly negative means a sacrifice; positive
  /// means the move wins material.
  final int materialSwing;

  /// Material balance before the move, from the mover's point of view
  /// (centipawns; positive = the mover is ahead in material).
  final int materialLead;

  /// The depth that was completely searched, and the nodes used.
  final int depth;
  final int nodes;

  @override
  String toString() =>
      'RootAnalysis(best $bestFrom->$bestTo $bestScore, second $secondScore, '
      'played $playedScore, swing $materialSwing, depth $depth, nodes $nodes)';
}
