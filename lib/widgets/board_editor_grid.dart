import 'package:flutter/material.dart';

import '../chess/models.dart';
import '../theme/app_theme.dart';
import 'chess_piece_view.dart';

/// A tappable 8x8 board for the custom-board editor. White is at the bottom.
///
/// It draws [board] and reports taps; the editor decides what a tap does.
/// [errorSquares] get a red tint so invalid pieces are easy to spot.
class BoardEditorGrid extends StatelessWidget {
  const BoardEditorGrid({
    super.key,
    required this.board,
    required this.onSquareTap,
    this.errorSquares = const [],
  });

  final Board board;
  final void Function(Position pos) onSquareTap;
  final List<Position> errorSquares;

  static const _files = 'abcdefgh';

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final side = c.biggest.shortestSide;
      if (!side.isFinite || side <= 0) return const SizedBox.shrink();
      final sq = side / 8;

      return Center(
        child: Container(
          width: side,
          height: side,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.4),
                blurRadius: 18,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Column(
              children: [
                for (var r = 0; r < 8; r++)
                  Expanded(
                    child: Row(
                      children: [for (var col = 0; col < 8; col++) _square(r, col, sq)],
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    });
  }

  Widget _square(int r, int c, double sq) {
    final pos = Position(r, c);
    final piece = board[r][c];
    final light = (r + c) % 2 == 0;
    final bad = errorSquares.contains(pos);
    final labelColor = light ? AppColors.squareDark : AppColors.squareLight;

    return Expanded(
      child: Semantics(
        button: true,
        label: '${_files[c]}${8 - r}'
            '${piece == null ? ', empty' : ', ${piece.color.label} ${piece.type.name}'}',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onSquareTap(pos),
          child: Container(
            color: light ? AppColors.squareLight : AppColors.squareDark,
            foregroundDecoration: bad
                ? BoxDecoration(
                    color: AppColors.ruby.withValues(alpha: 0.45),
                    border: Border.all(color: AppColors.ruby, width: 2),
                  )
                : null,
            child: Stack(
              children: [
                if (c == 0)
                  Positioned(
                    left: 2,
                    top: 1,
                    child: Text('${8 - r}',
                        style: TextStyle(
                            fontSize: (sq * 0.2).clamp(8.0, 13.0),
                            fontWeight: FontWeight.w700,
                            color: labelColor)),
                  ),
                if (r == 7)
                  Positioned(
                    right: 2,
                    bottom: 0,
                    child: Text(_files[c],
                        style: TextStyle(
                            fontSize: (sq * 0.2).clamp(8.0, 13.0),
                            fontWeight: FontWeight.w700,
                            color: labelColor)),
                  ),
                if (piece != null)
                  Center(
                    child: PieceGlyph(
                      type: piece.type,
                      color: piece.color,
                      size: sq * 0.88,
                      halo: false,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Small non-interactive board used in the saved-boards list.
class MiniBoard extends StatelessWidget {
  const MiniBoard({super.key, required this.board, this.size = 104});

  final Board board;
  final double size;

  @override
  Widget build(BuildContext context) {
    final sq = size / 8;
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        width: size,
        height: size,
        child: Column(
          children: [
            for (var r = 0; r < 8; r++)
              Expanded(
                child: Row(
                  children: [
                    for (var c = 0; c < 8; c++)
                      Expanded(
                        child: Container(
                          color: (r + c) % 2 == 0
                              ? AppColors.squareLight
                              : AppColors.squareDark,
                          child: board[r][c] == null
                              ? null
                              : FittedBox(
                                  child: PieceGlyph(
                                    type: board[r][c]!.type,
                                    color: board[r][c]!.color,
                                    size: sq,
                                    halo: false,
                                  ),
                                ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
