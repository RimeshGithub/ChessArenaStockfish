import 'dart:async';

import 'package:flutter/material.dart';

import '../widgets/appearance_sheet.dart';
import '../chess/chess_clock.dart';
import '../chess/models.dart';
import '../analysis/analysis_cache.dart';
import '../analysis/analysis_models.dart';
import '../analysis/game_sources.dart';
import '../analysis/move_class.dart';
import '../chess/initial_board.dart';
import '../chess/move_validation.dart';
import '../chess/notation.dart';
import '../services/active_game_tracker.dart';
import '../services/game_repository.dart';
import '../services/game_history_store.dart';
import '../services/models.dart';
import '../theme/app_theme.dart';
import '../theme/board_theme.dart';
import '../widgets/analyze_game_button.dart';
import '../widgets/chess_board.dart';
import '../widgets/clock_display.dart';
import '../widgets/game_info_card.dart';
import '../widgets/glass_card.dart';
import '../widgets/move_history.dart';
import '../widgets/player_bar.dart';
import '../widgets/start_countdown_overlay.dart';

class GameScreen extends StatefulWidget {
  const GameScreen({super.key, required this.gameId, required this.playerName});

  final String gameId;
  final String playerName;

  @override
  State<GameScreen> createState() => _GameScreenState();
}

class _GameScreenState extends State<GameScreen> with WidgetsBindingObserver {
  final _repo = GameRepository();

  GameData? _game;
  List<MoveRecord> _moves = const [];
  bool _loading = true;
  bool _loadFailed = false;
  bool _gone = false; // row vanished while the game was still running
  bool _submitting = false;

  bool _isCheck = false;
  bool _isCheckmate = false;
  bool _isStalemate = false;
  String? _statusSignature;

  StreamSubscription<GameData?>? _gameSub;
  StreamSubscription<List<MoveRecord>>? _movesSub;
  GameData? _serverGame; // last state confirmed by Firestore

  // ---- timed games
  //
  // Firestore stores each side's time *as of the last move*. Every client
  // anchors a local [ChessClock] to that value when the move arrives, so the
  // live countdown needs no writes (and no per-second traffic). The player who
  // moves reports their own remaining time (increment included) with the move.
  ChessClock? _clock;
  String? _clockSig;
  Timer? _ticker;
  bool _flagging = false;
  DateTime? _lastFlagTry;

  // ---- presence (disconnect detection)
  //
  // While a game is live each player's client pings `<color>_seen_at` every
  // few seconds. If the opponent's ping stops changing for a long time, we ask
  // the repository to award us the game; it re-checks everything against
  // server timestamps before accepting (see claimDisconnectWin).
  Timer? _presenceTimer;
  String? _oppSeenSig;
  DateTime _oppSeenChangedAt = DateTime.now();
  DateTime? _lastDisconnectTry;
  bool _claimingDisconnect = false;

  // What the name plates show. We count ourselves offline when our own
  // presence pings stop being acknowledged by the server; the opponent when
  // their ping stops changing. (If *we* are offline we can't tell about them,
  // so their status is hidden rather than guessed.)
  Timer? _statusTimer;
  DateTime _lastPingAck = DateTime.now();
  bool _meOnline = true;
  bool? _oppOnline; // null = unknown / not shown
  int _oppSecondsLeft = kDisconnectGraceSeconds;
  static const _offlineAfter = Duration(seconds: kPresenceIntervalSeconds * 2 + 5);

  // ---- pre-game countdown
  //
  // Both players' screens count down locally when they first see the game
  // live at move 0. Moves are blocked and the clocks stay stopped until it
  // ends, then the clocks are anchored again.
  DateTime? _countdownEnd;
  bool _countdownHandled = false;

  bool get _isCountingDown => _countdownEnd != null;

  // ------------------------------------------------------------- derived

  PieceColor get _playerColor {
    final g = _game;
    if (g == null) return PieceColor.white;
    if (widget.playerName == g.whitePlayerName) return PieceColor.white;
    if (widget.playerName == g.blackPlayerName) return PieceColor.black;
    return PieceColor.white; // spectators view from White's side
  }

  bool get _isParticipant {
    final g = _game;
    return g != null &&
        (widget.playerName == g.whitePlayerName ||
            widget.playerName == g.blackPlayerName);
  }

