import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../analysis/analysis_models.dart';
import '../chess/initial_board.dart';
import '../chess/models.dart';
import '../chess/notation.dart';

/// How a saved game was played.
enum GameMode {
  computer('vs Computer'),
  local('Local'),
  lan('Hotspot'),
  online('Online');

  const GameMode(this.label);
  final String label;
}

const _promotionLetters = {
  PieceType.queen: 'q',
  PieceType.rook: 'r',
  PieceType.bishop: 'b',
  PieceType.knight: 'n',
};

/// A finished game kept in the history: who played, how it ended and every
/// move, so it can be reviewed again later.
class SavedGame {
  SavedGame({
    required this.id,
    required this.savedAt,
    required this.mode,
    required this.whiteName,
    required this.blackName,
    required this.winner,
    required this.me,
    required this.moves,
    required this.startCells,
    required this.startTurn,
  });

  /// Snapshot of [game] as played on this device.
  factory SavedGame.fromGame(
    AnalyzableGame game, {
    required GameMode mode,
    PieceColor? me,
  }) {
    final cells = boardToJson(game.startBoard);
    final standard = boardToJson(createInitialBoard());
    return SavedGame(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      savedAt: DateTime.now(),
      mode: mode,
      whiteName: game.whiteName,
      blackName: game.blackName,
      winner: game.winner,
      me: me,
      startCells: _sameCells(cells, standard) ? null : cells,
      startTurn: game.startTurn,
      moves: [
        for (final m in game.moves)
          '${positionToAlgebraic(m.from)}${positionToAlgebraic(m.to)}'
              '${m.promotion == null ? '' : (_promotionLetters[m.promotion] ?? 'q')}',
      ],
    );
  }

  final String id;
  final DateTime savedAt;
  final GameMode mode;
  final String whiteName;
  final String blackName;

  /// Null for a draw.
  final PieceColor? winner;

  /// The side this device's player had; null for pass-and-play.
  final PieceColor? me;

  /// Moves as "e2e4", with a trailing promotion letter ("e7e8q").
  final List<String> moves;

  /// The start position when it was not the standard one (a custom board).
  final List<String>? startCells;
  final PieceColor startTurn;

  /// The game, ready to analyse.
  late final AnalyzableGame game = _toGame();

  String get signature => game.signature;

  int get moveCount => moves.length;

  /// How the game ended for [me] ("Won", "Lost", "Draw"), or by colour when
  /// there is no single player ("White won").
  String get resultLabel {
    final w = winner;
    if (w == null) return 'Draw';
    if (me != null) return w == me ? 'Won' : 'Lost';
    return '${w.label} won';
  }

