import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Deep navy gradient with a faint checkerboard texture and soft gold glow.
class AppBackground extends StatelessWidget {
  const AppBackground({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [AppColors.bgTop, AppColors.bgMid, AppColors.bgBottom],
            ),
          ),
        ),
        Positioned(
          top: -160,
          right: -120,
          child: _glow(AppColors.gold.withValues(alpha: 0.12), 420),
        ),
        Positioned(
          bottom: -180,
          left: -140,
          child: _glow(const Color(0xFF3B82F6).withValues(alpha: 0.10), 460),
        ),
        const IgnorePointer(child: CustomPaint(painter: _CheckerPainter())),
        child,
      ],
    );
  }

  Widget _glow(Color color, double size) => IgnorePointer(
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(colors: [color, Colors.transparent]),
          ),
        ),
      );
}

class _CheckerPainter extends CustomPainter {
  const _CheckerPainter();

  @override
  void paint(Canvas canvas, Size size) {
    const cell = 64.0;
    final paint = Paint()..color = Colors.white.withValues(alpha: 0.018);
    for (var y = 0; y * cell < size.height; y++) {
      for (var x = 0; x * cell < size.width; x++) {
        if ((x + y).isEven) {
          canvas.drawRect(Rect.fromLTWH(x * cell, y * cell, cell, cell), paint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
