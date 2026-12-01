import 'dart:async';

import 'package:flutter/material.dart';

import '../widgets/appearance_sheet.dart';
import '../ai/ai_engine.dart';
import '../ai/ai_service.dart';
import '../chess/models.dart';
import '../analysis/analysis_cache.dart';
import '../analysis/analysis_models.dart';
import '../analysis/game_sources.dart';
import '../analysis/move_class.dart';
import '../chess/notation.dart';
import '../offline/offline_controller.dart';
import '../offline/offline_game.dart';
import '../services/custom_board_store.dart';
import '../services/game_history_store.dart';
import '../services/models.dart' show MoveRecord;
import '../theme/app_theme.dart';
import '../theme/board_theme.dart';
import '../widgets/analyze_game_button.dart';
import '../widgets/chess_board.dart';
import '../widgets/glass_card.dart';
import '../widgets/move_history.dart';
import '../widgets/outcome_banner.dart';
import '../widgets/player_bar.dart';
import 'offline_setup_screen.dart';

/// A game against the computer. Entirely local: no Firebase, no network.
class OfflineGameScreen extends StatefulWidget {
  const OfflineGameScreen({
    super.key,
    required this.playerColor,
    required this.difficulty,
    this.aiService,
    this.playerName = 'You',
    this.customBoard,
  });

  final PieceColor playerColor;
  final AiDifficulty difficulty;
  final String playerName;

  /// Play this saved custom board instead of the standard start.
  final CustomBoard? customBoard;

  /// Lets tests (or a future engine) be injected; defaults to the built-in one.
  final AiService? aiService;

  @override
  State<OfflineGameScreen> createState() => _OfflineGameScreenState();
}

class _OfflineGameScreenState extends State<OfflineGameScreen> {
  late final OfflineGameController _c;
  bool _piecesPreloaded = false;

  @override
  void initState() {
    super.initState();
    _c = OfflineGameController(
      playerColor: widget.playerColor,
      difficulty: widget.difficulty,
      initialBoard: widget.customBoard?.board,
      ai: widget.aiService,
    );
    _c.addListener(_syncHistory);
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
    _c.dispose();
    super.dispose();
  }

  // -------------------------------------------------------------- derived

  final HistoryRecorder _history = HistoryRecorder(GameMode.computer);

  /// Saves the finished game to the history (and drops it again on undo).
  void _syncHistory() => _history.update(
        isOver: _game.isOver,
        build: _analyzable,
        me: _me,
      );

  OfflineGame get _game => _c.game;
  PieceColor get _me => widget.playerColor;
  String get _computerName => 'Computer (${widget.difficulty.label})';

  bool get _inProgress => _game.moves.isNotEmpty && !_game.isOver;

