import 'dart:async';

import 'package:flutter/material.dart';

import '../widgets/appearance_sheet.dart';
import '../chess/models.dart';
import '../analysis/analysis_cache.dart';
import '../analysis/analysis_models.dart';
import '../analysis/game_sources.dart';
import '../analysis/move_class.dart';
import '../chess/time_control.dart';
import '../chess/notation.dart';
import '../offline/local_game_controller.dart';
import '../offline/offline_game.dart';
import '../offline/offline_prefs.dart';
import '../services/custom_board_store.dart';
import '../services/game_history_store.dart';
import '../services/models.dart' show MoveRecord;
import '../theme/app_theme.dart';
import '../theme/board_theme.dart';
import '../widgets/analyze_game_button.dart';
import '../widgets/board_flipper.dart';
import '../widgets/chess_board.dart';
import '../widgets/chess_piece_view.dart';
import '../widgets/clock_display.dart';
import '../widgets/glass_card.dart';
import '../widgets/move_history.dart';
import '../widgets/outcome_banner.dart';
import '../widgets/player_bar.dart';
import '../widgets/start_countdown_overlay.dart';

/// Two people, one device: they take turns, and (by default) the board turns
/// around after every move so the player to move always has their pieces at
/// the bottom. Entirely local — no Firebase, no network.
///
/// With a [timeControl] each player gets a countdown clock; leaving it null
/// plays the untimed classical game.
class LocalGameScreen extends StatefulWidget {
  const LocalGameScreen({super.key, this.timeControl, this.customBoard});

  final TimeControl? timeControl;

  /// A saved custom board to play from; null for the standard start.
  final CustomBoard? customBoard;

  @override
  State<LocalGameScreen> createState() => _LocalGameScreenState();
}

