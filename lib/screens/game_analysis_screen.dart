import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../analysis/analysis_cache.dart';
import '../analysis/analysis_models.dart';
import '../analysis/game_analyzer.dart';
import '../analysis/move_class.dart';
import '../chess/models.dart';
import '../chess/move_validation.dart';
import '../theme/app_theme.dart';
import '../theme/board_theme.dart';
import '../widgets/analysis_board.dart';
import '../widgets/chess_piece_view.dart';
import '../widgets/eval_graph.dart';
import '../widgets/glass_card.dart';
import '../widgets/move_class_badge.dart';

/// The post-game review: every move classified (Brilliant … Blunder, Miss),
/// the evaluation after each move, both players' accuracy, and the chances
/// that were missed.
///
/// The engine runs in the background (see [GameAnalysisJob]); the screen shows
/// its progress and then the finished review. Left / Right arrow keys step
/// through the game on desktop.
class GameAnalysisScreen extends StatefulWidget {
  const GameAnalysisScreen({
    super.key,
    required this.game,
    this.initialLevel = AnalysisLevel.standard,
    this.bottom = PieceColor.white,
  });

  final AnalyzableGame game;
  final AnalysisLevel initialLevel;

  /// The side drawn at the bottom of the board at first.
  final PieceColor bottom;

  @override
  State<GameAnalysisScreen> createState() => _GameAnalysisScreenState();
}

class _GameAnalysisScreenState extends State<GameAnalysisScreen> {
  static const double _rowHeight = 40;

  GameAnalysisJob? _job;
  StreamSubscription<double>? _sub;
  GameAnalysis? _analysis;
  Object? _error;
  double _progress = 0;

  late AnalysisLevel _level = widget.initialLevel;
  late PieceColor _bottom = widget.bottom;

  /// The shown position: 0 = the start, k = after k moves.
  int _ply = 0;
  bool _showBest = false;

  final FocusNode _focus = FocusNode();
  final ScrollController _scroll = ScrollController();
  bool _piecesPreloaded = false;

  @override
  void initState() {
    super.initState();
    _launch(_level);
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
    _stop();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------- analysis

  void _stop() {
    _sub?.cancel();
    _sub = null;
    _job?.cancel();
    _job = null;
  }

  /// Shows the cached review for [level] or starts analysing. Only assigns
  /// fields: callers wrap it in `setState` when needed.
  void _launch(AnalysisLevel level) {
    _stop();
    _level = level;
    _error = null;
    _progress = 0;
    final cached = AnalysisCache.instance.get(widget.game, level);
    _analysis = cached;
    _ply = 0;
    if (cached != null) return;

    final job = GameAnalysisJob.start(widget.game, level: level);
    _job = job;
    _sub = job.progress.listen((p) {
      if (mounted && _job == job) setState(() => _progress = p);
    });
    job.result
        .then((a) {
          if (!mounted || _job != job) return;
          AnalysisCache.instance.put(a);
          setState(() {
            _analysis = a;
            _job = null;
          });
        })
        .catchError((Object e) {
          if (!mounted || _job != job || e is AnalysisCancelled) return;
          setState(() {
            _error = e;
            _job = null;
          });
        });
  }

  // ----------------------------------------------------------- navigation

  void _goto(int ply, {bool? showBest}) {
    final a = _analysis;
    if (a == null) return;
    setState(() {
      _ply = ply.clamp(0, a.moves.length);
      if (showBest != null) _showBest = showBest;
    });
    if (_ply > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToPly());
    }
  }

