import 'models.dart';
import 'time_control.dart';

int _monotonicNow() => _stopwatch.elapsedMilliseconds;
final Stopwatch _stopwatch = Stopwatch()..start();

/// Frozen clock readings, used for undo.
class ClockSnapshot {
  const ClockSnapshot(this.whiteMs, this.blackMs, this.turn);
  final int whiteMs;
  final int blackMs;
  final PieceColor turn;
}

/// A two-sided chess clock with Fischer increment.
///
/// Pure Dart and driven by a monotonic time source (a [Stopwatch] by
/// default), so it is unaffected by wall-clock changes and can be tested with
/// a fake [nowMs]. Only the side to move ever counts down. The clock stores
/// the time banked at the last event plus the instant it was last anchored;
/// [remainingMs] derives the live value, so no ticker is needed to keep it
/// correct — widgets just poll it for display.
class ChessClock {
  ChessClock(this.control, {int Function()? nowMs})
      : _now = nowMs ?? _monotonicNow,
        _white = control.initialMs,
        _black = control.initialMs;

  final TimeControl control;
  final int Function() _now;

  int _white;
  int _black;
  PieceColor _turn = PieceColor.white;
  bool _running = false;
  int _anchor = 0;

  PieceColor get turn => _turn;
  bool get isRunning => _running;

  int _banked(PieceColor c) => c == PieceColor.white ? _white : _black;

  void _setBanked(PieceColor c, int ms) {
    if (c == PieceColor.white) {
      _white = ms;
    } else {
      _black = ms;
    }
  }

  /// Live time left for [c]; only the side to move is counting down.
  int remainingMs(PieceColor c) {
    final base = _banked(c);
    if (_running && c == _turn) {
      final left = base - (_now() - _anchor);
      return left < 0 ? 0 : left;
    }
    return base;
  }

  /// The side whose time has run out, or null.
  PieceColor? get flagged => remainingMs(_turn) <= 0 ? _turn : null;

  /// Starts (or resumes) the side-to-move's clock.
  void start() {
    if (_running) return;
    _anchor = _now();
    _running = true;
  }

  /// Stops all clocks, banking the time used so far.
  void pause() {
    if (!_running) return;
    _setBanked(_turn, remainingMs(_turn));
    _running = false;
  }

  /// The side to move has completed a legal move: bank their remaining time,
  /// add the increment, and hand over to the opponent immediately.
  ///
  /// Returns false (leaving the turn unchanged and the clock stopped) if the
  /// mover had already run out of time — the move must then not be played.
  bool completeMove() {
    final left = remainingMs(_turn);
    if (left <= 0) {
      _setBanked(_turn, 0);
      _running = false;
      return false;
    }
    _setBanked(_turn, left + control.incrementMs);
    _turn = _turn.opposite;
    _anchor = _now();
    return true;
  }

  ClockSnapshot snapshot() {
    return ClockSnapshot(
      remainingMs(PieceColor.white),
      remainingMs(PieceColor.black),
      _turn,
    );
  }

  /// Restores [s] and leaves the clock stopped; call [start] to run it.
  void restore(ClockSnapshot s) {
    _white = s.whiteMs;
    _black = s.blackMs;
    _turn = s.turn;
    _running = false;
  }

  /// Overwrites the clock from an authoritative source (the server).
  void sync({
    required int whiteMs,
    required int blackMs,
    required PieceColor turn,
    required bool running,
  }) {
    _white = whiteMs < 0 ? 0 : whiteMs;
    _black = blackMs < 0 ? 0 : blackMs;
    _turn = turn;
    _running = running;
    _anchor = _now();
  }
}
