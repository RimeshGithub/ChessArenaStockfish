import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Full-screen "get ready" countdown shown over a game that is about to
/// begin. It swallows all taps, so nothing underneath can be touched.
///
/// Purely visual: the owner decides how many seconds are left and when the
/// game actually starts.
class StartCountdownOverlay extends StatelessWidget {
  const StartCountdownOverlay({
    super.key,
    required this.secondsLeft,
    this.caption = 'Game starts in',
  });

  final int secondsLeft;
  final String caption;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      label: '$caption $secondsLeft',
      child: Container(
        color: const Color(0xCC0B1220),
        alignment: Alignment.center,
        // An opaque, hit-testable layer: absorbs taps meant for the board.
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {},
          child: SizedBox.expand(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(caption,
                    style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textMuted)),
                const SizedBox(height: 12),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 250),
                  transitionBuilder: (child, anim) => ScaleTransition(
                    scale: Tween<double>(begin: 0.6, end: 1).animate(anim),
                    child: FadeTransition(opacity: anim, child: child),
                  ),
                  child: Text(
                    '$secondsLeft',
                    key: ValueKey(secondsLeft),
                    style: const TextStyle(
                      fontSize: 120,
                      height: 1,
                      fontWeight: FontWeight.w900,
                      color: AppColors.gold,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                const Text('Get ready...',
                    style: TextStyle(fontSize: 16, color: AppColors.textMuted)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// How long the pre-game countdown lasts in online games.
const int kStartCountdownSeconds = 5;

/// ...and in Local Multiplayer (pass and play), where it is shorter.
const int kLocalStartCountdownSeconds = 3;
