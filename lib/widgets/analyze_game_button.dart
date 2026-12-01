import 'package:flutter/material.dart';

import '../analysis/analysis_models.dart';
import '../chess/models.dart';
import '../screens/game_analysis_screen.dart';

/// "Game review" button shown once a game is over. Opens the post-game
/// analysis; [onClosed] runs when the user comes back, so the caller can
/// refresh anything that now has analysis to show (the move-list badges).
class AnalyzeGameButton extends StatelessWidget {
  const AnalyzeGameButton({
    super.key,
    required this.buildGame,
    this.bottom = PieceColor.white,
    this.onClosed,
  });

  /// Builds the game to analyse; called when the button is pressed, so it
  /// always reflects the final moves.
  final AnalyzableGame Function() buildGame;

  /// The side drawn at the bottom of the review board at first.
  final PieceColor bottom;
  final VoidCallback? onClosed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        onPressed: () async {
          final game = buildGame();
          await Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => GameAnalysisScreen(game: game, bottom: bottom),
            ),
          );
          onClosed?.call();
        },
        icon: const Icon(Icons.analytics_rounded),
        label: const Text('Game review'),
      ),
    );
  }
}