  List<MoveRecord> get _records => [
        for (final m in _game.moves)
          MoveRecord(
            playerName: m.color == _me ? widget.playerName : 'Computer',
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
    final end = _game.end;
    if (end == null) return null;
    final level = widget.difficulty.label;
    switch (end) {
      case GameEnd.checkmate:
        final won = _game.winner == _me;
        return OutcomeInfo(
          won ? 'Checkmate! You win!' : 'Checkmate! You lose!',
          won
              ? 'You beat the Computer ($level).'
              : 'The Computer ($level) wins this one.',
          destructive: !won,
        );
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
    return ok == true;
  }

  Future<void> _onBack() async {
    if (_inProgress &&
        !await _confirm('Leave this game?',
            'Your game against the computer will be lost.', 'Leave')) {
      return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _restart() async {
    if (_inProgress &&
        !await _confirm('Restart the game?',
            'The current game will be lost.', 'Restart')) {
      return;
    }
    _c.restart();
  }

  Future<void> _newGame() async {
    if (_inProgress &&
        !await _confirm('Start a new game?',
            'The current game will be lost.', 'Continue')) {
      return;
    }
    if (!mounted) return;
    unawaited(Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
      builder: (_) => OfflineSetupScreen(
        playerName: widget.playerName,
        customBoard: widget.customBoard,
      ),
    )));
  }

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _c,
      builder: (context, _) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _onBack();
        },
        child: Scaffold(
          body: SafeArea(
            child: LayoutBuilder(builder: (context, c) {
              final wide = c.maxWidth >= 900 && c.maxWidth > c.maxHeight * 1.05;
              return wide ? _wideLayout(c) : _narrowLayout(c);
            }),
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------ shared UI pieces

  Widget _board() {
    return ChessBoardView(
      board: _game.board,
      currentTurn: _game.turn,
      playerColor: _me,
      onMove: (from, to, promotion) => _c.playerMove(
        from,
        to,
        promotion: promotion ?? PieceType.queen,
      ),
      isGameOver: _game.isOver,
      lastMoveFrom: _game.lastFrom,
      lastMoveTo: _game.lastTo,
      checkedKing: _game.checkedKing,
    );
  }

  Widget _playerBar({required bool top}) {
    final color = top ? _me.opposite : _me;
    final isComputer = color == _c.computerColor;
    return PlayerBar(
      name: isComputer ? _computerName : widget.playerName,
      color: color,
      board: _game.board,
      capturedPerPly: [for (final m in _records) m.captured],
      startBoard: widget.customBoard?.board,
      isTurn: !_game.isOver && _game.turn == color,
      isYou: !isComputer,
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
      ],
    );
  }

  Widget _statusCard() {
    return GlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text.rich(
            TextSpan(children: [
              const TextSpan(
                  text: 'You', style: TextStyle(fontWeight: FontWeight.w800)),
              TextSpan(
                  text: ' (${_me.label})  vs  ',
                  style: const TextStyle(color: AppColors.textMuted)),
              TextSpan(
                  text: 'Computer',
                  style: const TextStyle(fontWeight: FontWeight.w800)),
              TextSpan(
                  text: ' (${widget.difficulty.label})',
                  style: const TextStyle(color: AppColors.textMuted)),
            ]),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          // const Text(
          //   'Offline game',
          //   textAlign: TextAlign.center,
          //   style: TextStyle(fontSize: 13, color: AppColors.textMuted),
          // ),
          if (!_game.isOver) ...[
            const SizedBox(height: 12),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: _statusChip(),
            ),
          ],
        ],
      ),
    );
  }

  Widget _statusChip() {
    if (_c.isThinking || _game.turn == _c.computerColor) {
      return const _StatusChip(
        key: ValueKey('thinking'),
        color: AppColors.gold,
        label: 'Computer is thinking…',
        leading: SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(
            strokeWidth: 2.2,
            color: AppColors.gold,
          ),
        ),
      );
    }
    if (_game.isCheck) {
      return const _StatusChip(
        key: ValueKey('check'),
        color: AppColors.ruby,
        label: 'Check! Your move',
        leading: Icon(Icons.warning_amber_rounded,
            size: 18, color: AppColors.ruby),
      );
    }
    return const _StatusChip(
      key: ValueKey('turn'),
      color: AppColors.emerald,
      label: 'Your turn',
      leading: Icon(Icons.touch_app_outlined,
          size: 18, color: AppColors.emerald),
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
            bottom: _me,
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
        whiteName: _me == PieceColor.white ? widget.playerName : _computerName,
        blackName: _me == PieceColor.black ? widget.playerName : _computerName,
      );

  /// Review verdicts for the move list, once the game has been analysed.
  List<MoveClass?>? get _classes =>
      _game.isOver && _game.moves.isNotEmpty ? classesFor(_analyzable()) : null;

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
            icon: Icons.tune_rounded,
            label: 'New game',
            onPressed: _newGame,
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
                _statusCard(),
                const SizedBox(height: 14),
                if (_game.isOver) ...[
                  _banner(),
                  const SizedBox(height: 14),
                ],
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
            _statusCard(),
            const SizedBox(height: 12),
            if (_game.isOver) ...[
              _banner(),
              const SizedBox(height: 12),
            ],
            _playerBar(top: true),
            const SizedBox(height: 10),
            AspectRatio(aspectRatio: 1, child: _board()),
            const SizedBox(height: 10),
            _playerBar(top: false),
            const SizedBox(height: 14),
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

class _StatusChip extends StatelessWidget {
  const _StatusChip({
    super.key,
    required this.color,
    required this.label,
    required this.leading,
  });

  final Color color;
  final String label;
  final Widget leading;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          leading,
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: color, fontWeight: FontWeight.w700, fontSize: 14),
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
