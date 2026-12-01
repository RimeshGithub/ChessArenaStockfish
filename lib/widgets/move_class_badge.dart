import 'package:flutter/material.dart';

import '../analysis/move_class.dart';

/// The colour of [cls]'s badge.
Color moveClassColor(MoveClass cls) => Color(cls.colorValue);

/// The round coloured badge shown beside a move: "!!" for brilliant, a star
/// for best, "??" for a blunder, and so on.
class MoveClassBadge extends StatelessWidget {
  const MoveClassBadge({super.key, required this.cls, this.size = 20});

  final MoveClass cls;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = moveClassColor(cls);
    // Yellow needs dark ink to stay readable.
    final ink = cls == MoveClass.inaccuracy
        ? const Color(0xFF3A2D00)
        : Colors.white;

    Widget glyph;
    switch (cls) {
      case MoveClass.best:
        glyph = Icon(Icons.star_rounded, size: size * 0.68, color: ink);
      case MoveClass.excellent:
        glyph = Icon(Icons.thumb_up_alt_rounded, size: size * 0.58, color: ink);
      case MoveClass.good:
        glyph = Icon(Icons.check_rounded, size: size * 0.7, color: ink);
      case MoveClass.miss:
        glyph = Icon(Icons.close_rounded, size: size * 0.7, color: ink);
      case MoveClass.brilliant:
      case MoveClass.great:
      case MoveClass.inaccuracy:
      case MoveClass.mistake:
      case MoveClass.blunder:
        final text = cls.symbol;
        glyph = Text(
          text,
          style: TextStyle(
            color: ink,
            fontWeight: FontWeight.w900,
            fontSize: size * (text.length > 1 ? 0.5 : 0.62),
            height: 1,
            letterSpacing: -0.5,
          ),
        );
    }

    return Semantics(
      label: cls.label,
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.35),
              blurRadius: size * 0.2,
              offset: Offset(0, size * 0.06),
            ),
          ],
        ),
        child: glyph,
      ),
    );
  }
}
