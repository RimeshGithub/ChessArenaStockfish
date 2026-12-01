/// How good a move was, in the vocabulary players know from Chess.com.
///
/// Pure Dart on purpose (colours are plain ARGB ints): the widgets turn them
/// into `Color`s, and the classifier and tests never need Flutter.
enum MoveClass {
  brilliant(
    'Brilliant',
    '!!',
    0xFF26C2A3,
    'A good sacrifice: material given up for a stronger position.',
  ),
  great(
    'Great',
    '!',
    0xFF5C8BB0,
    'A critical move: the only one that keeps the position, or swings it.',
  ),
  best('Best', '', 0xFF81B64C, 'The engine\'s top choice.'),
  excellent('Excellent', '', 0xFF96BC4B, 'Almost as good as the best move.'),
  good('Good', '', 0xFFA3B96A, 'A solid move that gives up very little.'),
  inaccuracy(
    'Inaccuracy',
    '?!',
    0xFFF7C631,
    'Not the most accurate; a better move was available.',
  ),
  mistake(
    'Mistake',
    '?',
    0xFFE58F2A,
    'A move that clearly worsens the position.',
  ),
  blunder(
    'Blunder',
    '??',
    0xFFCA3431,
    'A serious error that throws away a lot.',
  ),
  miss('Miss', '', 0xFFEE6055, 'Let a winning opportunity slip.');

  const MoveClass(this.label, this.symbol, this.colorValue, this.description);

  /// Display name ("Brilliant", "Miss", ...).
  final String label;

  /// Traditional annotation glyph ("!!", "?", ...); empty when there is none.
  final String symbol;

  /// ARGB colour of the badge.
  final int colorValue;

  final String description;

  /// Inaccuracy, mistake, blunder or miss.
  bool get isError =>
      this == inaccuracy || this == mistake || this == blunder || this == miss;

  /// Worth pointing out on the evaluation graph.
  bool get isHighlight =>
      this == brilliant ||
      this == great ||
      this == mistake ||
      this == blunder ||
      this == miss;

  /// Order used in summary tables: best news first.
  static const List<MoveClass> display = [
    brilliant,
    great,
    best,
    excellent,
    good,
    inaccuracy,
    mistake,
    miss,
    blunder,
  ];
}
