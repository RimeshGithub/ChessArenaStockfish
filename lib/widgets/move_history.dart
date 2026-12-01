import 'package:flutter/material.dart';

import '../analysis/move_class.dart';
import '../chess/models.dart';
import '../services/models.dart';
import '../theme/app_theme.dart';
import 'chess_piece_view.dart';
import 'glass_card.dart';
import 'move_class_badge.dart';

class MoveHistoryCard extends StatefulWidget {
  const MoveHistoryCard({
    super.key,
    required this.moves,
    this.height = 190,
    this.classes,
  });

  final List<MoveRecord> moves;
  final double height;

  /// The game review's verdict on each move (same order as [moves]); when
  /// given, a coloured badge is shown beside each analysed move.
  final List<MoveClass?>? classes;

  @override
  State<MoveHistoryCard> createState() => _MoveHistoryCardState();
}

class _MoveHistoryCardState extends State<MoveHistoryCard> {
  final _scroll = ScrollController();

  @override
  void didUpdateWidget(covariant MoveHistoryCard old) {
    super.didUpdateWidget(old);
    if (old.moves.length != widget.moves.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.animateTo(
            _scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut,
          );
        }
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rows = (widget.moves.length / 2).ceil();

    return GlassCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.history_rounded, size: 18, color: AppColors.gold),
              SizedBox(width: 8),
              Text('Move History',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: widget.height,
            child: widget.moves.isEmpty
                ? const Center(
                    child: Text('No moves yet',
                        style: TextStyle(color: AppColors.textMuted)),
                  )
                : ListView.builder(
                    controller: _scroll,
                    itemCount: rows,
                    itemBuilder: (_, i) {
                      final w = widget.moves[i * 2];
                      final b = i * 2 + 1 < widget.moves.length
                          ? widget.moves[i * 2 + 1]
                          : null;
                      return Container(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        decoration: BoxDecoration(
                          color: i.isOdd
                              ? Colors.white.withValues(alpha: 0.03)
                              : null,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 30,
                              child: Text('${i + 1}.',
                                  style: const TextStyle(
                                      color: AppColors.textMuted,
                                      fontWeight: FontWeight.w600)),
                            ),
                            Expanded(child: _cell(w, true, _classAt(i * 2))),
                            Expanded(
                                child: b == null
                                    ? const SizedBox()
                                    : _cell(b, false, _classAt(i * 2 + 1))),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  MoveClass? _classAt(int index) {
    final c = widget.classes;
    return (c != null && index < c.length) ? c[index] : null;
  }

  Widget _cell(MoveRecord m, bool white, MoveClass? cls) {
    final promo = m.promotion == null ? '' : '=${_pieceLetter(m.promotion!)}';
    final suffix = '$promo${m.isCheckmate ? '#' : (m.isCheck ? '+' : '')}';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        PieceGlyph(
          type: m.piece,
          color: white ? PieceColor.white : PieceColor.black,
          size: 22,
        ),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            '${m.from}${m.captured != null ? 'x' : '-'}${m.to}$suffix',
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFeatures: const [FontFeature.tabularFigures()],
              fontWeight: FontWeight.w600,
              color: m.isCheckmate ? AppColors.ruby : AppColors.textPrimary,
            ),
          ),
        ),
        if (cls != null) ...[
          const SizedBox(width: 6),
          MoveClassBadge(cls: cls, size: 18),
        ],
      ],
    );
  }
}

String _pieceLetter(PieceType t) => switch (t) {
      PieceType.queen => 'Q',
      PieceType.rook => 'R',
      PieceType.bishop => 'B',
      PieceType.knight => 'N',
      PieceType.king => 'K',
      PieceType.pawn => 'P',
    };
