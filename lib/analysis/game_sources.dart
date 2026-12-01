import '../chess/models.dart';
import '../chess/notation.dart';
import '../offline/offline_game.dart';
import '../services/models.dart' show MoveRecord;
import 'analysis_models.dart';

/// Builds an [AnalyzableGame] from a local game ([OfflineGame] is shared by
/// the computer, pass-and-play and Wi-Fi modes).
///
/// [winner] / [isOver] let the caller account for endings the rules engine
/// does not know about (a flagged clock, a resignation); by default they come
/// from the game itself.
AnalyzableGame analyzableFromOffline(
  OfflineGame game, {
  String whiteName = 'White',
  String blackName = 'Black',
  PieceColor? winner,
  bool? isOver,
}) {
  return AnalyzableGame(
    startBoard: game.startBoard,
    startTurn: game.startTurn,
    moves: [
      for (final m in game.moves)
        GameMove(m.from, m.to, promotion: m.promotion),
    ],
    whiteName: whiteName,
    blackName: blackName,
    winner: winner ?? game.winner,
    isOver: isOver ?? game.isOver,
  );
}

/// Builds an [AnalyzableGame] from an online game's move records. The start
/// position is [initialBoard], or the normal start when null.
AnalyzableGame analyzableFromRecords({
  required Board startBoard,
  required List<MoveRecord> moves,
  String whiteName = 'White',
  String blackName = 'Black',
  PieceColor? winner,
  bool isOver = true,
}) {
  return AnalyzableGame(
    startBoard: startBoard,
    moves: [
      for (final m in moves)
        GameMove(
          algebraicToPosition(m.from),
          algebraicToPosition(m.to),
          promotion: m.promotion,
        ),
    ],
    whiteName: whiteName,
    blackName: blackName,
    winner: winner,
    isOver: isOver,
  );
}
