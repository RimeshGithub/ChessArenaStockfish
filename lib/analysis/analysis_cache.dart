import 'analysis_models.dart';
import 'move_class.dart';

/// Remembers the most recent reviews for the life of the app, so reopening a
/// game's review is instant and the game screens can show the move badges.
class AnalysisCache {
  AnalysisCache._();
  static final AnalysisCache instance = AnalysisCache._();

  static const int _capacity = 8;
  final Map<String, GameAnalysis> _entries = {};

  String _key(AnalyzableGame g, AnalysisLevel l) => '${l.name}#${g.signature}';

  GameAnalysis? get(AnalyzableGame game, AnalysisLevel level) =>
      _entries[_key(game, level)];

  /// The deepest review of [game] that has been done, if any.
  GameAnalysis? deepest(AnalyzableGame game) {
    for (final level in AnalysisLevel.values.reversed) {
      final hit = get(game, level);
      if (hit != null) return hit;
    }
    return null;
  }

  void put(GameAnalysis analysis) {
    final key = _key(analysis.game, analysis.level);
    _entries.remove(key);
    _entries[key] = analysis;
    while (_entries.length > _capacity) {
      _entries.remove(_entries.keys.first);
    }
  }
}

/// The classes of an already-analysed [game], one per move, or null if it has
/// not been analysed. Used to show the badges in the in-game move list.
List<MoveClass?>? classesFor(AnalyzableGame game) {
  final a = AnalysisCache.instance.deepest(game);
  if (a == null || a.moves.length != game.moves.length) return null;
  return [for (final m in a.moves) m.cls];
}
