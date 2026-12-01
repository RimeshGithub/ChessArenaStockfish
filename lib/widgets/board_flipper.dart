import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../chess/models.dart';

/// Builds the content for a given board orientation. [busy] is true while the
/// turn-around is pending or running, so the board can ignore taps meanwhile.
typedef FlipBuilder = Widget Function(
  BuildContext context,
  PieceColor shown,
  bool busy,
);

/// Turns whatever it wraps around when [target] changes — the way you would
/// spin a physical board to face the other player.
///
/// It plays as a spin in the plane of the screen (rotation about the z axis):
/// after a short [delay] (so both players can see the move that was just made)
/// the content spins and shrinks to a point, the orientation is swapped at that
/// instant — when nothing is visible — and it spins back out to full size. So
/// pieces, highlights and coordinates always change together, and nothing
/// ever appears upside-down or jumps.
///
/// With the system's "reduce motion" setting on, it swaps instantly.
class BoardFlipper extends StatefulWidget {
  const BoardFlipper({
    super.key,
    required this.target,
    required this.builder,
    this.delay = const Duration(milliseconds: 380),
    this.duration = const Duration(milliseconds: 520),
  });

  /// The side that should end up at the bottom.
  final PieceColor target;
  final FlipBuilder builder;
  final Duration delay;
  final Duration duration;

  @override
  State<BoardFlipper> createState() => _BoardFlipperState();
}

class _BoardFlipperState extends State<BoardFlipper>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim =
      AnimationController(vsync: this, duration: widget.duration);

  late PieceColor _shown = widget.target;
  Timer? _delayTimer;
  bool _waiting = false; // delay running, animation not started yet
  bool _swapped = false; // orientation already swapped in this animation

  @override
  void initState() {
    super.initState();
    _anim.addListener(_onTick);
  }

  @override
  void didUpdateWidget(covariant BoardFlipper old) {
    super.didUpdateWidget(old);
    // A rebuild is already under way, so state can be assigned directly.
    if (widget.target != old.target) _sync(duringUpdate: true);
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    _anim.dispose();
    super.dispose();
  }

  bool get _busy => _waiting || _anim.isAnimating || _shown != widget.target;

  /// Brings the shown orientation in line with [BoardFlipper.target]. Safe to
  /// call at any time; if a flip is already under way it re-checks when done.
  void _sync({bool duringUpdate = false}) {
    if (_waiting || _anim.isAnimating) return;
    if (_shown == widget.target) return;

    void apply(VoidCallback change) =>
        duringUpdate ? change() : setState(change);

    if (MediaQuery.disableAnimationsOf(context)) {
      apply(() => _shown = widget.target);
      return;
    }

    apply(() => _waiting = true);
    _delayTimer = Timer(widget.delay, () {
      if (!mounted) return;
      _waiting = false;
      if (_shown == widget.target) {
        setState(() {}); // target flipped back during the delay: nothing to do
        return;
      }
      _swapped = false;
      _anim.forward(from: 0).whenComplete(() {
        if (!mounted) return;
        setState(() {});
        _sync(); // the target may have changed again while we were turning
      });
    });
  }

  void _onTick() {
    if (!_swapped && _anim.value >= 0.5) {
      _swapped = true;
      setState(() => _shown = widget.target);
    }
  }

  @override
  Widget build(BuildContext context) {
    final content = widget.builder(context, _shown, _busy);

    return AnimatedBuilder(
      animation: _anim,
      child: content,
      builder: (context, child) {
        // Ease the whole turn, then split it in two halves around t = 0.5:
        //   first half : rotate 0 -> 90 degrees while shrinking to nothing
        //   second half: rotate -90 -> 0 degrees while growing back
        // The orientation is swapped at the midpoint (see _onTick), when the
        // board has scaled down to a point, so the swap is never visible.
        final t = Curves.easeInOut.transform(_anim.value);
        final angle = t < 0.5 ? t * math.pi : (t - 1) * math.pi;
        const scale = 1.0;
        return Transform.scale(
          scale: scale,
          child: Transform.rotate(angle: angle, child: child),
        );
      },
    );
  }
}
