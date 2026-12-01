import 'dart:async';

import '../position_analysis.dart' show kMateScore;
import 'uci_transport.dart';

/// One `info ... score ... pv ...` line from the engine.
class UciInfo {
  const UciInfo({
    required this.multiPv,
    required this.depth,
    required this.nodes,
    required this.pv,
    this.cp,
    this.mate,
    this.isBound = false,
  });

  /// 1 = best line, 2 = second best, ... (always 1 without MultiPV).
  final int multiPv;
  final int depth;
  final int nodes;

  /// Centipawns from the side to move's point of view (null for a mate score).
  final int? cp;

  /// Moves to mate: positive when the side to move mates, negative when it is
  /// being mated (null for a centipawn score).
  final int? mate;

  /// The principal variation in UCI notation (`e2e4 e7e5 ...`).
  final List<String> pv;

  /// True for a `lowerbound` / `upperbound` score: the engine had not settled
  /// on the value yet (a fail-high / fail-low during the search).
  final bool isBound;

  /// The score in ChessArena's convention (see `isMateScore` / `mateMoves`):
  /// centipawns, or `±(kMateScore - plies)` for a forced mate.
  int get score => uciScoreToApp(cp: cp, mate: mate);

  @override
  String toString() => 'UciInfo(pv$multiPv d$depth '
      '${mate != null ? 'mate $mate' : 'cp $cp'} ${pv.take(3).join(' ')})';
}

/// Converts a UCI score into ChessArena's convention.
///
/// `score mate N` counts *moves*; ChessArena counts plies from the root: mating
/// on your Nth move is `2N - 1` plies away, being mated after your Nth move is
/// `2N` plies away. `mate 0` means the side to move *is* checkmated.
int uciScoreToApp({int? cp, int? mate}) {
  if (mate != null) {
    if (mate > 0) return kMateScore - (2 * mate - 1);
    if (mate == 0) return -kMateScore;
    return -(kMateScore - 2 * (-mate));
  }
  return cp ?? 0;
}

/// Parses an engine output line. Returns null for anything that carries no
/// score and move: `info string`, `currmove` progress, malformed lines.
///
/// Scores flagged `lowerbound` / `upperbound` are returned with
/// [UciInfo.isBound] set; [UciSession] only uses them when no exact score
/// for that line ever arrived.
UciInfo? parseUciInfo(String line) {
  if (!line.startsWith('info ')) return null;
  final t = line.split(RegExp(r'\s+'));
  if (t.length > 1 && t[1] == 'string') return null;

  var multiPv = 1;
  var depth = 0;
  var nodes = 0;
  int? cp;
  int? mate;
  var bounded = false;
  var pv = const <String>[];

  try {
    for (var i = 1; i < t.length; i++) {
      switch (t[i]) {
        case 'multipv':
          multiPv = int.tryParse(t[++i]) ?? 1;
        case 'depth':
          depth = int.tryParse(t[++i]) ?? 0;
        case 'nodes':
          nodes = int.tryParse(t[++i]) ?? 0;
        case 'score':
          final kind = t[++i];
          final value = int.tryParse(t[++i]);
          if (kind == 'cp') cp = value;
          if (kind == 'mate') mate = value;
        case 'lowerbound' || 'upperbound':
          bounded = true;
        case 'pv':
          pv = t.sublist(i + 1);
          i = t.length;
      }
    }
  } on RangeError {
    return null; // truncated line
  }
  if ((cp == null && mate == null) || pv.isEmpty) return null;
  return UciInfo(
    multiPv: multiPv,
    depth: depth,
    nodes: nodes,
    pv: pv,
    cp: cp,
    mate: mate,
    isBound: bounded,
  );
}

/// What a finished search reported.
class UciSearchResult {
  const UciSearchResult({required this.bestMove, required this.lines});

  /// The engine's chosen move (`e2e4`, `e7e8q`), or null for `bestmove (none)`.
  final String? bestMove;

  /// The latest exact line for each MultiPV index (1 = best).
  final Map<int, UciInfo> lines;

  UciInfo? get best => lines[1];
}

/// A UCI conversation: handshake, options, and searches.
///
/// Searches are **serialised** — a second call waits for the first — because
/// there is one engine and one stdin. Options are only sent when they differ
/// from what the engine already has, so alternating between "play" and
/// "analyse" settings costs a few messages, not a hash-table reallocation per
/// move.
class UciSession {
  UciSession(this._transport) {
    _sub = _transport.lines.listen(_onLine, onDone: _onDone);
  }

  final UciTransport _transport;
  late final StreamSubscription<String> _sub;

  /// The engine's self-reported name (`id name ...`), once known.
  String? engineName;

  final Map<String, String> _options = {};
  Future<void> _tail = Future.value();
  bool _initialised = false;
  bool _dead = false;

  // ---- what we are currently waiting for (at most one of each at a time) ----
  Completer<void>? _waiter;
  String? _waitToken;

  Completer<String?>? _bestMove;
  Map<int, UciInfo>? _collected;
  bool _searching = false;

  /// True once the engine exited or stopped answering. The session cannot be
  /// revived; build a new one.
  bool get isDead => _dead;

  /// True while a search is running.
  bool get isSearching => _searching;

  // ------------------------------------------------------------- reading

