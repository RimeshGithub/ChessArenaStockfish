import 'package:flutter/material.dart';

import '../analysis/analysis_models.dart';
import '../theme/app_theme.dart';
import 'move_class_badge.dart';

/// How the game's evaluation moved: the light area is White's advantage.
/// Notable moves (brilliant, great, mistakes, blunders, misses) are marked,
/// and tapping or dragging picks a position.
class EvalGraph extends StatelessWidget {
  const EvalGraph({
    super.key,
    required this.analysis,
    required this.selected,
    required this.onSelect,
    this.height = 96,
  });

  final GameAnalysis analysis;

  /// Index of the shown position, 0..moves.length.
  final int selected;
  final ValueChanged<int> onSelect;
  final double height;

  @override
  Widget build(BuildContext context) {
    final n = analysis.moves.length;
    return LayoutBuilder(
      builder: (context, c) {
        void pick(double dx) {
          if (n == 0 || c.maxWidth <= 0) return;
          onSelect((dx / c.maxWidth * n).round().clamp(0, n));
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => pick(d.localPosition.dx),
          onHorizontalDragUpdate: (d) => pick(d.localPosition.dx),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              height: height,
              width: double.infinity,
              child: CustomPaint(
                painter: _GraphPainter(analysis: analysis, selected: selected),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _GraphPainter extends CustomPainter {
  _GraphPainter({required this.analysis, required this.selected});

  final GameAnalysis analysis;
  final int selected;

  @override
  void paint(Canvas canvas, Size size) {
    final n = analysis.moves.length;
    final evals = analysis.evals;
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFF302E2B),
    );
    if (n == 0 || evals.length < 2) return;

    double x(int k) => k / n * size.width;
    double y(int k) => (1 - evals[k].whiteWin) * size.height;

    final area = Path()..moveTo(0, size.height);
    for (var k = 0; k <= n; k++) {
      area.lineTo(x(k), y(k));
    }
    area
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(area, Paint()..color = const Color(0xFFEDEDED));

    // Level line.
    canvas.drawLine(
      Offset(0, size.height / 2),
      Offset(size.width, size.height / 2),
      Paint()
        ..color = AppColors.gold.withValues(alpha: 0.5)
        ..strokeWidth = 1,
    );

    // Notable moves.
    for (final m in analysis.moves) {
      if (!m.cls.isHighlight) continue;
      final k = m.ply + 1;
      final p = Offset(x(k), y(k));
      canvas.drawCircle(
        p,
        4.6,
        Paint()..color = Colors.black.withValues(alpha: 0.5),
      );
      canvas.drawCircle(p, 3.6, Paint()..color = moveClassColor(m.cls));
    }

    // The shown position.
    final sx = x(selected.clamp(0, n));
    canvas.drawLine(
      Offset(sx, 0),
      Offset(sx, size.height),
      Paint()
        ..color = AppColors.gold
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_GraphPainter old) =>
      old.analysis != analysis || old.selected != selected;
}
