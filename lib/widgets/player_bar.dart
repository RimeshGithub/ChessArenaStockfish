import 'package:flutter/material.dart';

import '../chess/captured.dart';
import '../chess/models.dart';
import '../theme/app_theme.dart';
import 'chess_piece_view.dart';

/// Name plate shown above/below the board, with captured pieces and a
/// pulsing dot when it's that player's turn.
class PlayerBar extends StatelessWidget {
  const PlayerBar({
    super.key,
    required this.name,
    required this.color,
    required this.board,
    required this.isTurn,
    required this.isYou,
    this.clock,
    this.startBoard,
    this.capturedPerPly,
    this.online,
    this.offlineNote,
  });

  final String name;
  final PieceColor color;
  final Board board;
  final bool isTurn;
  final bool isYou;

  /// The position the game started from; null for the standard start. Used
  /// so custom boards show the right captured pieces.
  final Board? startBoard;

  /// The captured piece type of every move played so far, in order (null for
  /// moves that captured nothing). When given, the captured tray is read from
  /// this exact record, so a promoted piece that is captured shows as that
  /// piece rather than as a pawn. Without it the tray is worked out from the
  /// position alone.
  final List<PieceType?>? capturedPerPly;

  /// Online status of this player in a live online game: true = online,
  /// false = offline, null = don't show a status (local / computer games,
  /// spectators, games not yet running).
  final bool? online;

  /// Extra text next to "Offline", e.g. the seconds left before forfeit.
  final String? offlineNote;

  /// Countdown shown at the right edge in timed games (null when untimed).
  final Widget? clock;

  @override
  Widget build(BuildContext context) {
    // Pieces of the *opponent's* colour that this player has captured.
    final moves = capturedPerPly;
    final captured = moves != null
        ? capturedGroupsFromMoves(moves, color)
        : capturedGroupsOf(board, color.opposite, startBoard: startBoard);
    final initial = name.trim().isEmpty ? '?' : name.trim()[0].toUpperCase();

    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isTurn ? AppColors.gold : AppColors.outline,
          width: isTurn ? 1.5 : 1.5,
        ),
      ),
      child: Row(
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: color == PieceColor.white
                    ? const Color(0xFFF1F5F9)
                    : const Color(0xFF0B1220),
                child: Text(
                  initial,
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    color: color == PieceColor.white
                        ? const Color(0xFF0B1220)
                        : Colors.white,
                  ),
                ),
              ),
              if (online != null)
                Positioned(
                  right: -2,
                  bottom: -2,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 250),
                    width: 13,
                    height: 13,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: online! ? AppColors.emerald : AppColors.ruby,
                      border: Border.all(color: AppColors.surface, width: 2),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 10),
          Flexible(
            flex: 0,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: clock == null ? 160 : 110),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    isYou ? '$name (You)' : name,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 15),
                  ),
                  Text.rich(
                    TextSpan(
                      style: const TextStyle(
                          fontSize: 12, color: AppColors.textMuted),
                      children: [
                        TextSpan(text: color.label),
                        if (online != null)
                          TextSpan(
                            text: online!
                                ? '  ·  Online'
                                : '  ·  Offline'
                                    '${offlineNote == null ? '' : ' $offlineNote'}',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color:
                                  online! ? AppColors.emerald : AppColors.ruby,
                            ),
                          ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              // Scales down instead of wrapping, so the bar keeps its height.
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final g in captured) ...[
                      _CapturedGroupView(group: g, color: color.opposite),
                      const SizedBox(width: 8),
                    ],
                  ],
                ),
              ),
            ),
          ),
          if (clock != null) ...[
            const SizedBox(width: 8),
            clock!,
          ] else if (isTurn)
            const _PulseDot(),
        ],
      ),
    );
  }
}

class _PulseDot extends StatefulWidget {
  const _PulseDot();

  @override
  State<_PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<_PulseDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) => Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: AppColors.gold,
          boxShadow: [
            BoxShadow(
              color: AppColors.gold.withValues(alpha: 0.2 + 0.5 * _c.value),
              blurRadius: 4 + 10 * _c.value,
              spreadRadius: 1 + 3 * _c.value,
            ),
          ],
        ),
      ),
    );
  }
}

/// One captured piece type: a single piece, with a "x2", "x3"... count next
/// to it when more than one of that type was captured.
class _CapturedGroupView extends StatelessWidget {
  const _CapturedGroupView({required this.group, required this.color});

  final CapturedGroup group;
  final PieceColor color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        PieceGlyph(type: group.type, color: color, size: 26),
        if (group.count > 1)
          Text(
            '\u00d7${group.count}',
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: AppColors.textMuted,
            ),
          ),
      ],
    );
  }
}