  void _onLine(String line) {
    if (line.startsWith('id name ')) {
      engineName = line.substring(8).trim();
      return;
    }
    final token = _waitToken;
    if (token != null && (line == token || line.startsWith('$token '))) {
      _waitToken = null;
      _waiter?.complete();
      return;
    }
    final collected = _collected;
    if (collected != null && line.startsWith('info ')) {
      final info = parseUciInfo(line);
      if (info == null) return;
      // An exact score always wins; a bound only fills a gap (or replaces an
      // older bound) so that an unfinished iteration never beats a settled one.
      final known = collected[info.multiPv];
      if (!info.isBound || known == null || known.isBound) {
        collected[info.multiPv] = info;
      }
      return;
    }
    if (line.startsWith('bestmove')) {
      final parts = line.split(RegExp(r'\s+'));
      final move = parts.length > 1 && parts[1] != '(none)' ? parts[1] : null;
      final pending = _bestMove;
      if (pending != null && !pending.isCompleted) pending.complete(move);
    }
  }

  void _onDone() {
    _dead = true;
    const error = UciException('The engine exited unexpectedly');
    final w = _waiter;
    if (w != null && !w.isCompleted) w.completeError(error);
    final b = _bestMove;
    if (b != null && !b.isCompleted) b.completeError(error);
  }

  // ------------------------------------------------------------- helpers

  Future<void> _await(String token, Duration timeout) async {
    final done = Completer<void>();
    _waiter = done;
    _waitToken = token;
    try {
      await done.future.timeout(timeout);
    } on TimeoutException {
      _waitToken = null;
      _dead = true;
      throw UciException('The engine did not answer "$token" in time');
    } finally {
      _waiter = null;
    }
  }

  Future<void> _isReady() async {
    final reply = _await('readyok', const Duration(seconds: 15));
    _transport.send('isready');
    await reply;
  }

  Future<T> _enqueue<T>(Future<T> Function() job) {
    final done = Completer<T>();
    _tail = _tail.then((_) async {
      try {
        done.complete(await job());
      } on Object catch (e, s) {
        done.completeError(e, s);
      }
    });
    return done.future;
  }

  Future<void> _ensureInitialised() async {
    if (_dead) throw const UciException('The engine is not running');
    if (_initialised) return;
    final reply = _await('uciok', const Duration(seconds: 20));
    _transport.send('uci');
    await reply;
    await _isReady();
    _initialised = true;
  }

  Future<void> _applyOptions(Map<String, String> wanted) async {
    var changed = false;
    wanted.forEach((name, value) {
      if (_options[name] == value) return;
      _transport.send('setoption name $name value $value');
      _options[name] = value;
      changed = true;
    });
    if (changed) await _isReady();
  }

  // -------------------------------------------------------------- public

  /// Runs the handshake now (otherwise it happens on the first search).
  Future<void> start() => _enqueue(_ensureInitialised);

  /// Asks a running search to finish early. It still reports a (shallower)
  /// best move, so the waiting caller completes normally. No-op when idle.
  void stopSearch() {
    if (_searching && !_dead) _transport.send('stop');
  }

  /// Searches [fen].
  ///
  /// [go] is the part after `go` (`movetime 500`, `nodes 200000`, `depth 12`).
  /// [searchMoves] restricts the root to those UCI moves. [options] are UCI
  /// option names and values to apply first; [multiPv] is how many lines to
  /// report. [newGame] clears the engine's memory (hash, history) first, which
  /// makes a node-limited search give the same answer every time.
  ///
  /// Throws [UciException] (or [TimeoutException]) if the engine misbehaves.
  Future<UciSearchResult> search({
    required String fen,
    required String go,
    List<String> searchMoves = const [],
    int multiPv = 1,
    Map<String, String> options = const {},
    bool newGame = false,
    Duration timeout = const Duration(seconds: 60),
  }) {
    return _enqueue(() async {
      await _ensureInitialised();
      await _applyOptions({...options, 'MultiPV': '$multiPv'});
      if (newGame) {
        _transport.send('ucinewgame');
        await _isReady();
      }
      _transport.send('position fen $fen');

      final collected = <int, UciInfo>{};
      final best = Completer<String?>();
      _collected = collected;
      _bestMove = best;
      _searching = true;
      // `searchmoves` swallows the rest of the line, so it must come last.
      _transport.send(
        searchMoves.isEmpty
            ? 'go $go'
            : 'go $go searchmoves ${searchMoves.join(' ')}',
      );

      try {
        final move = await best.future.timeout(timeout);
        return UciSearchResult(
          bestMove: move,
          lines: Map.unmodifiable(collected),
        );
      } on TimeoutException {
        // Make the engine stop and swallow its late `bestmove`, otherwise it
        // would be mistaken for the answer to the next search.
        _transport.send('stop');
        try {
          await best.future.timeout(const Duration(seconds: 3));
        } on Object {
          _dead = true; // it will not even stop: give up on this engine
        }
        throw TimeoutException('The engine took too long', timeout);
      } finally {
        _searching = false;
        _collected = null;
        _bestMove = null;
      }
    });
  }

  /// Quits the engine and releases the transport.
  Future<void> dispose() async {
    if (!_dead) {
      _transport.send('quit');
    }
    _dead = true;
    await _sub.cancel();
    await _transport.dispose();
  }
}
