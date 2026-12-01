import 'package:flutter/material.dart';

import '../chess/models.dart';
import '../chess/move_validation.dart' show kPromotionPieces;
import '../theme/app_theme.dart';
import 'chess_piece_view.dart';

String _label(PieceType t) => switch (t) {
      PieceType.queen => 'Queen',
      PieceType.rook => 'Rook',
      PieceType.bishop => 'Bishop',
      PieceType.knight => 'Knight',
      PieceType.king => 'King',
      PieceType.pawn => 'Pawn',
    };

/// Asks the player what their pawn should become: Queen, Rook, Bishop or
/// Knight. The dialog can't be dismissed without choosing — a pawn that has
/// reached the last rank *must* be promoted.
Future<PieceType> showPromotionPicker(
  BuildContext context,
  PieceColor color,
) async {
  final choice = await showDialog<PieceType>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: _PromotionDialog(color: color),
    ),
  );
  return choice ?? PieceType.queen;
}

class _PromotionDialog extends StatelessWidget {
  const _PromotionDialog({required this.color});

  final PieceColor color;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppColors.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: AppColors.outline),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Promote your pawn',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            const Text(
              'Choose a piece',
              style: TextStyle(color: AppColors.textMuted),
            ),
            const SizedBox(height: 16),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final type in kPromotionPieces)
                  _Choice(
                    type: type,
                    color: color,
                    onTap: () => Navigator.of(context).pop(type),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.type,
    required this.color,
    required this.onTap,
  });

  final PieceType type;
  final PieceColor color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surfaceHigh,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          width: 74,
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.outline),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              PieceGlyph(type: type, color: color, size: 48),
              const SizedBox(height: 4),
              Text(
                _label(type),
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
