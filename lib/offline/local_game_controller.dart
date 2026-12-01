import 'package:flutter/foundation.dart';

import '../chess/chess_clock.dart';
import '../chess/models.dart';
import '../chess/time_control.dart';
import '../chess/timeout_rules.dart';
import 'offline_game.dart';

/// One game of pass-and-play chess on a single device.
///
/// A thin wrapper over [OfflineGame], so it enforces exactly the same rules
/// as every other mode (legal moves, check, checkmate, stalemate, the draw
/// rules) and gets undo for free.
///
/// Pass a [timeControl] for a timed game: White's clock starts immediately,
/// the clocks swap on every legal move, and a player who runs out of time
/// loses (or draws, if the opponent could never mate). Without one the game
/// is the untimed classical mode and [clock] is null.
class LocalGameController extends ChangeNotifier {
  LocalGameController({
    this.timeControl,
    this.initialBoard,
    this.countdownSeconds = 0,
    int Function()? nowMs,
  }) : _nowMs = nowMs {
    _begin();
  }

  final TimeControl? timeControl;

  /// Custom starting position (White to move); null for the standard start.
  /// Restart returns to this same position.
  final Board? initialBoard;
  final int Function()? _nowMs;

  /// Seconds of "get ready" before every game (and restart) begins. During
  /// it no move can be made and the clocks stay stopped. 0 = start at once.
  final int countdownSeconds;

  final Stopwatch _sw = Stopwatch()..start();
  int _now() => (_nowMs ?? () => _sw.elapsedMilliseconds)();
  int? _countdownEndsAt;

  late OfflineGame _game;
  ChessClock? _clock;

  /// Clock readings from just before each move, so undo can restore them.
  final List<ClockSnapshot> _clockHistory = [];

  PieceColor? _flagged;
  bool _timeoutIsDraw = false;
  bool _userPaused = false;

  OfflineGame get game => _game;

  /// The player whose move it is.
  PieceColor get turn => _game.turn;

  /// True until the pre-game countdown has run out.
  bool get isCountingDown => _countdownEndsAt != null;

  /// Whole seconds left in the countdown, counting down from
  /// [countdownSeconds] to 1; 0 when it isn't running.
  int get countdownLeft {
    final end = _countdownEndsAt;
    if (end == null) return 0;
    final ms = end - _now();
    return ms <= 0 ? 0 : (ms + 999) ~/ 1000;
  }

  /// Ends the countdown once its time is up and starts White's clock. Call
  /// this regularly (the screen does). Returns true if the game just began.
  bool tickCountdown() {
    final end = _countdownEndsAt;
    if (end == null || _now() < end) return false;
    _countdownEndsAt = null;
    _clock?.start();
    notifyListeners();
    return true;
  }

  bool get canUndo => _game.moves.isNotEmpty;

  bool get isTimed => timeControl != null;

  /// Null in untimed games.
  ChessClock? get clock => _clock;

  /// Who ran out of time, if anyone.
  PieceColor? get timedOut => _flagged;

  bool get timeoutIsDraw => _timeoutIsDraw;

  /// True once the game has ended for any reason, including the clock.
  bool get isOver => _game.isOver || _flagged != null;

  /// The winner, accounting for timeouts; null for a draw or a live game.
  PieceColor? get winner {
    if (_flagged != null) return _timeoutIsDraw ? null : _flagged!.opposite;
    return _game.winner;
  }

  /// True while the players have paused the clocks.
  bool get isPaused => _userPaused && !isOver;

  void _begin() {
    final start = initialBoard;
    _game = start == null
        ? OfflineGame()
        : OfflineGame.fromPosition(start, PieceColor.white);
    _flagged = null;
    _timeoutIsDraw = false;
    _userPaused = false;
    _clockHistory.clear();
    final tc = timeControl;
    _clock = tc == null ? null : ChessClock(tc, nowMs: _nowMs);
    if (countdownSeconds > 0) {
      _countdownEndsAt = _now() + countdownSeconds * 1000;
    } else {
      _countdownEndsAt = null;
      _clock?.start();
    }
  }

  /// Plays a move for the side to move. Returns false if it was illegal, the
  /// game is over or paused, or the mover's time had already run out.
  bool move(Position from, Position to,
      {PieceType promotion = PieceType.queen}) {
    if (isOver || _userPaused || isCountingDown) return false;

    final clock = _clock;
    if (clock != null && clock.flagged != null) {
      checkTimeout();
      return false;
    }

    final before = clock?.snapshot();
    if (!_game.tryMove(from, to, promotion: promotion)) return false;

    if (clock != null) {
      if (!clock.completeMove()) {
        // Ran out of time in the instant between the check and the move.
        _game.undoPly();
        checkTimeout();
        return false;
      }
      _clockHistory.add(before!);
      if (_game.isOver) clock.pause();
    }
    notifyListeners();
    return true;
  }

  /// Takes back the last move (whichever player made it), restoring the
  /// clocks to how they were before it. This also reopens a game that ended
  /// on time.
  void undo() {
    if (!_game.undoPly()) return;
    final clock = _clock;
    if (clock != null) {
      if (_clockHistory.isNotEmpty) {
        clock.restore(_clockHistory.removeLast());
      }
      _flagged = null;
      _timeoutIsDraw = false;
      if (!_userPaused) clock.start();
    }
    notifyListeners();
  }

  void restart() {
    _begin();
    notifyListeners();
  }

  // ------------------------------------------------------------- the clock

  /// Pauses both clocks (and blocks moves) until [resume]. No-op when untimed
  /// or already over.
  void pause() {
    final clock = _clock;
    if (clock == null || isOver || _userPaused || isCountingDown) return;
    _userPaused = true;
    clock.pause();
    notifyListeners();
  }

  void resume() {
    final clock = _clock;
    if (clock == null || !_userPaused) return;
    _userPaused = false;
    if (!isOver) clock.start();
    notifyListeners();
  }

  /// Ends the game if the running clock has hit zero. Call this regularly
  /// (the screen does so ~5 times a second). Returns true if it just ended.
  bool checkTimeout() {
    final clock = _clock;
    if (clock == null || isOver) return false;
    final flagged = clock.flagged;
    if (flagged == null) return false;
    clock.pause();
    _flagged = flagged;
    _timeoutIsDraw = timeoutWinner(_game.board, flagged) == null;
    notifyListeners();
    return true;
  }
}
