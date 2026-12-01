import 'dart:async';
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';

import '../chess/chess_clock.dart';
import '../chess/models.dart';
import '../chess/time_control.dart';
import '../theme/app_theme.dart';

/// One side's countdown. It polls [ChessClock] ten times a second and only
/// rebuilds itself, so the rest of the screen isn't repainted on every tick.
class ClockDisplay extends StatefulWidget {
  const ClockDisplay({super.key, required this.clock, required this.color});

  final ChessClock clock;
  final PieceColor color;

  @override
  State<ClockDisplay> createState() => _ClockDisplayState();
}

class _ClockDisplayState extends State<ClockDisplay> {
  Timer? _timer;
  String _shown = '';

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!mounted) return;
      final text = formatClockTime(widget.clock.remainingMs(widget.color));
      if (text != _shown) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final clock = widget.clock;
    final ms = clock.remainingMs(widget.color);
    _shown = formatClockTime(ms);

    final active = clock.isRunning && clock.turn == widget.color;
    final expired = ms <= 0;
    final low = ms <= 10000;

    final Color accent;
    if (expired || (active && low)) {
      accent = AppColors.ruby;
    } else if (active) {
      accent = AppColors.gold;
    } else {
      accent = AppColors.textMuted;
    }

    return Semantics(
      label: '${widget.color.label} clock',
      value: _shown,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        constraints: const BoxConstraints(minWidth: 78),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: active
              ? accent.withValues(alpha: 0.16)
              : AppColors.surfaceHigh.withValues(alpha: 0.6),
          border: Border.all(
            color: active ? accent : AppColors.outline,
            width: active ? 1.8 : 1,
          ),
        ),
        child: Text(
          _shown,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: active || expired ? accent : AppColors.textPrimary,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}
