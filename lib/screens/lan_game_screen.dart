import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../chess/models.dart';
import '../analysis/analysis_cache.dart';
import '../analysis/analysis_models.dart';
import '../analysis/game_sources.dart';
import '../analysis/move_class.dart';
import '../chess/notation.dart';
import '../lan/lan_discovery.dart';
import '../lan/lan_game_session.dart';
import '../lan/lan_protocol.dart';
import '../offline/offline_game.dart';
import '../services/game_history_store.dart';
import '../services/models.dart' show MoveRecord;
import '../theme/app_theme.dart';
import '../theme/board_theme.dart';
import '../widgets/analyze_game_button.dart';
import '../widgets/chess_board.dart';
import '../widgets/chess_piece_view.dart';
import '../widgets/clock_display.dart';
import '../widgets/game_info_card.dart';
import '../widgets/glass_card.dart';
import '../widgets/move_history.dart';
import '../widgets/outcome_banner.dart';
import '../widgets/player_bar.dart';
import '../widgets/start_countdown_overlay.dart';
import '../widgets/appearance_sheet.dart';

/// One Wi-Fi / hotspot game, from the host's waiting room to the result.
///
/// The screen owns the [session]: it starts it, listens to it and disposes it
/// (which also tells the other device if we are still connected).
class LanGameScreen extends StatefulWidget {
  const LanGameScreen({super.key, required this.session});

  final LanGameSession session;

  @override
  State<LanGameScreen> createState() => _LanGameScreenState();
}