  AnalyzableGame _toGame() {
    PieceType? promo(String letter) {
      for (final e in _promotionLetters.entries) {
        if (e.value == letter) return e.key;
      }
      return null;
    }

    final cells = startCells;
    return AnalyzableGame(
      startBoard: cells == null ? createInitialBoard() : boardFromJson(cells),
      startTurn: startTurn,
      whiteName: whiteName,
      blackName: blackName,
      winner: winner,
      moves: [
        for (final m in moves)
          GameMove(
            algebraicToPosition(m.substring(0, 2)),
            algebraicToPosition(m.substring(2, 4)),
            promotion: m.length > 4 ? promo(m[4]) : null,
          ),
      ],
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'saved_at': savedAt.millisecondsSinceEpoch,
    'mode': mode.name,
    'white': whiteName,
    'black': blackName,
    'winner': winner?.name,
    'me': me?.name,
    'start': startCells,
    'start_turn': startTurn.name,
    'moves': moves,
  };

  /// Null when the stored entry is malformed (it is skipped, not fatal).
  static SavedGame? tryFromJson(Object? json) {
    try {
      final m = json as Map<String, dynamic>;
      PieceColor? color(Object? v) =>
          v == null ? null : PieceColor.values.byName(v as String);
      final moves = (m['moves'] as List<dynamic>).cast<String>();
      for (final mv in moves) {
        if (mv.length < 4) return null;
        algebraicToPosition(mv.substring(0, 2));
        algebraicToPosition(mv.substring(2, 4));
      }
      final start = (m['start'] as List<dynamic>?)?.cast<String>();
      if (start != null) {
        if (start.length != 64) return null;
        boardFromJson(start); // throws on an unknown code
      }
      return SavedGame(
        id: m['id'] as String,
        savedAt: DateTime.fromMillisecondsSinceEpoch(
          (m['saved_at'] as num).toInt(),
        ),
        mode: GameMode.values.byName(m['mode'] as String),
        whiteName: m['white'] as String,
        blackName: m['black'] as String,
        winner: color(m['winner']),
        me: color(m['me']),
        startCells: start,
        startTurn: color(m['start_turn']) ?? PieceColor.white,
        moves: moves,
      );
    } catch (_) {
      return null;
    }
  }
}

bool _sameCells(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Finished games, kept on this device in SharedPreferences (newest first).
class GameHistoryStore {
  static const _key = 'game_history_v1';

  /// The oldest games are dropped beyond this many.
  static const int maxGames = 100;

  static Future<List<SavedGame>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null) return [];
      final list = (jsonDecode(raw) as List<dynamic>)
          .map(SavedGame.tryFromJson)
          .whereType<SavedGame>()
          .toList();
      list.sort((a, b) => b.savedAt.compareTo(a.savedAt));
      return list;
    } catch (_) {
      return [];
    }
  }

  static Future<void> _write(List<SavedGame> games) async {
    final prefs = await SharedPreferences.getInstance();
    final ok = await prefs.setString(
      _key,
      jsonEncode([for (final g in games) g.toJson()]),
    );
    if (!ok) throw StateError('Could not write game history');
  }

  /// Saves a finished [game]. Returns the saved entry's id (the existing one
  /// if this exact game is already in the history), or null if it was not
  /// saved (not finished, no moves, or storage failed). Never throws.
  static Future<String?> record(
    AnalyzableGame game, {
    required GameMode mode,
    PieceColor? me,
  }) async {
    try {
      if (!game.isOver || game.moves.isEmpty) return null;
      final saved = SavedGame.fromGame(game, mode: mode, me: me);
      final all = await load();
      final existing = all.indexWhere(
        (g) => g.mode == mode && g.signature == saved.signature,
      );
      if (existing >= 0) return all[existing].id;
      all.insert(0, saved);
      if (all.length > maxGames) all.removeRange(maxGames, all.length);
      await _write(all);
      return saved.id;
    } catch (_) {
      return null;
    }
  }

  static Future<void> delete(String id) async {
    final all = await load();
    all.removeWhere((g) => g.id == id);
    await _write(all);
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }
}

/// Keeps one game's history entry in step with the game on screen: saves it
/// the moment the game is over, exactly once, and takes it out again if the
/// game stops being over (an undo, or a reconnect that resumes play), so a
/// game that carried on never appears twice.
///
/// Call [update] after every change to the game; it is cheap when nothing
/// needs to happen.
class HistoryRecorder {
  HistoryRecorder(this.mode);

  final GameMode mode;
  String? _id;
  bool _saving = false;
  bool _wantsSaved = false;

  void update({
    required bool isOver,
    required AnalyzableGame Function() build,
    PieceColor? me,
  }) {
    if (!isOver) {
      _wantsSaved = false;
      final id = _id;
      if (id != null) {
        _id = null;
        _remove(id);
      }
      return;
    }
    _wantsSaved = true;
    if (_id != null || _saving) return;
    final game = build();
    if (game.moves.isEmpty) return;
    _saving = true;
    GameHistoryStore.record(game, mode: mode, me: me).then((id) {
      _saving = false;
      _id = id;
      // The game was un-ended while it was being saved.
      if (!_wantsSaved && id != null) {
        _id = null;
        _remove(id);
      }
    });
  }

  void _remove(String id) {
    GameHistoryStore.delete(id).catchError((Object _) {});
  }
}