  void _scrollToPly() {
    if (!_scroll.hasClients || _ply == 0) return;
    final row = (_ply - 1) ~/ 2;
    final target = row * _rowHeight - _rowHeight * 2;
    _scroll.animateTo(
      target.clamp(0.0, _scroll.position.maxScrollExtent),
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
    );
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final a = _analysis;
    if (a == null) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      _goto(_ply - 1);
    } else if (key == LogicalKeyboardKey.arrowRight) {
      _goto(_ply + 1);
    } else if (key == LogicalKeyboardKey.home) {
      _goto(0);
    } else if (key == LogicalKeyboardKey.end) {
      _goto(a.moves.length);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Focus(
          focusNode: _focus,
          autofocus: true,
          onKeyEvent: _onKey,
          child: LayoutBuilder(
            builder: (context, c) {
              final a = _analysis;
              if (_error != null) return _centered(_errorCard());
              if (a == null) return _centered(_loadingCard());
              if (a.moves.isEmpty) return _centered(_emptyCard());
              final wide = c.maxWidth >= 900 && c.maxWidth > c.maxHeight * 1.05;
              return wide ? _wide(a, c) : _narrow(a, c);
            },
          ),
        ),
      ),
    );
  }

  Widget _centered(Widget child) => Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      children: [
        Align(alignment: Alignment.centerLeft, child: _header()),
        Expanded(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: child,
            ),
          ),
        ),
      ],
    ),
  );

  // ------------------------------------------------------ status screens

  Widget _loadingCard() {
    final n = widget.game.moves.length;
    return GlassCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.analytics_rounded, size: 46, color: AppColors.gold),
          const SizedBox(height: 14),
          const Text(
            'Analyzing your game…',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Text(
            '${(_progress * n).round()} of $n moves · ${_level.label}',
            style: const TextStyle(color: AppColors.textMuted),
          ),
          const SizedBox(height: 18),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: _progress <= 0 ? null : _progress,
              minHeight: 8,
            ),
          ),
          const SizedBox(height: 18),
          OutlinedButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }

  Widget _errorCard() {
    return GlassCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.error_outline_rounded,
            size: 44,
            color: AppColors.ruby,
          ),
          const SizedBox(height: 12),
          const Text(
            'This game could not be analyzed',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Text(
            '$_error',
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.textMuted),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () => setState(() => _launch(_level)),
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Try again'),
          ),
        ],
      ),
    );
  }

  Widget _emptyCard() {
    return const GlassCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.hourglass_empty_rounded,
            size: 44,
            color: AppColors.textMuted,
          ),
          SizedBox(height: 12),
          Text(
            'No moves to analyze',
            style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
          ),
          SizedBox(height: 6),
          Text(
            'Play a few moves first, then come back for the review.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------- layouts

  Widget _wide(GameAnalysis a, BoxConstraints c) {
    const pad = 24.0;
    const panelWidth = 420.0;
    const extras = 2 * 48.0 + 2 * 10.0; // name strips and gaps
    const barAndGap = 26.0 + 10.0;
    final side = math
        .min(
          c.maxHeight - pad * 2 - extras,
          c.maxWidth - panelWidth - pad * 3 - barAndGap,
        )
        .clamp(280.0, 900.0);

    return Padding(
      padding: const EdgeInsets.all(pad),
      child: Row(
        children: [
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                child: SizedBox(
                  width: side + barAndGap,
                  child: _boardColumn(a, side),
                ),
              ),
            ),
          ),
          const SizedBox(width: pad),
          SizedBox(
            width: panelWidth,
            child: ListView(
              children: [
                _header(),
                const SizedBox(height: 14),
                _summaryCard(a),
                const SizedBox(height: 14),
                _moveCard(a),
                const SizedBox(height: 14),
                _graphCard(a),
                const SizedBox(height: 14),
                _moveList(a, 260),
                const SizedBox(height: 14),
                _missedCard(a),
                const SizedBox(height: 14),
                _levelCard(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _narrow(GameAnalysis a, BoxConstraints c) {
    final pad = c.maxWidth >= 600 ? 24.0 : 12.0;
    const barAndGap = 26.0 + 10.0;
    final side = math.min(c.maxWidth - pad * 2 - barAndGap, 600.0);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: ListView(
          padding: EdgeInsets.all(pad),
          children: [
            _header(),
            const SizedBox(height: 12),
            _summaryCard(a),
            const SizedBox(height: 12),
            Center(
              child: SizedBox(
                width: side + barAndGap,
                child: _boardColumn(a, side),
              ),
            ),
            const SizedBox(height: 12),
            _moveCard(a),
            const SizedBox(height: 12),
            _graphCard(a),
            const SizedBox(height: 12),
            _moveList(a, 240),
            const SizedBox(height: 12),
            _missedCard(a),
            const SizedBox(height: 12),
            _levelCard(),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------ the board

  Widget _boardColumn(GameAnalysis a, double side) {
    final move = _ply == 0 ? null : a.moves[_ply - 1];
    final board = a.boards[_ply];
    final turn = a.game.sideAt(_ply);
    final best = (_showBest && move != null && !move.playedBest) ? move : null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _strip(a, _bottom.opposite),
        const SizedBox(height: 10),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: side,
              child: EvalBar(
                eval: a.evals[_ply],
                whiteAtBottom: _bottom == PieceColor.white,
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: side,
              height: side,
              child: AnalysisBoard(
                board: board,
                turn: turn,
                orientation: _bottom,
                lastFrom: move?.from,
                lastTo: move?.to,
                checkedKing: (move != null && move.isCheck)
                    ? findKing(board, turn)
                    : null,
                badge: move?.cls,
                arrowFrom: best?.bestFrom,
                arrowTo: best?.bestTo,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _strip(a, _bottom),
      ],
    );
  }

  /// Name plate with the player's accuracy.
  Widget _strip(GameAnalysis a, PieceColor c) {
    final acc = a.accuracyOf(c);
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.outline),
      ),
      child: Row(
        children: [
          PieceGlyph(type: PieceType.king, color: c, size: 28),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              a.game.nameOf(c),
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          if (acc != null)
            Text(
              '${acc.toStringAsFixed(1)}%',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                color: _accuracyColor(acc),
              ),
            ),
        ],
      ),
    );
  }

  Color _accuracyColor(double acc) {
    if (acc >= 85) return AppColors.emerald;
    if (acc >= 65) return AppColors.gold;
    return AppColors.ruby;
  }

  // -------------------------------------------------------------- header

  Widget _header() {
    final g = widget.game;
    final result = !g.isOver
        ? 'In progress'
        : (g.winner == null ? 'Draw' : '${g.winner!.label} won');
    return Row(
      children: [
        IconButton.filledTonal(
          tooltip: 'Back',
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Game Review',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
              ),
              Text(
                '${g.whiteName} vs ${g.blackName}\n$result',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ------------------------------------------------------------- summary

  Widget _summaryCard(GameAnalysis a) {
    return GlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(child: _accuracyBox(a, PieceColor.white)),
              const SizedBox(width: 12),
              Expanded(child: _accuracyBox(a, PieceColor.black)),
            ],
          ),
          const SizedBox(height: 14),
          _countsTable(a),
        ],
      ),
    );
  }

  Widget _accuracyBox(GameAnalysis a, PieceColor c) {
    final white = c == PieceColor.white;
    final acc = a.accuracyOf(c);
    final acpl = a.acplOf(c);
    final ink = white ? const Color(0xFF1F1D1B) : const Color(0xFFF1F5F9);
    final sub = white ? const Color(0xFF55524E) : AppColors.textMuted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: white ? const Color(0xFFEDEDED) : const Color(0xFF1B1A18),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.outline),
      ),
      child: Column(
        children: [
          Text(
            a.game.nameOf(c),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: sub,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            acc == null ? '—' : '${acc.toStringAsFixed(1)}%',
            style: TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w900,
              height: 1.05,
              color: ink,
            ),
          ),
          Text(
            'Accuracy',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: sub,
            ),
          ),
          if (acpl != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                'Avg. loss ${acpl.round()} cp',
                style: TextStyle(fontSize: 11.5, color: sub),
              ),
            ),
        ],
      ),
    );
  }

  Widget _countsTable(GameAnalysis a) {
    final white = a.countsOf(PieceColor.white);
    final black = a.countsOf(PieceColor.black);

    Widget cell(int n) => SizedBox(
      width: 56,
      child: Text(
        '$n',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontWeight: FontWeight.w700,
          color: n == 0 ? AppColors.textMuted : AppColors.textPrimary,
        ),
      ),
    );

    return Column(
      children: [
        const Row(
          children: [
            Spacer(),
            SizedBox(
              width: 56,
              child: Text(
                'White',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textMuted,
                ),
              ),
            ),
            SizedBox(
              width: 56,
              child: Text(
                'Black',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textMuted,
                ),
              ),
            ),
          ],
        ),
        for (final cls in MoveClass.display)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3.5),
            child: Row(
              children: [
                MoveClassBadge(cls: cls, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    cls.label,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: moveClassColor(cls),
                    ),
                  ),
                ),
                cell(white[cls] ?? 0),
                cell(black[cls] ?? 0),
              ],
            ),
          ),
      ],
    );
  }

  // --------------------------------------------------------- current move

  Widget _moveCard(GameAnalysis a) {
    final m = _ply == 0 ? null : a.moves[_ply - 1];
    return GlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _controls(a),
          const SizedBox(height: 14),
          if (m == null) ...[
            const Text(
              'Start of the game',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            const Text(
              'Step through with the arrows below, tap a move in the list, or '
              'tap the graph.',
              style: TextStyle(color: AppColors.textMuted),
            ),
          ] else ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MoveClassBadge(cls: m.cls, size: 36),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${m.numberedSan}  ·  ${m.headline}',
                        style: const TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (m.detail != null) ...[
                        const SizedBox(height: 3),
                        Text(
                          m.detail!,
                          style: const TextStyle(
                            color: AppColors.textMuted,
                            fontSize: 13.5,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _stat('Eval', m.evalAfter.text),
                _stat('Move accuracy', '${m.accuracy.round()}%'),
                _stat('Loss', '${m.cpLoss} cp'),
                if (m.isSacrifice) _stat('Material', 'sacrificed'),
              ],
            ),
            if (!m.playedBest && m.bestSan != null) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: () => setState(() => _showBest = !_showBest),
                icon: Icon(
                  _showBest
                      ? Icons.visibility_rounded
                      : Icons.visibility_outlined,
                ),
                label: Text('Best: ${m.bestSan}  (${m.evalBefore.text})'),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _stat(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.surfaceHigh,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
          const SizedBox(width: 6),
          Text(
            value,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }

  Widget _controls(GameAnalysis a) {
    final n = a.moves.length;
    Widget btn(IconData icon, String tip, VoidCallback? onTap) =>
        IconButton.filledTonal(
          tooltip: tip,
          onPressed: onTap,
          icon: Icon(icon),
        );

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        btn(
          Icons.first_page_rounded,
          'Start',
          _ply > 0 ? () => _goto(0) : null,
        ),
        btn(
          Icons.chevron_left_rounded,
          'Previous move',
          _ply > 0 ? () => _goto(_ply - 1) : null,
        ),
        btn(
          Icons.chevron_right_rounded,
          'Next move',
          _ply < n ? () => _goto(_ply + 1) : null,
        ),
        btn(Icons.last_page_rounded, 'End', _ply < n ? () => _goto(n) : null),
        btn(
          Icons.flip_rounded,
          'Flip board',
          () => setState(() => _bottom = _bottom.opposite),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------- graph

  Widget _graphCard(GameAnalysis a) {
    return GlassCard(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.show_chart_rounded, size: 18, color: AppColors.gold),
              SizedBox(width: 8),
              Text(
                'Evaluation',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 10),
          EvalGraph(analysis: a, selected: _ply, onSelect: _goto),
        ],
      ),
    );
  }

  // ------------------------------------------------------------ move list

  Widget _moveList(GameAnalysis a, double height) {
    final rows = (a.moves.length / 2).ceil();
    return GlassCard(
      padding: const EdgeInsets.fromLTRB(10, 16, 10, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              children: [
                Icon(
                  Icons.format_list_numbered_rounded,
                  size: 18,
                  color: AppColors.gold,
                ),
                SizedBox(width: 8),
                Text(
                  'Moves',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 0),
            child: SizedBox(
              height: height,
              child: ListView.builder(
                controller: _scroll,
                itemExtent: _rowHeight,
                itemCount: rows,
                itemBuilder: (_, i) {
                  final w = i * 2;
                  final b = w + 1;
                  return Row(
                    children: [
                      SizedBox(
                        width: 30,
                        child: Text(
                          '${i + 1}.',
                          style: const TextStyle(
                            color: AppColors.textMuted,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Expanded(child: _moveCell(a, w)),
                      Expanded(
                        child: b < a.moves.length
                            ? _moveCell(a, b)
                            : const SizedBox.shrink(),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _moveCell(GameAnalysis a, int index) {
    final m = a.moves[index];
    final selected = _ply == index + 1;
    return Padding(
      padding: const EdgeInsets.all(2),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => _goto(index + 1),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            color: selected ? AppColors.gold.withValues(alpha: 0.16) : null,
            border: Border.all(
              color: selected ? AppColors.gold : Colors.transparent,
            ),
          ),
          child: Row(
            children: [
              MoveClassBadge(cls: m.cls, size: 18),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  m.san,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              Text(
                m.evalAfter.text,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------ missed chances

  Widget _missedCard(GameAnalysis a) {
    final items = a.missedOpportunities;

    return GlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.flag_outlined,
                  size: 18, color: AppColors.gold),
              const SizedBox(width: 8),
              Text(
                'Missed opportunities (${items.length})',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (items.isEmpty)
            const Text(
              'Nothing significant was missed — nicely played!',
              style: TextStyle(color: AppColors.textMuted),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 200),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: items.length,
                itemBuilder: (context, index) =>
                    _missedTile(items[index]),
              ),
            ),
        ],
      ),
    );
  }

  Widget _missedTile(MoveAnalysis m) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => _goto(m.ply + 1, showBest: true),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MoveClassBadge(cls: m.cls, size: 24),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${m.numberedSan}  ·  ${m.color.label}',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  if (m.detail != null)
                    Text(
                      m.detail!,
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppColors.textMuted,
                      ),
                    ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
          ],
        ),
      ),
    );
  }

  // ----------------------------------------------------------- the depth

  Widget _levelCard() {
    return GlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.speed_rounded, size: 18, color: AppColors.gold),
              SizedBox(width: 8),
              Text(
                'Analysis depth',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SegmentedButton<AnalysisLevel>(
            showSelectedIcon: false,
            segments: [
              for (final l in AnalysisLevel.values)
                ButtonSegment<AnalysisLevel>(value: l, label: Text(l.label)),
            ],
            selected: {_level},
            onSelectionChanged: (s) {
              if (s.first != _level) setState(() => _launch(s.first));
            },
          ),
          const SizedBox(height: 8),
          Text(
            '${_level.description}. Deeper analysis finds more tactics, so '
            'brilliant moves and missed wins are spotted more reliably.',
            style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }
}