class _LanGameScreenState extends State<LanGameScreen> {
  LanGameSession get _s => widget.session;
  Timer? _ticker;
  bool _piecesPreloaded = false;
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    _s.addListener(_onChanged);
    unawaited(_s.start());
    // Runs the pre-game countdown, lets the host notice a flag fall, and
    // refreshes the "reconnecting…" seconds even when nothing else changes.
    _ticker = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (!mounted) return;
      if (_s.isCountingDown) _s.tickCountdown();
      if (_s.isTimed) _s.checkTimeout();
      if (_s.isCountingDown || _s.phase == LanPhase.reconnecting) {
        setState(() {});
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_piecesPreloaded) return;
    _piecesPreloaded = true;
    unawaited(preloadPieceImages(MediaQuery.devicePixelRatioOf(context)));
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _s.removeListener(_onChanged);
    _s.dispose();
    super.dispose();
  }

  final HistoryRecorder _history = HistoryRecorder(GameMode.lan);

  void _onChanged() {
    if (mounted) setState(() {});
    // A dropped connection is not a finished game, so it is not saved.
    _history.update(
      isOver: _s.isOver && _s.manualEnd != LanEnd.connectionLost,
      build: _analyzable,
      me: _me,
    );
  }

  // ---------------------------------------------------------------- derived

  OfflineGame get _game => _s.game;
  PieceColor get _me => _s.myColor ?? PieceColor.white;
  bool get _hasOpponent =>
      _s.phase == LanPhase.playing || _s.phase == LanPhase.reconnecting;

  List<MoveRecord> get _records => [
        for (final m in _game.moves)
          MoveRecord(
            playerName: m.color == _me ? _s.myName : _s.opponentLabel,
            from: positionToAlgebraic(m.from),
            to: positionToAlgebraic(m.to),
            piece: m.piece,
            captured: m.captured,
            isCheck: m.isCheck,
            isCheckmate: m.isCheckmate,
            promotion: m.promotion,
          ),
      ];

  OutcomeInfo? _outcome() {
    if (!_s.isOver) return null;
    final opp = _s.opponentLabel;
    final winner = _s.winner;
    final won = winner == _me;

    final flagged = _s.timedOut;
    if (flagged != null) {
      if (_s.timeoutIsDraw) {
        return OutcomeInfo(
          'Draw!',
          '${flagged == _me ? 'You ran' : '$opp ran'} out of time, but '
              '${flagged == _me ? opp : 'you'} cannot checkmate.',
        );
      }
      return won
          ? OutcomeInfo('Time! You win!', '$opp ran out of time.')
          : OutcomeInfo('Time! You lose!', 'You ran out of time.',
              destructive: true);
    }

    switch (_s.manualEnd) {
      case LanEnd.resigned:
        return _s.resigner == _me
            ? OutcomeInfo('You resigned', '$opp wins this one.',
                destructive: true)
            : OutcomeInfo('$opp resigned', 'You win!');
      case LanEnd.opponentLeft:
        return OutcomeInfo('You win!', '$opp left the game.');
      case LanEnd.connectionLost:
        return OutcomeInfo(
          'Connection lost',
          _s.errorText ?? 'The game could not continue.',
          destructive: true,
        );
      case null:
        break;
    }

    final end = _game.end;
    if (end == null) return null;
    switch (end) {
      case GameEnd.checkmate:
        return won
            ? OutcomeInfo('Checkmate! You win!', 'You beat $opp.')
            : OutcomeInfo('Checkmate! You lose!', '$opp wins this one.',
                destructive: true);
      case GameEnd.stalemate:
        return const OutcomeInfo('Stalemate!',
            'No legal moves and no check — the game is a draw.');
      case GameEnd.insufficientMaterial:
        return const OutcomeInfo(
            'Draw!', 'Neither side has enough pieces left to checkmate.');
      case GameEnd.threefoldRepetition:
        return const OutcomeInfo('Draw!', 'The same position occurred three times.');
      case GameEnd.fiftyMoveRule:
        return const OutcomeInfo(
            'Draw!', 'Fifty moves without a capture or a pawn move.');
    }
  }

  // ---------------------------------------------------------------- actions

  /// Leaves the screen straight away (no game in progress to forfeit).
  Future<void> _leave() async {
    if (_leaving) return;
    _leaving = true;
    await _s.leave();
    if (mounted) Navigator.of(context).pop();
  }

  /// Asks before quitting a running game, even if no move has been made yet.
  Future<void> _confirmQuit() async {
    if (_leaving) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Are you sure you want to quit?'),
        content: Text(
          'Quitting will forfeit the game and ${_s.opponentLabel} will win. '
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
    if (ok == true) await _leave();
  }

  /// Back button / system back: confirm while a game is running.
  void _onBackRequested() {
    if (_hasOpponent && !_s.isOver) {
      _confirmQuit();
    } else {
      _leave();
    }
  }

  // ------------------------------------------------------------------ build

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
            SafeArea(
              child: _hasOpponent
                  ? LayoutBuilder(builder: (context, c) {
                      final wide =
                          c.maxWidth >= 900 && c.maxWidth > c.maxHeight * 1.05;
                      return wide ? _wideLayout(c) : _narrowLayout(c);
                    })
                  : _lobbyLayout(),
            ),
            if (_s.phase == LanPhase.playing && _s.isCountingDown && !_s.isOver)
              Positioned.fill(
                child: StartCountdownOverlay(
                  secondsLeft: _s.countdownLeft.clamp(1, 99),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // -------------------------------------------------- before the game starts

  Widget _lobbyLayout() {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _header(),
            const SizedBox(height: 16),
            if (_s.phase == LanPhase.failed) _failedCard() else _waitingCard(),
          ],
        ),
      ),
    );
  }

  Widget _failedCard() {
    return GlassCard(
      borderColor: AppColors.ruby,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              Icon(Icons.wifi_off_rounded, color: AppColors.ruby, size: 30),
              SizedBox(width: 12),
              Expanded(
                child: Text('Could not play',
                    style:
                        TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(_s.errorText ?? 'Something went wrong.',
              style: const TextStyle(color: AppColors.textMuted, height: 1.4)),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: _leave,
            icon: const Icon(Icons.arrow_back_rounded),
            label: const Text('Back'),
          ),
        ],
      ),
    );
  }

  Widget _waitingCard() {
    final isHost = _s.role == LanRole.host;
    final tc = _s.timeControl;
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const SizedBox(
                width: 26,
                height: 26,
                child: CircularProgressIndicator(strokeWidth: 3),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  isHost ? 'Waiting for an opponent...' : 'Connecting...',
                  style: const TextStyle(
                      fontSize: 20, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          if (isHost) ...[
            const SizedBox(height: 10),
            Text(
              'Your game is visible as "${_s.myName}" to everyone on this '
              'Wi-Fi or hotspot. It starts as soon as someone joins.',
              style: const TextStyle(color: AppColors.textMuted, height: 1.4),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _Chip(Icons.timer_outlined,
                    tc == null ? 'Untimed' : tc.fullLabel),
                _Chip(Icons.person_outline_rounded,
                    'You play ${_s.colorChoice.label}'),
                if (_s.customBoard != null)
                  _Chip(Icons.grid_view_rounded,
                      'Custom board: ${_s.customBoardName ?? 'Custom'}'),
              ],
            ),
            const SizedBox(height: 18),
            _addressBox(),
          ],
          const SizedBox(height: 18),
          OutlinedButton.icon(
            onPressed: _leave,
            icon: const Icon(Icons.close_rounded),
            label: Text(isHost ? 'Cancel' : 'Back'),
          ),
        ],
      ),
    );
  }

  /// The host's IP address(es), for joining by typing when discovery is
  /// blocked on the network.
  Widget _addressBox() {
    return FutureBuilder<List<String>>(
      future: localIPv4Addresses(),
      builder: (context, snap) {
        final ips = snap.data ?? const <String>[];
        final port = _s.port;
        final suffix = (port != null && port != kLanGamePort) ? ':$port' : '';
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            color: AppColors.surfaceHigh,
            border: Border.all(color: AppColors.outline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'THEY CAN\'T SEE YOUR GAME?',
                style: TextStyle(
                  fontSize: 11,
                  letterSpacing: 1.1,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textMuted,
                ),
              ),
              const SizedBox(height: 6),
              const Text('Tell them to choose Join by IP address and type:',
                  style: TextStyle(color: AppColors.textMuted, fontSize: 13)),
              const SizedBox(height: 8),
              if (snap.connectionState != ConnectionState.done)
                const Text('...')
              else if (ips.isEmpty)
                const Text(
                  'No network found. Connect to Wi-Fi or turn on a hotspot.',
                  style: TextStyle(color: AppColors.ruby),
                )
              else
                for (final ip in ips)
                  Row(
                    children: [
                      Expanded(
                        child: SelectableText(
                          '$ip$suffix',
                          style: const TextStyle(
                              fontSize: 20, fontWeight: FontWeight.w800),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Copy',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.copy_rounded, size: 18),
                        onPressed: () =>
                            Clipboard.setData(ClipboardData(text: '$ip$suffix')),
                      ),
                    ],
                  ),
            ],
          ),
        );
      },
    );
  }

  // ------------------------------------------------------------ the board

  Widget _boardColumn({double? boardSide}) {
    final board = ChessBoardView(
      board: _game.board,
      currentTurn: _game.turn,
      playerColor: _me,
      orientation: _me,
      onMove: (from, to, promotion) =>
          _s.move(from, to, promotion: promotion ?? PieceType.queen),
      // Frozen unless it's really our move: also covers the countdown, a
      // dropped connection, and a finished game.
      isGameOver: !_s.canMove,
      lastMoveFrom: _game.lastFrom,
      lastMoveTo: _game.lastTo,
      checkedKing: _game.checkedKing,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _playerBar(_me.opposite),
        SizedBox(height: boardSide == null ? 10 : 12),
        if (boardSide == null)
          AspectRatio(aspectRatio: 1, child: board)
        else
          SizedBox(width: boardSide, height: boardSide, child: board),
        SizedBox(height: boardSide == null ? 10 : 12),
        _playerBar(_me),
      ],
    );
  }

  Widget _playerBar(PieceColor color) {
    final mine = color == _me;
    final clock = _s.clock;
    return PlayerBar(
      name: mine ? _s.myName : _s.opponentLabel,
      color: color,
      board: _game.board,
      capturedPerPly: [for (final m in _records) m.captured],
      startBoard: _s.customBoard,
      isTurn: !_s.isOver && _game.turn == color,
      isYou: mine,
      online: _presenceFor(mine),
      offlineNote: _offlineNoteFor(mine),
      clock: clock == null ? null : ClockDisplay(clock: clock, color: color),
    );
  }

  /// Online status for a name plate (null = hide it).
  ///
  /// While the link is up both players are online. When it drops the host
  /// sees the guest go offline; the guest sees *itself* offline (it is the
  /// one retrying) and can't know about the host, so that plate shows none.
  bool? _presenceFor(bool mine) {
    if (_s.isOver) return null;
    switch (_s.phase) {
      case LanPhase.playing:
        return true;
      case LanPhase.reconnecting:
        final isHost = _s.role == LanRole.host;
        if (mine) return isHost ? true : false;
        return isHost ? false : null;
      default:
        return null;
    }
  }

  /// Seconds left of the reconnect window, shown next to the offline player.
  String? _offlineNoteFor(bool mine) {
    if (_s.isOver || _s.phase != LanPhase.reconnecting) return null;
    return _presenceFor(mine) == false ? '${_s.reconnectSecondsLeft}s' : null;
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
        if (_s.customBoard != null && _s.customBoardName != null) ...[
          const SizedBox(width: 10),
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                color: AppColors.gold.withValues(alpha: 0.15),
              ),
              child: Text(_s.customBoardName!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppColors.gold)),
            ),
          ),
        ],
        // const Spacer(),
        // const AppearanceButton(),
      ],
    );
  }

  // ---------------------------------------------------------------- banners

  Widget _statusBanner() {
    if (_s.isOver) {
      final o = _outcome();
      if (o == null) return const SizedBox.shrink();
      return Column(
        children: [
          OutcomeBanner(outcome: o),
          if (_game.moves.isNotEmpty) ...[
            const SizedBox(height: 10),
            AnalyzeGameButton(
              buildGame: _analyzable,
              bottom: _me,
              onClosed: () {
                if (mounted) setState(() {});
              },
            ),
          ],
          if (!_s.opponentConnected && _s.manualEnd == null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('${_s.opponentLabel} has disconnected.',
                  style: const TextStyle(
                      color: AppColors.textMuted, fontSize: 13)),
            ),
        ],
      );
    }

    if (_s.phase == LanPhase.reconnecting) {
      final secs = _s.reconnectSecondsLeft;
      final isHost = _s.role == LanRole.host;
      return _Banner(
        leading: const SizedBox(
          width: 30,
          height: 30,
          child: CircularProgressIndicator(strokeWidth: 3),
        ),
        title: isHost
            ? '${_s.opponentLabel} disconnected'
            : 'Connection lost',
        subtitle: isHost
            ? 'Waiting ${secs}s for them to come back. Clocks are paused.'
            : 'Trying to reconnect... ${secs}s left. Clocks are paused.',
        accent: AppColors.gold,
      );
    }

    return const SizedBox.shrink();
  }

  AnalyzableGame _analyzable() => analyzableFromOffline(
        _game,
        whiteName: _me == PieceColor.white ? _s.myName : _s.opponentLabel,
        blackName: _me == PieceColor.white ? _s.opponentLabel : _s.myName,
        // Resignations, the clock and a player leaving also end a game.
        winner: _s.winner,
        isOver: _s.isOver,
      );

  /// Review verdicts for the move list, once the game has been analysed.
  List<MoveClass?>? get _classes =>
      _s.isOver && _game.moves.isNotEmpty ? classesFor(_analyzable()) : null;

  /// "Name (White) vs Name (Black)" card, like the online game.
  Widget _versus() {
    final mine = _s.myName;
    final theirs = _s.opponentLabel;
    final whiteName = _me == PieceColor.white ? mine : theirs;
    final blackName = _me == PieceColor.white ? theirs : mine;
    final tc = _s.timeControl;
    return GlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Text.rich(
            TextSpan(children: [
              TextSpan(
                  text: whiteName,
                  style: const TextStyle(fontWeight: FontWeight.w800)),
              const TextSpan(
                  text: ' (White)  vs  ',
                  style: TextStyle(color: AppColors.textMuted)),
              TextSpan(
                  text: blackName,
                  style: const TextStyle(fontWeight: FontWeight.w800)),
              const TextSpan(
                  text: ' (Black)',
                  style: TextStyle(color: AppColors.textMuted)),
            ]),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          Text(
            'You are playing as ${_me.label.toLowerCase()}',
            style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
          ),
          if (tc != null) ...[
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.timer_outlined,
                    size: 15, color: AppColors.gold),
                const SizedBox(width: 5),
                Text(tc.fullLabel,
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

  bool get _hasBanner => _s.isOver || _s.phase == LanPhase.reconnecting;

  Widget _infoCard() {
    final g = _game;
    return GameInfoCard(
      currentTurn: g.turn,
      playerColor: _me,
      isCheck: g.isCheck && g.end != GameEnd.checkmate,
      isCheckmate: g.end == GameEnd.checkmate,
      isStalemate: g.end == GameEnd.stalemate,
      winner: g.winner?.label,
      isActive: _s.canMove || (_hasOpponent && !_s.isOver),
    );
  }

  Widget _actions() {
    if (_hasOpponent && !_s.isOver) {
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
      label: const Text('Back'),
    );
  }

  // ---------------------------------------------------------------- layouts

  Widget _wideLayout(BoxConstraints c) {
    const barsAndGaps = 2 * 62.0 + 2 * 12.0;
    const padding = 24.0;
    final boardSide = (c.maxHeight - padding * 2 - barsAndGaps)
        .clamp(280.0, c.maxWidth - 420 - padding * 3);

    return Padding(
      padding: const EdgeInsets.all(padding),
      child: Row(
        children: [
          Expanded(
            child: Center(
              child: SizedBox(
                width: boardSide,
                child: _boardColumn(boardSide: boardSide),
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
                if (_hasBanner) ...[
                  _statusBanner(),
                  const SizedBox(height: 14),
                ],
                _infoCard(),
                const SizedBox(height: 14),
                _actions(),
                const SizedBox(height: 14),
                MoveHistoryCard(
                  moves: _records,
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
            if (_hasBanner) ...[
              _statusBanner(),
              const SizedBox(height: 12),
            ],
            _boardColumn(),
            const SizedBox(height: 14),
            _infoCard(),
            const SizedBox(height: 12),
            _actions(),
            const SizedBox(height: 12),
            MoveHistoryCard(
                  moves: _records,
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

class _Banner extends StatelessWidget {
  const _Banner({
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.accent,
  });

  final Widget leading;
  final String title;
  final String subtitle;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        color: accent.withValues(alpha: 0.13),
        border: Border.all(color: accent, width: 1.8),
      ),
      child: Row(
        children: [
          leading,
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 20, fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(subtitle,
                    style: const TextStyle(
                        fontSize: 13, color: AppColors.textMuted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.icon, this.label);

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: AppColors.gold.withValues(alpha: 0.15),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: AppColors.gold),
          const SizedBox(width: 6),
          Text(label,
              style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.gold)),
        ],
      ),
    );
  }
}