  bool get _isActive => _game?.status == GameStatus.active;

  // ----------------------------------------------------------- lifecycle

  bool _piecesPreloaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_piecesPreloaded) return;
    _piecesPreloaded = true;
    // Decode piece images while "Loading game..." is showing.
    unawaited(preloadPieceImages(MediaQuery.devicePixelRatioOf(context)));
  }

  @override
  void initState() {
    super.initState();
    _gameSub = _repo.watchGame(widget.gameId).listen(
      _onGameSnapshot,
      onError: (Object _) {
        if (!mounted || _game != null) return;
        setState(() {
          _loading = false;
          _loadFailed = true;
        });
      },
    );
    _movesSub = _repo.watchMoves(widget.gameId).listen(
      (m) {
        if (!mounted) return;
        // When the other player leaves a finished game, the move history is
        // deleted from the server. Keep our copy so the history and the game
        // review stay available for as long as this screen is open.
        if (m.isEmpty && _moves.isNotEmpty && (_game?.status.isOver ?? false)) {
          return;
        }
        setState(() => _moves = m);
        _recordHistory();
      },
      onError: (Object _) {},
    );
    ActiveGameTracker.register(_forfeitOnAppClose);
    WidgetsBinding.instance.addObserver(this);
    _ticker = Timer.periodic(const Duration(milliseconds: 250), (_) => _onTick());
    _presenceTimer = Timer.periodic(
      const Duration(seconds: kPresenceIntervalSeconds),
      (_) => _presenceTick(),
    );
    _statusTimer =
        Timer.periodic(const Duration(seconds: 1), (_) => _refreshStatus());
  }

  /// Sends a presence ping and remembers when the server last acknowledged
  /// one (the future only completes once the server has it).
  void _ping(String gameId, PieceColor me) {
    _repo.pingPresence(gameId, me).then((_) {
      _lastPingAck = DateTime.now();
    }).catchError((_) {});
  }

  void _refreshStatus() {
    if (!mounted) return;
    final g = _game;
    final live = g != null &&
        g.status == GameStatus.active &&
        _isParticipant &&
        !_gone;
    final now = DateTime.now();
    final meOnline = now.difference(_lastPingAck) < _offlineAfter;
    final quiet = now.difference(_oppSeenChangedAt);
    final bool? oppOnline = (!live || !meOnline) ? null : quiet < _offlineAfter;
    final left = (kDisconnectGraceSeconds - quiet.inSeconds)
        .clamp(0, kDisconnectGraceSeconds);
    final changed = meOnline != _meOnline ||
        oppOnline != _oppOnline ||
        (oppOnline == false && left != _oppSecondsLeft);
    if (!changed) return;
    setState(() {
      _meOnline = meOnline;
      _oppOnline = oppOnline;
      _oppSecondsLeft = left;
    });
  }

  /// Reports that we're still here and, if the opponent has gone quiet for
  /// too long, claims the win.
  void _presenceTick({bool mayClaim = true}) {
    final g = _game;
    if (!mounted || g == null || _gone) return;
    if (g.status != GameStatus.active || !_isParticipant) return;

    final me = _playerColor;
    _ping(g.id, me);
    if (!mayClaim) return;

    final quietFor = DateTime.now().difference(_oppSeenChangedAt);
    if (quietFor < const Duration(seconds: kDisconnectGraceSeconds)) return;
    if (_claimingDisconnect) return;
    final last = _lastDisconnectTry;
    if (last != null &&
        DateTime.now().difference(last) <
            const Duration(seconds: kPresenceIntervalSeconds)) {
      return;
    }
    _claimDisconnectWin(g, me);
  }

  Future<void> _claimDisconnectWin(GameData g, PieceColor me) async {
    _claimingDisconnect = true;
    _lastDisconnectTry = DateTime.now();
    try {
      final opponent =
          me == PieceColor.white ? g.blackPlayerName : g.whitePlayerName;
      final ok = await _repo.claimDisconnectWin(
        gameId: g.id,
        me: me,
        opponentName: opponent ?? 'Opponent',
      );
      if (ok) _scheduleDelete(g.id);
    } catch (_) {
      // Offline ourselves, or contention: the next tick tries again.
    } finally {
      _claimingDisconnect = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The clocks keep running while the app is in the background (they're
    // monotonic and the opponent's clock doesn't wait either), so on return
    // just re-check whether anyone ran out of time meanwhile.
    if (state == AppLifecycleState.resumed) {
      _onTick();
      // Tell the opponent we're back right away, before they give up on us.
      // And give *them* the same courtesy: we may have been away too, so
      // restart our "has the opponent gone quiet?" timer instead of judging
      // them on what we missed while suspended.
      _oppSeenChangedAt = DateTime.now();
      _presenceTick(mayClaim: false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    _presenceTimer?.cancel();
    _statusTimer?.cancel();
    _gameSub?.cancel();
    _movesSub?.cancel();
    ActiveGameTracker.unregister();
    super.dispose();
  }

  Future<void> _forfeitOnAppClose() async {
    final g = _game;
    if (g == null || !_isActive || !_isParticipant) return;
    await _repo.resign(
      gameId: g.id,
      playerName: widget.playerName,
      opponent: _playerColor.opposite,
    );
  }

  // ---------------------------------------------------------------- data

  void _onGameSnapshot(GameData? g) {
    if (!mounted) return;
    if (g == null) {
      if (_game == null) {
        setState(() {
          _loading = false;
          _loadFailed = true;
        });
      } else if (!_game!.status.isOver && !_gone) {
        // Deleted while still running (e.g. the opponent's app was closed).
        setState(() => _gone = true);
      }
      return;
    }
    _apply(g);
  }

  /// Drops an optimistic move and shows the last server-confirmed state.
  void _revertToServer() {
    final g = _serverGame;
    if (g == null) return;
    _statusSignature = null;
    _clockSig = null; // re-anchor the clocks to the server's values
    _apply(g);
  }

  String _signature(GameData g) {
    final b = StringBuffer(g.currentTurn.name);
    for (final row in g.board) {
      for (final p in row) {
        b.write(p == null ? '.' : '${p.color.name[0]}${p.type.name[0]}');
      }
    }
    return b.toString();
  }

  String _clockSigOf(GameData g) =>
      '${g.ply}|${g.status.name}|${g.whiteTimeMs}|${g.blackTimeMs}|'
      '${g.currentTurn.name}';

  /// Re-anchors the local clock whenever the server's clock state changes.
  void _syncClock(GameData g) {
    final tc = g.timeControl;
    if (tc == null) return;
    final clock = _clock ??= ChessClock(tc);
    final sig = _clockSigOf(g);
    if (sig == _clockSig) return;
    _clockSig = sig;
    clock.sync(
      whiteMs: g.whiteTimeMs ?? tc.initialMs,
      blackMs: g.blackTimeMs ?? tc.initialMs,
      turn: g.currentTurn,
      // Clocks only run while the game is live (not while waiting for an
      // opponent, and not once it has ended).
      running: g.status == GameStatus.active && !_isCountingDown,
    );
  }

  void _onTick() {
    if (_countdownEnd != null && mounted) {
      if (DateTime.now().isBefore(_countdownEnd!)) {
        setState(() {}); // refresh the number
      } else {
        setState(() {
          _countdownEnd = null;
          _clockSig = null; // start the clocks now
          if (_game != null) _syncClock(_game!);
        });
      }
      return;
    }
    final g = _game;
    final clock = _clock;
    if (!mounted || g == null || clock == null) return;
    if (g.status != GameStatus.active || _gone || !_isParticipant) return;
    final flagged = clock.flagged;
    if (flagged == null || _flagging) return;
    // If the claim fails (offline, stale) try again shortly.
    final last = _lastFlagTry;
    if (last != null &&
        DateTime.now().difference(last) < const Duration(seconds: 3)) {
      return;
    }
    _claimTimeout(g, flagged);
  }

  /// Either player's client may report a flag fall; the transaction in the
  /// repository lets exactly one claim through.
  Future<void> _claimTimeout(GameData g, PieceColor flagged) async {
    _flagging = true;
    _lastFlagTry = DateTime.now();
    try {
      final ok = await _repo.flagTimeout(
        gameId: g.id,
        flagged: flagged,
        expectedPly: g.ply,
      );
      if (ok) _scheduleDelete(g.id);
    } catch (_) {
      // Offline or contention: _onTick retries.
    } finally {
      _flagging = false;
    }
  }

  /// Remembers when we last saw the opponent's presence change.
  void _trackOpponentPresence(GameData g) {
    if (g.status != GameStatus.active) return;
    // Work from [g] itself: _game is not assigned yet on the first snapshot.
    final PieceColor me;
    if (widget.playerName == g.whitePlayerName) {
      me = PieceColor.white;
    } else if (widget.playerName == g.blackPlayerName) {
      me = PieceColor.black;
    } else {
      return; // spectators don't take part in presence
    }
    // A move also proves the opponent is there, so fold the move counter in.
    final sig = '${g.seenAt(me.opposite)?.millisecondsSinceEpoch}|${g.ply}';
    final first = _oppSeenSig == null;
    if (sig != _oppSeenSig) {
      _oppSeenSig = sig;
      _oppSeenChangedAt = DateTime.now();
    }
    if (first) {
      // First sight of the live game: announce ourselves straight away.
      _ping(g.id, me);
    }
  }

  void _apply(GameData g) {
    if (!mounted) return;
    _serverGame = g;
    if (!_countdownHandled && g.status == GameStatus.active) {
      // First time this screen sees the game live: a fresh game gets the
      // countdown, one already in progress (rejoining) does not.
      _countdownHandled = true;
      if (g.ply == 0) {
        _countdownEnd = DateTime.now()
            .add(const Duration(seconds: kStartCountdownSeconds));
      }
    }
    _syncClock(g);
    _trackOpponentPresence(g);
    final sig = _signature(g);
    setState(() {
      _game = g;
      _loading = false;
      _loadFailed = false;
      if (sig != _statusSignature) {
        _statusSignature = sig;
        _isCheck = isKingInCheck(g.board, g.currentTurn);
        _isCheckmate = isCheckmate(g.board, g.currentTurn);
        _isStalemate = isStalemate(g.board, g.currentTurn);
      }
    });
    _recordHistory();
  }

  bool _historyRequested = false;

  /// Saves a finished game to the history once its full move list is here.
  void _recordHistory() {
    if (_historyRequested || !_canAnalyze || !_isParticipant) return;
    _historyRequested = true;
    unawaited(GameHistoryStore.record(
      _analyzable(),
      mode: GameMode.online,
      me: _playerColor,
    ));
  }

  // --------------------------------------------------------------- moves

  Future<void> _handleMove(
    Position from,
    Position to,
    PieceType? promotion,
  ) async {
    final g = _game;
    if (g == null || _submitting || _isCountingDown) return;
    if (g.status != GameStatus.active || g.currentTurn != _playerColor) return;

    final piece = g.board[from.row][from.col];
    if (piece == null) return;

    // Timed: the mover's clock stops and the increment is added now. If it
    // had already hit zero the move doesn't count — flag the player instead.
    final clock = _clock;
    if (clock != null && !clock.completeMove()) {
      _lastFlagTry = null;
      _onTick();
      return;
    }

    final captured = g.board[to.row][to.col];
    // Handles castling (the rook jumps too), pawn promotion (to the piece the
    // player picked) and the hasMoved flags that decide castling rights.
    final promoted = isPromotionMove(g.board, from, to)
        ? (promotion ?? PieceType.queen)
        : null;
    final newBoard = applyMove(g.board, from, to,
        promotion: promoted ?? PieceType.queen);

    final next = g.currentTurn.opposite;
    final nextCheck = isKingInCheck(newBoard, next);
    final nextMate = isCheckmate(newBoard, next);
    final nextStale = isStalemate(newBoard, next);

    var status = GameStatus.active;
    String? winner;
    if (nextMate) {
      status = GameStatus.checkmate;
      winner = g.currentTurn.name;
    } else if (nextStale) {
      status = GameStatus.stalemate;
      winner = 'draw';
    }

    if (clock != null && status != GameStatus.active) clock.pause();
    final whiteMs = clock?.remainingMs(PieceColor.white);
    final blackMs = clock?.remainingMs(PieceColor.black);

    // Optimistic update so the piece moves immediately.
    final optimistic = g.copyWith(
      board: newBoard,
      currentTurn: next,
      status: status,
      winner: winner,
      whiteTimeMs: whiteMs,
      blackTimeMs: blackMs,
      ply: g.ply + 1,
    );
    _clockSig = _clockSigOf(optimistic);
    setState(() {
      _submitting = true;
      _game = optimistic;
      _isCheck = nextCheck;
      _isCheckmate = nextMate;
      _isStalemate = nextStale;
      _statusSignature = _signature(optimistic);
    });

    try {
      final ok = await _repo.submitMove(
        game: g,
        newBoard: newBoard,
        nextTurn: next,
        nextStatus: status,
        winner: winner,
        playerName: widget.playerName,
        from: positionToAlgebraic(from),
        to: positionToAlgebraic(to),
        piece: piece.type,
        captured: captured?.type,
        isCheck: nextCheck,
        isCheckmate: nextMate,
        promotion: promoted,
        whiteTimeMs: whiteMs,
        blackTimeMs: blackMs,
      );
      if (!mounted) return;
      _submitting = false;
      if (!ok) {
        // Someone else changed the game first; show the real state.
        _toast('The game changed — board refreshed.');
        _revertToServer();
        return;
      }
      if (status != GameStatus.active) {
        _scheduleDelete(g.id);
      }
    } catch (_) {
      if (!mounted) return;
      _submitting = false;
      _toast('Could not send your move. Check your connection.');
      _revertToServer();
    }
  }

  /// Ended games are removed shortly after, giving the opponent time to see
  /// the result (same behaviour as the web app).
  void _scheduleDelete(String id) {
    Future<void>.delayed(const Duration(seconds: 3), () async {
      try {
        await _repo.deleteGameData(id);
      } catch (_) {}
    });
  }

  // ---------------------------------------------------------- quit / back

  Future<void> _confirmQuit() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Are you sure you want to quit?'),
        content: const Text(
          'Quitting will forfeit the game and your opponent will win. '
          'This action cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.ruby,
              foregroundColor: Colors.white,
              minimumSize: const Size(0, 44),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Quit Game'),
          ),
        ],
      ),
    );
    if (ok == true) await _quit();
  }

  Future<void> _quit() async {
    final g = _game;
    if (g == null) return;
    try {
      await _repo.resign(
        gameId: g.id,
        playerName: widget.playerName,
        opponent: _playerColor.opposite,
      );
    } catch (_) {
      _toast('Could not quit the game. Please try again.');
      return;
    }
    _scheduleDelete(g.id);
    if (mounted) Navigator.of(context).pop();
  }

  /// Leaves the screen, cleaning up finished/waiting games we own.
  Future<void> _leave() async {
    final g = _game;
    if (g != null) {
      final ownsWaiting = g.status == GameStatus.waiting &&
          widget.playerName == g.whitePlayerName;
      final finished = g.status.isOver && _isParticipant;
      if (ownsWaiting || finished) {
        // Fire and forget; the lobby doesn't need to wait for it.
        unawaited(_repo.deleteGameData(g.id).catchError((_) {}));
      }
    }
    if (mounted) Navigator.of(context).pop();
  }

  void _onBackRequested() {
    if (_isActive && _isParticipant) {
      _confirmQuit();
    } else {
      _leave();
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  // -------------------------------------------------------------- messages

  _Outcome? _outcome() {
    final g = _game;
    if (g == null) return null;

    if (g.status == GameStatus.resigned && g.endReason == 'disconnect') {
      if (g.quitBy == widget.playerName) {
        return const _Outcome(
          'You were disconnected',
          'You were away for too long, so the win went to your opponent.',
          destructive: true,
        );
      }
      return _Outcome(
        'Your opponent disconnected!',
        '${g.quitBy} was offline for too long. You win!',
      );
    }
    if (g.status == GameStatus.resigned) {
      final quitter = g.quitBy;
      if (quitter == widget.playerName) {
        return const _Outcome(
          'You quit the game!',
          'You have forfeited the match.',
          destructive: true,
        );
      }
      return _Outcome(
        'Your opponent quit the game!',
        '$quitter has left the game. You win!',
      );
    }
    if (g.status == GameStatus.checkmate) {
      final won = g.winner == _playerColor.name;
      return _Outcome(
        won ? 'Checkmate! You win!' : 'Checkmate! You lose!',
        won ? 'Congratulations on your victory!' : 'Better luck next time!',
        destructive: !won,
      );
    }
    if (g.status == GameStatus.timeout) {
      final winnerLabel = g.winner == 'black' ? 'Black' : 'White';
      if (!_isParticipant) {
        return _Outcome('$winnerLabel wins on time!',
            '${g.winner == 'black' ? 'White' : 'Black'} ran out of time.');
      }
      final won = g.winner == _playerColor.name;
      return _Outcome(
        won ? 'You win on time!' : "Time's up — you lose!",
        won ? 'Your opponent ran out of time.' : 'Your clock reached zero.',
        destructive: !won,
      );
    }
    if (g.status == GameStatus.stalemate) {
      return const _Outcome('Stalemate!', 'The game is a draw.');
    }
    if (g.status == GameStatus.draw) {
      if (g.endReason == 'timeout_insufficient_material') {
        return const _Outcome(
          'Draw!',
          'A clock ran out, but the other side cannot checkmate.',
        );
      }
      return const _Outcome('Draw!', 'The game ended in a draw.');
    }
    return null;
  }

  // ----------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBackRequested();
      },
      child: Scaffold(
        body: Stack(
          children: [
            SafeArea(child: _body()),
            if (_isCountingDown)
              Positioned.fill(
                child: StartCountdownOverlay(
                  secondsLeft: _countdownLeft,
                ),
              ),
          ],
        ),
      ),
    );
  }

  int get _countdownLeft {
    final end = _countdownEnd;
    if (end == null) return 0;
    final ms = end.difference(DateTime.now()).inMilliseconds;
    return ms <= 0 ? 1 : ((ms + 999) ~/ 1000).clamp(1, kStartCountdownSeconds);
  }

  Widget _body() {
    if (_loadFailed && _game == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: GlassCard(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.search_off_rounded,
                    size: 48, color: AppColors.textMuted),
                const SizedBox(height: 12),
                const Text('Game not found',
                    style:
                        TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                const Text(
                  'It may have ended or been removed.',
                  style: TextStyle(color: AppColors.textMuted),
                ),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Back to Lobby'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (_loading || _game == null) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 56,
              height: 56,
              child: CircularProgressIndicator(strokeWidth: 4),
            ),
            SizedBox(height: 18),
            Text('Loading game...', style: TextStyle(fontSize: 18)),
          ],
        ),
      );
    }

    return LayoutBuilder(builder: (context, c) {
      final wide = c.maxWidth >= 900 && c.maxWidth > c.maxHeight * 1.05;
      return wide ? _wideLayout(c) : _narrowLayout(c);
    });
  }

  // ---- pieces of UI shared by both layouts

  Position? get _lastFrom =>
      _moves.isEmpty ? null : algebraicToPosition(_moves.last.from);
  Position? get _lastTo =>
      _moves.isEmpty ? null : algebraicToPosition(_moves.last.to);

  Position? get _checkedKing {
    final g = _game!;
    if (!_isCheck && !_isCheckmate) return null;
    return findKing(g.board, g.currentTurn);
  }

  Widget _board() {
    final g = _game!;
    return ChessBoardView(
      board: g.board,
      currentTurn: g.currentTurn,
      playerColor: _playerColor,
      onMove: _handleMove,
      isGameOver: g.status != GameStatus.active || _isCountingDown,
      lastMoveFrom: _lastFrom,
      lastMoveTo: _lastTo,
      checkedKing: _checkedKing,
    );
  }

  Widget _playerBar({required bool top}) {
    final g = _game!;
    final color = top ? _playerColor.opposite : _playerColor;
    final name = color == PieceColor.white
        ? g.whitePlayerName
        : (g.blackPlayerName ?? 'Waiting...');
    return PlayerBar(
      name: name,
      color: color,
      board: g.board,
      // Exact record when the move list is in step with the board; if it lags
      // behind (or was already deleted after the game) fall back to reading
      // the position.
      capturedPerPly: _moves.length == g.ply
          ? [for (final m in _moves) m.captured]
          : null,
      startBoard: g.initialBoard,
      isTurn: g.status == GameStatus.active && g.currentTurn == color,
      isYou: _isParticipant && color == _playerColor,
      online: _presenceFor(g, color),
      offlineNote: (color != _playerColor && _oppOnline == false)
          ? '${_oppSecondsLeft}s'
          : null,
      clock: _clock == null ? null : ClockDisplay(clock: _clock!, color: color),
    );
  }

  /// Online status to show on [color]'s name plate (null = none).
  bool? _presenceFor(GameData g, PieceColor color) {
    if (g.status != GameStatus.active || !_isParticipant) return null;
    return color == _playerColor ? _meOnline : _oppOnline;
  }

  Widget _header() {
    return Row(
      children: [
        IconButton.filledTonal(
          tooltip: 'Back',
          onPressed: _onBackRequested,
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        const SizedBox(width: 12),
        const BrandMark(size: 40),
        const SizedBox(width: 10),
        const BrandTitle(fontSize: 26),
        // const Spacer(),
        // const AppearanceButton(),
      ],
    );
  }

  Widget _versus() {
    final g = _game!;
    if (g.status == GameStatus.waiting) {
      return GlassCard(
        padding: const EdgeInsets.all(18),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2.4),
            ),
            const SizedBox(width: 14),
            Flexible(
              child: Text(
                g.timeControl == null
                    ? 'Waiting for opponent...'
                    : 'Waiting for opponent... (${g.timeControl!.fullLabel})',
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      );
    }

    return GlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Text.rich(
            TextSpan(children: [
              TextSpan(
                  text: g.whitePlayerName,
                  style: const TextStyle(fontWeight: FontWeight.w800)),
              const TextSpan(
                  text: ' (White)  vs  ',
                  style: TextStyle(color: AppColors.textMuted)),
              TextSpan(
                  text: g.blackPlayerName ?? '',
                  style: const TextStyle(fontWeight: FontWeight.w800)),
              const TextSpan(
                  text: ' (Black)',
                  style: TextStyle(color: AppColors.textMuted)),
            ]),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          Text(
            _isParticipant
                ? 'You are playing as ${_playerColor.name}'
                : 'You are spectating',
            style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
          ),
          // if (g.customName != null) ...[
          //   const SizedBox(height: 4),
          //   Row(
          //     mainAxisAlignment: MainAxisAlignment.center,
          //     children: [
          //       const Icon(Icons.grid_view_rounded,
          //           size: 15, color: AppColors.gold),
          //       const SizedBox(width: 5),
          //       Flexible(
          //         child: Text('Custom board: ${g.customName}',
          //             overflow: TextOverflow.ellipsis,
          //             style: const TextStyle(
          //                 fontSize: 13,
          //                 fontWeight: FontWeight.w700,
          //                 color: AppColors.gold)),
          //       ),
          //     ],
          //   ),
          // ],
          if (g.timeControl != null) ...[
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.timer_outlined,
                    size: 15, color: AppColors.gold),
                const SizedBox(width: 5),
                Text(g.timeControl!.fullLabel,
                    style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.gold)),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _banner() {
    final o = _outcome();
    if (_gone && o == null) {
      return const _OutcomeBanner(
        outcome: _Outcome(
          'Game ended',
          'This game is no longer available.',
        ),
      );
    }
    if (o == null) return const SizedBox.shrink();
    return Column(
      children: [
        _OutcomeBanner(outcome: o),
        if (_canAnalyze) ...[
          const SizedBox(height: 10),
          AnalyzeGameButton(
            buildGame: _analyzable,
            bottom: _playerColor,
            onClosed: () {
              if (mounted) setState(() {});
            },
          ),
        ],
      ],
    );
  }

  /// A finished game whose full move list is available can be reviewed.
  bool get _canAnalyze {
    final g = _game;
    return g != null &&
        g.status.isOver &&
        _moves.isNotEmpty &&
        _moves.length == g.ply;
  }

  AnalyzableGame _analyzable() {
    final g = _game!;
    return analyzableFromRecords(
      startBoard: g.initialBoard ?? createInitialBoard(),
      moves: _moves,
      whiteName: g.whitePlayerName,
      blackName: g.blackPlayerName ?? 'Black',
      winner: g.winner == 'white'
          ? PieceColor.white
          : (g.winner == 'black' ? PieceColor.black : null),
      isOver: g.status.isOver,
    );
  }

  /// Review verdicts for the move list, once the game has been analysed.
  List<MoveClass?>? get _classes =>
      _canAnalyze ? classesFor(_analyzable()) : null;

  Widget _infoCard() {
    final g = _game!;
    return GameInfoCard(
      currentTurn: g.currentTurn,
      playerColor: _playerColor,
      isCheck: _isCheck,
      isCheckmate: _isCheckmate,
      isStalemate: _isStalemate,
      winner: g.winner,
      isActive: g.status == GameStatus.active && !_gone,
    );
  }

  Widget _actions() {
    final g = _game!;
    if (g.status == GameStatus.active && !_gone) {
      if (!_isParticipant) {
        return OutlinedButton.icon(
          onPressed: _leave,
          icon: const Icon(Icons.arrow_back_rounded),
          label: const Text('Back to Lobby'),
        );
      }
      return FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.ruby.withValues(alpha: 0.9),
          foregroundColor: Colors.white,
        ),
        onPressed: _confirmQuit,
        icon: const Icon(Icons.flag_outlined),
        label: const Text('Quit Game'),
      );
    }
    return OutlinedButton.icon(
      onPressed: _leave,
      icon: const Icon(Icons.arrow_back_rounded),
      label: const Text('Back to Lobby'),
    );
  }

  // ---- layouts

  Widget _wideLayout(BoxConstraints c) {
    const barsAndGaps = 2 * 62.0 + 2 * 12.0;
    final padding = 24.0;
    final boardSide = (c.maxHeight - padding * 2 - barsAndGaps)
        .clamp(280.0, c.maxWidth - 420 - padding * 3);

    return Padding(
      padding: EdgeInsets.all(padding),
      child: Row(
        children: [
          Expanded(
            child: Center(
              child: SizedBox(
                width: boardSide,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _playerBar(top: true),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: boardSide,
                      height: boardSide,
                      child: _board(),
                    ),
                    const SizedBox(height: 12),
                    _playerBar(top: false),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 24),
          SizedBox(
            width: 396,
            child: ListView(
              children: [
                _header(),
                const SizedBox(height: 16),
                _versus(),
                const SizedBox(height: 14),
                _banner(),
                if (_outcome() != null || _gone) const SizedBox(height: 14),
                _infoCard(),
                const SizedBox(height: 14),
                _actions(),
                const SizedBox(height: 14),
                MoveHistoryCard(
                  moves: _moves,
                  classes: _classes,
                  height: (c.maxHeight * 0.3).clamp(100.0, 200.0),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _narrowLayout(BoxConstraints c) {
    final pad = c.maxWidth >= 600 ? 24.0 : 12.0;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: ListView(
          padding: EdgeInsets.all(pad),
          children: [
            _header(),
            const SizedBox(height: 12),
            _versus(),
            const SizedBox(height: 12),
            _banner(),
            if (_outcome() != null || _gone) const SizedBox(height: 12),
            _playerBar(top: true),
            const SizedBox(height: 10),
            AspectRatio(aspectRatio: 1, child: _board()),
            const SizedBox(height: 10),
            _playerBar(top: false),
            const SizedBox(height: 14),
            _infoCard(),
            const SizedBox(height: 12),
            _actions(),
            const SizedBox(height: 12),
            MoveHistoryCard(
                  moves: _moves,
                  height: 160,
                  classes: _classes,
                ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

class _Outcome {
  const _Outcome(this.title, this.description, {this.destructive = false});
  final String title;
  final String description;
  final bool destructive;
}

class _OutcomeBanner extends StatelessWidget {
  const _OutcomeBanner({required this.outcome});
  final _Outcome outcome;

  @override
  Widget build(BuildContext context) {
    final color = outcome.destructive ? AppColors.ruby : AppColors.emerald;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        color: color.withValues(alpha: 0.13),
        border: Border.all(color: color, width: 1.6),
      ),
      child: Row(
        children: [
          Icon(
            outcome.destructive
                ? Icons.sentiment_dissatisfied_rounded
                : Icons.emoji_events_rounded,
            color: color,
            size: 34,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(outcome.title,
                    style: const TextStyle(
                        fontSize: 19, fontWeight: FontWeight.w800)),
                const SizedBox(height: 3),
                Text(outcome.description,
                    style: const TextStyle(color: AppColors.textMuted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
