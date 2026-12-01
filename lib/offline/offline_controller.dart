import 'package:flutter/foundation.dart';

import '../ai/ai_engine.dart';
import '../ai/ai_service.dart';
import '../chess/models.dart';
import 'offline_game.dart';

/// Runs one game against the computer.
///
/// Owns an [OfflineGame] (rules + history) and an [AiService] (the brain) and
/// glues them together: after each of the player's moves it asks the AI for a
/// reply on a background isolate, shows a "thinking" state while it works, and
/// applies the result. Undo and restart cancel any search in flight.
class OfflineGameController extends ChangeNotifier {
  OfflineGameController({
    required this.playerColor,
    required this.difficulty,
    this.initialBoard,
    AiService? ai,
    this.minThinkTime = const Duration(milliseconds: 600),
  }) : _ai = ai ?? AiService() {
    _maybeStartAi(); // the computer opens when the player chose Black
  }

  final PieceColor playerColor;
  final AiDifficulty difficulty;

  /// Custom starting position (White to move); null for the standard start.
  /// Restart returns to this same position.
  final Board? initialBoard;

  /// Even instant replies (the lowest levels) wait this long, so the move doesn't
  /// feel like a glitch and the thinking indicator is actually visible.
  final Duration minThinkTime;

  final AiService _ai;
  late OfflineGame _game = _freshGame();
  bool _thinking = false;
  bool _disposed = false;

  /// Bumped whenever a pending AI result must be thrown away (undo, restart,
  /// dispose). A result is only applied if its token is still current.
  int _token = 0;

  OfflineGame _freshGame() {
    final start = initialBoard;
    return start == null
        ? OfflineGame()
        : OfflineGame.fromPosition(start, PieceColor.white);
  }

  // ---------------------------------------------------------------- state

  OfflineGame get game => _game;
  bool get isThinking => _thinking;
  PieceColor get computerColor => playerColor.opposite;
  String get engineName => _ai.engine.name;

  /// True when the human may move right now.
  bool get isPlayerTurn =>
      !_game.isOver && !_thinking && _game.turn == playerColor;

  /// There is at least one of the player's own moves to take back.
  bool get canUndo => _game.moves.any((m) => m.color == playerColor);

  // -------------------------------------------------------------- actions

  /// Called by the board. Returns true if the move was legal and played.
  bool playerMove(Position from, Position to,
      {PieceType promotion = PieceType.queen}) {
    if (!isPlayerTurn) return false;
    if (!_game.tryMove(from, to, promotion: promotion)) return false;
    _notify();
    _maybeStartAi();
    return true;
  }

  /// Takes back the player's last move — and the computer's reply to it, if
  /// it has already answered — so it is the player's turn again.
  void undo() {
    if (!canUndo) return;
    _token++; // abandon any search in flight
    _thinking = false;
    if (_game.moves.last.color == computerColor) _game.undoPly();
    _game.undoPly();
    _notify();
  }

  /// Starts over with the same colour and difficulty.
  void restart() {
    _token++;
    _thinking = false;
    _game = _freshGame();
    _notify();
    _maybeStartAi();
  }

  // ------------------------------------------------------------------- AI

  void _maybeStartAi() {
    if (_game.isOver || _game.turn != computerColor) return;
    _think();
  }

  Future<void> _think() async {
    final token = ++_token;
    _thinking = true;
    _notify();

    final started = DateTime.now();
    AiMove? move;
    try {
      move = await _ai.chooseMove(AiRequest(
        board: _game.board,
        sideToMove: _game.turn,
        difficulty: difficulty,
        positionCounts: _game.positionCounts,
        halfmoveClock: _game.halfmoveClock,
      ));
    } catch (_) {
      move = null;
    }

    final remaining = minThinkTime - DateTime.now().difference(started);
    if (remaining > Duration.zero) await Future<void>.delayed(remaining);

    if (_disposed || token != _token) return; // undone / restarted meanwhile
    _thinking = false;
    if (move != null) _game.tryMove(move.from, move.to);
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _token++;
    super.dispose();
  }
}
