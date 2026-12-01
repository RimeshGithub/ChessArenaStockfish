import 'dart:math' as math;

import '../ai/position_analysis.dart';

/// Turning engine scores into "expected points" (win chance), and those into
/// move and game accuracy.
///
/// A centipawn is not worth the same everywhere: being 100cp up when the game
/// is level matters far more than going from +10 to +9. Converting to a win
/// chance first makes errors comparable across the whole game, which is how
/// both the move classes and the accuracy percentages are computed.
///
/// The curve and the accuracy formulas are the published ones from Lichess
/// (open source); Chess.com's own CAPS system is proprietary, so the exact
/// percentages will differ from theirs while behaving the same way.

/// Win chance (0..1) for a side that is [cp] centipawns ahead.
double winChance(int cp) {
  final c = cp.clamp(-1000, 1000);
  return 0.5 + 0.5 * (2 / (1 + math.exp(-0.00368208 * c)) - 1);
}

/// Win chance (0..1) for an engine score from one side's point of view; a
/// forced mate is a certain win (or loss).
double scoreToWinChance(int score) {
  if (isMateScore(score)) return score > 0 ? 1.0 : 0.0;
  return winChance(score);
}

/// A score as a plain centipawn number for averaging: mates count as +/-1000.
int scoreToCp(int score) {
  if (isMateScore(score)) return score > 0 ? 1000 : -1000;
  return score.clamp(-1000, 1000);
}

/// Accuracy (0..100) of one move, from the win chance before it (after the
/// best move) and after the move actually played, both for the mover.
double moveAccuracy(double winBefore, double winAfter) {
  final drop = (winBefore - winAfter) * 100;
  if (drop <= 0) return 100;
  final raw =
      103.1668100711649 * math.exp(-0.04354415386753951 * drop) -
      3.166924740191411 +
      1; // +1: the "uncertainty bonus" used by Lichess
  return raw.clamp(0.0, 100.0);
}

/// How much each move should count towards the game accuracy: moves played
/// while the evaluation was swinging wildly matter more than moves in a calm
/// position. [whiteWinPercents] holds the White win chance in percent (0..100)
/// for the start position and after every move, so it has one more entry than
/// there are moves; the result has one weight per move.
List<double> volatilityWeights(List<double> whiteWinPercents) {
  final len = whiteWinPercents.length;
  if (len < 2) return const [];
  final window = (len ~/ 10).clamp(2, 8);
  final windows = <List<double>>[
    for (var i = 0; i < window - 2; i++) whiteWinPercents.sublist(0, window),
    for (var i = 0; i + window <= len; i++)
      whiteWinPercents.sublist(i, i + window),
  ];
  return [for (final w in windows) _stdDev(w).clamp(0.5, 12.0)];
}

double _stdDev(List<double> xs) {
  final mean = xs.reduce((a, b) => a + b) / xs.length;
  var sum = 0.0;
  for (final x in xs) {
    sum += (x - mean) * (x - mean);
  }
  return math.sqrt(sum / xs.length);
}

/// Game accuracy (0..100) for one player: the average of the volatility-weighted
/// mean and the harmonic mean of that player's move accuracies. (The harmonic
/// mean punishes single terrible moves, the weighted mean forgives quiet ones.)
double? gameAccuracy(List<double> accuracies, List<double> weights) {
  if (accuracies.isEmpty) return null;
  var weighted = 0.0;
  var weightSum = 0.0;
  var inverse = 0.0;
  for (var i = 0; i < accuracies.length; i++) {
    weighted += accuracies[i] * weights[i];
    weightSum += weights[i];
    inverse += 1 / math.max(accuracies[i], 0.5);
  }
  final weightedMean = weighted / weightSum;
  final harmonic = accuracies.length / inverse;
  return ((weightedMean + harmonic) / 2).clamp(0.0, 100.0);
}
