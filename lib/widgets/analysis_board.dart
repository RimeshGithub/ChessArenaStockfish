import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../analysis/analysis_models.dart';
import '../analysis/move_class.dart';
import '../chess/models.dart';
import '../theme/app_theme.dart';
import 'chess_board.dart';
import 'move_class_badge.dart';

/// A read-only board for the game review: shows [board], highlights the last
/// move, puts the move's class badge on its destination square and can draw
/// an arrow (the engine's preferred move).
class AnalysisBoard extends StatelessWidget {
  const AnalysisBoard({
    super.key,
    required this.board,
    required this.turn,
    required this.orientation,
    this.lastFrom,
    this.lastTo,
    this.checkedKing,
    this.badge,
    this.arrowFrom,
    this.arrowTo,
  });

  final Board board;

  /// The side to move in this position.
  final PieceColor turn;

  /// The side drawn at the bottom.
  final PieceColor orientation;

  final Position? lastFrom;
  final Position? lastTo;
  final Position? checkedKing;

  /// Class badge drawn on the corner of [lastTo].
  final MoveClass? badge;

  final Position? arrowFrom;
  final Position? arrowTo;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final side = constraints.biggest.shortestSide;
        if (!side.isFinite || side <= 0) return const SizedBox.shrink();
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final g = ChessBoardView.layoutFor(side, dpr);
        // The squares start this far from the top-left of the box.
        final origin = (side - g.outer) / 2 + g.frame;
        final flipped = orientation == PieceColor.black;

        Offset topLeft(Position p) {
          final col = flipped ? 7 - p.col : p.col;
          final row = flipped ? 7 - p.row : p.row;
          return Offset(origin + col * g.square, origin + row * g.square);
        }

        Offset centre(Position p) =>
            topLeft(p) + Offset(g.square / 2, g.square / 2);

        final to = lastTo;
        final badgeSize = g.square * 0.5;
        final Widget? badgeWidget;
        if (badge != null && to != null) {
          final tl = topLeft(to);
          final left = math.min(
            tl.dx + g.square - badgeSize * 0.7,
            side - badgeSize,
          );
          final top = math.max(tl.dy - badgeSize * 0.3, 0.0);
          badgeWidget = Positioned(
            left: left,
            top: top,
            child: IgnorePointer(
              child: MoveClassBadge(cls: badge!, size: badgeSize),
            ),
          );
        } else {
          badgeWidget = null;
        }

        final af = arrowFrom;
        final at = arrowTo;

        return Stack(
          children: [
            Positioned.fill(
              child: ChessBoardView(
                board: board,
                currentTurn: turn,
                playerColor: orientation,
                orientation: orientation,
                onMove: (_, __, ___) {},
                isGameOver: true, // inert: this board is only for looking
                lastMoveFrom: lastFrom,
                lastMoveTo: lastTo,
                checkedKing: checkedKing,
              ),
            ),
            if (af != null && at != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _ArrowPainter(
                      from: centre(af),
                      to: centre(at),
                      thickness: g.square * 0.17,
                      color: const Color(0xFF81B64C).withValues(alpha: 0.88),
                    ),
                  ),
                ),
              ),
            if (badgeWidget != null) badgeWidget,
          ],
        );
      },
    );
  }
}

class _ArrowPainter extends CustomPainter {
  _ArrowPainter({
    required this.from,
    required this.to,
    required this.thickness,
    required this.color,
  });

  final Offset from;
  final Offset to;
  final double thickness;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final delta = to - from;
    final length = delta.distance;
    if (length < 1) return;
    final dir = delta / length;
    final normal = Offset(-dir.dy, dir.dx);
    final headLen = thickness * 2.1;
    final headHalf = thickness * 1.25;
    final shaftEnd = to - dir * headLen;
    // Start a little away from the centre so the piece stays visible.
    final start = from + dir * (thickness * 0.9);

    final path = Path()
      ..moveTo(
        start.dx + normal.dx * thickness / 2,
        start.dy + normal.dy * thickness / 2,
      )
      ..lineTo(
        shaftEnd.dx + normal.dx * thickness / 2,
        shaftEnd.dy + normal.dy * thickness / 2,
      )
      ..lineTo(
        shaftEnd.dx + normal.dx * headHalf,
        shaftEnd.dy + normal.dy * headHalf,
      )
      ..lineTo(to.dx, to.dy)
      ..lineTo(
        shaftEnd.dx - normal.dx * headHalf,
        shaftEnd.dy - normal.dy * headHalf,
      )
      ..lineTo(
        shaftEnd.dx - normal.dx * thickness / 2,
        shaftEnd.dy - normal.dy * thickness / 2,
      )
      ..lineTo(
        start.dx - normal.dx * thickness / 2,
        start.dy - normal.dy * thickness / 2,
      )
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_ArrowPainter old) =>
      old.from != from ||
      old.to != to ||
      old.thickness != thickness ||
      old.color != color;
}

/// The vertical evaluation bar beside the board: the light part is White's
/// share, the dark part Black's. The evaluation is written in the leading
/// side's part.
class EvalBar extends StatelessWidget {
  const EvalBar({
    super.key,
    required this.eval,
    required this.whiteAtBottom,
    this.width = 26,
  });

  final Eval eval;
  final bool whiteAtBottom;
  final double width;

  @override
  Widget build(BuildContext context) {
    final share = eval.whiteWin.clamp(0.03, 0.97);
    final whiteLeads = eval.cp >= 0;
    // The leading side's part is at the bottom when it is the side at the
    // bottom of the board.
    final labelAtBottom = whiteLeads == whiteAtBottom;
    const light = Color(0xFFEDEDED);
    const dark = Color(0xFF302E2B);

    return SizedBox(
      width: width,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(end: share),
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOut,
          builder: (context, v, _) => Stack(
            fit: StackFit.expand,
            children: [
              const ColoredBox(color: dark),
              Align(
                alignment: whiteAtBottom
                    ? Alignment.bottomCenter
                    : Alignment.topCenter,
                child: FractionallySizedBox(
                  heightFactor: v,
                  widthFactor: 1,
                  child: const ColoredBox(color: light),
                ),
              ),
              Align(
                alignment: labelAtBottom
                    ? Alignment.bottomCenter
                    : Alignment.topCenter,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 4,
                    horizontal: 1,
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      eval.text,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: whiteLeads ? const Color(0xFF302E2B) : light,
                      ),
                    ),
                  ),
                ),
              ),
              Center(
                child: Container(
                  height: 1,
                  color: AppColors.gold.withValues(alpha: 0.55),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