class _LocalGameScreenState extends State<LocalGameScreen>
    with WidgetsBindingObserver {
  late final LocalGameController _c =
      LocalGameController(
          timeControl: widget.timeControl,
          initialBoard: widget.customBoard?.board,
          countdownSeconds: kLocalStartCountdownSeconds);
  Timer? _ticker;

  bool _autoRotate = true;

  /// The side that should be at the bottom. [BoardFlipper] animates towards
  /// it; the board only changes orientation at the middle of the turn.
  PieceColor _view = PieceColor.white;

  bool _piecesPreloaded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _c.addListener(_onGameChanged);
    // Runs the pre-game countdown and, in timed games, notices a flag fall
    // even when nobody touches the board.
    _ticker = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (_c.isCountingDown) {
        if (!_c.tickCountdown() && mounted) setState(() {});
      }
      if (_c.isTimed) _c.checkTimeout();
    });
    OfflinePrefs.loadAutoRotate().then((v) {
      if (!mounted) return;
      setState(() {
        _autoRotate = v;
        _faceSideToMove();
      });
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_piecesPreloaded) return;
    _piecesPreloaded = true;
    unawaited(preloadPieceImages(MediaQuery.devicePixelRatioOf(context)));
  }

  /// Phone call, app switch, minimised window: stop the clocks so nobody
  /// loses time to an interruption. They stay paused until a player taps
  /// Resume (focus changes alone, e.g. on desktop, don't pause).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _c.pause();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    _c.removeListener(_onGameChanged);
    _c.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- state

  OfflineGame get _game => _c.game;
  bool get _inProgress => _game.moves.isNotEmpty && !_c.isOver;

  /// With auto-rotate on, face the side to move (a finished game keeps the
  /// view it ended on, so the final position doesn't spin away).
  void _faceSideToMove() {
    if (_autoRotate && !_c.isOver) _view = _game.turn;
  }

  final HistoryRecorder _history = HistoryRecorder(GameMode.local);

  void _onGameChanged() {
    if (!mounted) return;
    setState(_faceSideToMove);
    _history.update(isOver: _c.isOver, build: _analyzable);
  }

  void _setAutoRotate(bool value) {
    setState(() {
      _autoRotate = value;
      _faceSideToMove();
    });
    OfflinePrefs.saveAutoRotate(value);
  }

  void _flipNow() => setState(() => _view = _view.opposite);

  List<MoveRecord> get _records => [
        for (final m in _game.moves)
          MoveRecord(
            playerName: m.color.label,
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
    final flagged = _c.timedOut;
    if (flagged != null) {
      if (_c.timeoutIsDraw) {
        return OutcomeInfo(
          'Draw!',
          '${flagged.label} ran out of time, but '
              '${flagged.opposite.label} cannot checkmate.',
        );
      }
      final w = flagged.opposite;
      return OutcomeInfo('Time! ${w.label} wins!',
          '${flagged.label} ran out of time.');
    }
    final end = _game.end;
    if (end == null) return null;
    switch (end) {
      case GameEnd.checkmate:
        final w = _game.winner!;
        return OutcomeInfo('Checkmate! ${w.label} wins!',
            'Congratulations to the ${w.label} player.');
      case GameEnd.stalemate:
        return const OutcomeInfo('Stalemate!',
            'No legal moves and no check — the game is a draw.');
      case GameEnd.insufficientMaterial:
        return const OutcomeInfo(
            'Draw!', 'Neither side has enough pieces left to checkmate.');
      case GameEnd.threefoldRepetition:
        return const OutcomeInfo(
            'Draw!', 'The same position occurred three times.');
      case GameEnd.fiftyMoveRule:
        return const OutcomeInfo(
            'Draw!', 'Fifty moves without a capture or a pawn move.');
    }
  }

  // -------------------------------------------------------------- actions

  Future<bool> _confirm(String title, String body, String yes) async {
    // Clocks stop while a dialog is open; they continue if the player cancels.
    final wasPaused = _c.isPaused;
    _c.pause();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(yes),
          ),
        ],
      ),
    );
    if (ok != true && !wasPaused) _c.resume();
    return ok == true;
  }

  Future<void> _onBack() async {
    if (_inProgress &&
        !await _confirm('Leave this game?',
            'The game in progress will be lost.', 'Leave')) {
      return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _restart() async {
    if (_inProgress &&
        !await _confirm(
            'Restart the game?', 'The current game will be lost.', 'Restart')) {
      return;
    }
    _c.restart();
  }

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBack();
      },
      child: Scaffold(
        body: Stack(
          children: [
            SafeArea(
              child: LayoutBuilder(builder: (context, c) {
                final wide =
                    c.maxWidth >= 900 && c.maxWidth > c.maxHeight * 1.05;
                return wide ? _wideLayout(c) : _narrowLayout(c);
              }),
            ),
            if (_c.isCountingDown)
              Positioned.fill(
                child: StartCountdownOverlay(
                  secondsLeft: _c.countdownLeft.clamp(1, 99),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Top bar, board, bottom bar — turned around together by [BoardFlipper].
  /// [boardSide] is null in the single-column layout (the board then fills
  /// the width at a 1:1 aspect ratio).
  Widget _boardColumn({double? boardSide}) {
    return BoardFlipper(
      target: _view,
      builder: (context, shown, busy) {
        final board = ChessBoardView(
          board: _game.board,
          // Whoever's turn it is may move; where they sit is [orientation].
          currentTurn: _game.turn,
          playerColor: _game.turn,
          orientation: shown,
          onMove: (from, to, promotion) =>
              _c.move(from, to, promotion: promotion ?? PieceType.queen),
          // No moves while the board is still turning toward the next player.
          // Also frozen while paused, so no move can be made on a stopped clock.
          isGameOver: _c.isOver || _c.isPaused || _c.isCountingDown || busy,
          lastMoveFrom: _game.lastFrom,
          lastMoveTo: _game.lastTo,
          checkedKing: _game.checkedKing,
        );

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _playerBar(shown.opposite),
            SizedBox(height: boardSide == null ? 10 : 12),
            if (boardSide == null)
              AspectRatio(aspectRatio: 1, child: board)
            else
              SizedBox(width: boardSide, height: boardSide, child: board),
            SizedBox(height: boardSide == null ? 10 : 12),
            _playerBar(shown),
          ],
        );
      },
    );
  }

  Widget _playerBar(PieceColor color) {
    return PlayerBar(
      name: color.label,
      color: color,
      board: _game.board,
      capturedPerPly: [for (final m in _records) m.captured],
      startBoard: _c.initialBoard,
      isTurn: !_c.isOver && _game.turn == color,
      isYou: false,
      clock: _c.clock == null
          ? null
          : ClockDisplay(clock: _c.clock!, color: color),
    );
  }

  Widget _header() {
    return Row(
      children: [
        IconButton.filledTonal(
          tooltip: 'Back',
          onPressed: _onBack,
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        const SizedBox(width: 12),
        const BrandMark(size: 40),
        const SizedBox(width: 10),
        const BrandTitle(fontSize: 26),
        if (widget.customBoard != null) ...[
          const SizedBox(width: 10),
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                color: AppColors.gold.withValues(alpha: 0.15),
              ),
              child: Text(widget.customBoard!.name,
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

  Widget _turnBanner() {
    if (_c.isOver) return const SizedBox.shrink();
    if (_c.isPaused) return _pausedBanner();
    return _TurnBanner(turn: _game.turn, inCheck: _game.isCheck);
  }

  Widget _pausedBanner() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        color: AppColors.gold.withValues(alpha: 0.13),
        border: Border.all(color: AppColors.gold, width: 1.8),
      ),
      child: Row(
        children: [
          const Icon(Icons.pause_circle_filled_rounded,
              size: 40, color: AppColors.gold),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Game paused',
                    style:
                        TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                SizedBox(height: 2),
                Text('Both clocks are stopped.',
                    style: TextStyle(fontSize: 13, color: AppColors.textMuted)),
              ],
            ),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
            onPressed: _c.resume,
            icon: const Icon(Icons.play_arrow_rounded),
            label: const Text('Resume'),
          ),
        ],
      ),
    );
  }

  Widget _banner() {
    final o = _outcome();
    if (o == null) return const SizedBox.shrink();
    return Column(
      children: [
        OutcomeBanner(outcome: o),
        if (_game.moves.isNotEmpty) ...[
          const SizedBox(height: 10),
          AnalyzeGameButton(
            buildGame: _analyzable,
            bottom: _view,
            onClosed: () {
              if (mounted) setState(() {});
            },
          ),
        ],
      ],
    );
  }

  AnalyzableGame _analyzable() => analyzableFromOffline(
        _game,
        whiteName: 'White',
        blackName: 'Black',
        // The clock can end a game the rules would not.
        winner: _c.winner,
        isOver: _c.isOver,
      );

  /// Review verdicts for the move list, once the game has been analysed.
  List<MoveClass?>? get _classes =>
      _c.isOver && _game.moves.isNotEmpty ? classesFor(_analyzable()) : null;

  Widget _options() {
    return GlassCard(
      padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
      child: Row(
        children: [
          const Icon(Icons.screen_rotation_alt_rounded,
              size: 20, color: AppColors.gold),
          const SizedBox(width: 12),
          const Expanded(
            child: Text('Auto-rotate board',
                style: TextStyle(fontWeight: FontWeight.w600)),
          ),
          Switch(value: _autoRotate, onChanged: _setAutoRotate),
        ],
      ),
    );
  }

  Widget _actions() {
    return Row(
      children: [
        Expanded(
          child: _ActionButton(
            icon: Icons.undo_rounded,
            label: 'Undo',
            onPressed: _c.canUndo ? _c.undo : null,
          ),
        ),
        if (_c.isTimed && !_c.isOver) ...[
          const SizedBox(width: 8),
          Expanded(
            child: _ActionButton(
              icon: _c.isPaused
                  ? Icons.play_arrow_rounded
                  : Icons.pause_rounded,
              label: _c.isPaused ? 'Resume' : 'Pause',
              onPressed: _c.isPaused ? _c.resume : _c.pause,
            ),
          ),
        ],
        const SizedBox(width: 8),
        Expanded(
          child: _ActionButton(
            icon: Icons.refresh_rounded,
            label: 'Restart',
            onPressed: _restart,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _ActionButton(
            icon: Icons.flip_rounded,
            label: 'Flip',
            onPressed: _flipNow,
          ),
        ),
      ],
    );
  }

  // -------------------------------------------------------------- layouts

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
                _turnBanner(),
                if (_c.isOver) ...[
                  _banner(),
                  const SizedBox(height: 14),
                ] else
                  const SizedBox(height: 14),
                _actions(),
                const SizedBox(height: 12),
                _options(),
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
            _turnBanner(),
            if (_c.isOver) ...[
              _banner(),
              const SizedBox(height: 12),
            ] else
              const SizedBox(height: 12),
            _boardColumn(),
            const SizedBox(height: 14),
            _actions(),
            const SizedBox(height: 12),
            _options(),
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

/// "White to move" — large, with the side's king, impossible to miss.
class _TurnBanner extends StatelessWidget {
  const _TurnBanner({super.key, required this.turn, required this.inCheck});

  final PieceColor turn;
  final bool inCheck;

  @override
  Widget build(BuildContext context) {
    final accent = inCheck ? AppColors.ruby : AppColors.gold;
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
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: turn == PieceColor.white
                  ? const Color(0xFF8FA0B8)
                  : const Color(0xFF8FA0B8),
            ),
            alignment: Alignment.center,
            child: PieceGlyph(type: PieceType.king, color: turn, size: 40),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${turn.label} to move',
                  style: const TextStyle(
                      fontSize: 21, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 2),
                Text(
                  inCheck ? 'Check! Protect your king.' : 'Your turn — make a move.',
                  style: TextStyle(
                    fontSize: 13,
                    color: inCheck ? AppColors.ruby : AppColors.textMuted,
                    fontWeight: inCheck ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 58),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      ),
      onPressed: onPressed,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 22),
          const SizedBox(height: 3),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}
