import 'package:flutter/material.dart';

import '../chess/models.dart';
import '../theme/app_theme.dart';
import 'glass_card.dart';

class GameInfoCard extends StatelessWidget {
  const GameInfoCard({
    super.key,
    required this.currentTurn,
    required this.playerColor,
    required this.isCheck,
    required this.isCheckmate,
    required this.isStalemate,
    required this.winner,
    required this.isActive,
  });

  final PieceColor currentTurn;
  final PieceColor playerColor;
  final bool isCheck;
  final bool isCheckmate;
  final bool isStalemate;
  final String? winner;
  final bool isActive;

  @override
  Widget build(BuildContext context) {
    final isYourTurn = currentTurn == playerColor;

    return GlassCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.shield_moon_outlined,
                  size: 20, color: AppColors.gold),
              SizedBox(width: 8),
              Text('Game Status',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 16),
          _row('Your Color', _ColorBadge(color: playerColor)),
          const SizedBox(height: 10),
          _row('Current Turn', _ColorBadge(color: currentTurn)),
          const SizedBox(height: 16),
          if (isCheck && !isCheckmate)
            _banner('Check!', AppColors.gold, Icons.warning_amber_rounded),
          if (isCheckmate)
            _banner(
              'Checkmate! ${_cap(winner)} wins!',
              AppColors.ruby,
              Icons.emoji_events_outlined,
            ),
          if (isStalemate)
            _banner('Stalemate! Game is a draw.', AppColors.textMuted,
                Icons.handshake_outlined),
          if (!isCheckmate && !isStalemate)
            _banner(
              (isYourTurn && isActive)
                  ? 'Your turn to move!'
                  : 'Waiting for opponent...',
              (isYourTurn && isActive) ? AppColors.emerald : AppColors.textMuted,
              (isYourTurn && isActive)
                  ? Icons.touch_app_outlined
                  : Icons.hourglass_empty_rounded,
            ),
        ],
      ),
    );
  }

  static String _cap(String? s) =>
      (s == null || s.isEmpty) ? '' : s[0].toUpperCase() + s.substring(1);

  Widget _row(String label, Widget value) => Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style: const TextStyle(
                  fontSize: 14,
                  color: AppColors.textMuted,
                  fontWeight: FontWeight.w500)),
          value,
        ],
      );

  Widget _banner(String text, Color color, IconData icon) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: color.withValues(alpha: 0.45)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  text,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: color, fontWeight: FontWeight.w700, fontSize: 14),
                ),
              ),
            ],
          ),
        ),
      );
}

class _ColorBadge extends StatelessWidget {
  const _ColorBadge({required this.color});
  final PieceColor color;

  @override
  Widget build(BuildContext context) {
    final white = color == PieceColor.white;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        color: white ? const Color(0xFFF1F5F9) : const Color(0xFF0B1220),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
            color: white ? Colors.white : AppColors.outline, width: 1.2),
      ),
      child: Text(
        color.label,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: white ? const Color(0xFF0B1220) : Colors.white,
        ),
      ),
    );
  }
}
