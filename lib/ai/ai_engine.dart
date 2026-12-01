import '../chess/models.dart';

/// How strong the computer plays, from Level 1 (weakest) to Level 10
/// (full strength).
///
/// Strength comes from search depth, a thinking-time cap, and a deliberate
/// "sloppiness" margin: the engine may pick any move whose score is within
/// [mistakeMarginCp] centipawns of the best one, which makes the weaker levels
/// play human-like, imperfect (but always legal) chess.
///
/// **Fast and slow devices.** [maxDepth] is only a *ceiling*. The engine
/// searches one ply deeper at a time and stops as soon as [maxThinkMs] is
/// used up, playing the best move from the deepest search it finished. A fast
/// PC therefore reaches the full depth (and plays at full strength), while a
/// slow phone simply stops a ply or two earlier and still answers in time.
enum AiDifficulty {
  //        label       description                         ~Elo     depth thinkMs margin random
  level1('Level 1', 'Just learning the rules', '≈ 600', 1, 3000, 350, 0.30),
  level2('Level 2', 'Makes frequent mistakes', '≈ 900', 1, 3000, 200, 0.10),
  level3('Level 3', 'Sees simple tactics', '≈ 1250', 2, 3000, 110, 0.0),
  level4('Level 4', 'Casual player', '≈ 1450', 3, 3000, 60, 0.0),
  level5('Level 5', 'A solid club player', '≈ 1650', 4, 8000, 25, 0.0),
  level6('Level 6', 'Strong club player', '≈ 1850', 5, 8000, 12, 0.0),
  level7('Level 7', 'Plans several moves ahead', '≈ 2050', 6, 10000, 5, 0.0),
  level8('Level 8', 'Expert-level tactics', '≈ 2300', 7, 10000, 2, 0.0),
  level9('Level 9', 'Master strength', '≈ 2650', 8, 15000, 0, 0.0),
  level10('Level 10', 'Full strength - Plays precisely', '3000+',
      10, 15000, 0, 0.0);

  const AiDifficulty(
    this.label,
    this.description,
    this.eloHint,
    this.maxDepth,
    this.maxThinkMs,
    this.mistakeMarginCp,
    this.randomMoveChance,
  );

  final String label;
  final String description;

  /// Rough human-scale rating for this level, for display only. These are
  /// estimates, not measured ratings.
  final String eloHint;

  /// Deepest search (in plies).
  final int maxDepth;

  /// Hard cap on thinking time in milliseconds; the best move found so far is
  /// played. A value of 0 or less means "no time limit" (depth decides).
  final int maxThinkMs;

  /// Any root move scoring within this many centipawns of the best may be
  /// chosen at random.
  final int mistakeMarginCp;

  /// Chance of ignoring the search entirely and playing a random legal move.
  final double randomMoveChance;

  /// 1-based level number (1 = weakest, 10 = strongest).
  int get number => index + 1;

  /// The weakest level that still plays a sensible game; used as the quick
  /// fallback when an engine fails or runs out of time.
  static const AiDifficulty fallback = level3;

  /// The level pre-selected on the setup screen.
  static const AiDifficulty defaultLevel = level5;

  /// Maps a saved name (including the old Novice/Easy/Medium/Hard/Expert
  /// names) to a level, or null if unknown.
  static AiDifficulty? fromSaved(String? name) {
    if (name == null) return null;
    for (final d in values) {
      if (d.name == name) return d;
    }
    return switch (name) {
      'beginner' => level1,
      'easy' => level3,
      'medium' => level5,
      'hard' => level8,
      'expert' => level10,
      _ => null,
    };
  }
}

/// A move chosen by an engine, in ChessArena board coordinates.
class AiMove {
  const AiMove(this.from, this.to, {this.score = 0, this.depth = 0});
  final Position from;
  final Position to;

  /// Evaluation in centipawns from the engine's point of view (informational).
  final int score;

  /// Depth that was fully searched (informational).
  final int depth;

  @override
  String toString() => 'AiMove($from -> $to, score $score, depth $depth)';
}

/// Everything an engine needs to pick a move. Contains only plain data, so it
/// can be sent to a background isolate.
class AiRequest {
  const AiRequest({
    required this.board,
    required this.sideToMove,
    required this.difficulty,
    this.positionCounts = const {},
    this.halfmoveClock = 0,
    this.seed,
  });

  final Board board;
  final PieceColor sideToMove;
  final AiDifficulty difficulty;

  /// How many times each earlier position (see `positionKey`) has occurred in
  /// this game. Lets the engine avoid — or seek — a threefold repetition.
  final Map<String, int> positionCounts;

  /// Plies since the last capture or pawn move (the fifty-move-rule counter).
  /// Engines that understand it can steer clear of — or head for — a draw.
  final int halfmoveClock;

  /// Fixes the random choices (tests); null means truly random.
  final int? seed;
}

/// The single seam between the app and "a chess brain".
///
/// The game screen and controller only ever talk to this interface. To swap in
/// another engine (for example a Stockfish wrapper) implement it and change
/// one line in `ai_service.dart`; the board, rules and multiplayer code are
/// untouched.
abstract class ChessAiEngine {
  String get name;

  /// Picks a move for [AiRequest.sideToMove], or null when it has no legal
  /// move. Must only return moves that are legal under ChessArena's rules.
  Future<AiMove?> chooseMove(AiRequest request);
}