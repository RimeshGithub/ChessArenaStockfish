import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Title + description for a finished game.
class OutcomeInfo {
  const OutcomeInfo(this.title, this.description, {this.destructive = false});
  final String title;
  final String description;

  /// True when the player lost (red) rather than won or drew (green).
  final bool destructive;
}

/// Result banner shown above the board when a game ends.
class OutcomeBanner extends StatelessWidget {
  const OutcomeBanner({super.key, required this.outcome});
  final OutcomeInfo outcome;

  @override
  Widget build(BuildContext context) {
    final color = outcome.destructive ? AppColors.ruby : AppColors.emerald;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        color: color.withValues(alpha: 0.13),
        border: Border.all(color: color, width: 1.6),
      ),
      child: Row(
        children: [
          Icon(
            outcome.destructive
                ? Icons.sentiment_dissatisfied_rounded
                : Icons.emoji_events_rounded,
            color: color,
            size: 34,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(outcome.title,
                    style: const TextStyle(
                        fontSize: 19, fontWeight: FontWeight.w800)),
                const SizedBox(height: 3),
                Text(outcome.description,
                    style: const TextStyle(color: AppColors.textMuted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
