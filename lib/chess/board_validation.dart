import '../offline/offline_game.dart' show isInsufficientMaterial;
import 'models.dart';
import 'move_validation.dart';

/// One reason a custom board can't be saved or played, plus the squares
/// involved so the editor can highlight them.
class BoardIssue {
  const BoardIssue(this.message, [this.squares = const []]);

  final String message;
  final List<Position> squares;
}

const int maxBoardNameLength = 24;

/// Everything that must be true for a custom board to be a playable start
/// position (White moves first). An empty list means the board is valid.
///
/// Any number of pieces is allowed; the rules are:
///  * exactly one White King and one Black King,
///  * no pawns on the first or last rank,
///  * Black's king isn't attacked (White moves first, so that position could
///    never arise — this also rules out kings standing next to each other),
///  * White has at least one legal move (not already mated / stalemated),
///  * enough material for either side to be able to win.
List<BoardIssue> validateBoard(Board board) {
  final issues = <BoardIssue>[];

  final kings = {PieceColor.white: <Position>[], PieceColor.black: <Position>[]};
  final badPawns = <Position>[];
  for (var r = 0; r < 8; r++) {
    for (var c = 0; c < 8; c++) {
      final p = board[r][c];
      if (p == null) continue;
      if (p.type == PieceType.king) kings[p.color]!.add(Position(r, c));
      if (p.type == PieceType.pawn && (r == 0 || r == 7)) {
        badPawns.add(Position(r, c));
      }
    }
  }

  for (final color in PieceColor.values) {
    final found = kings[color]!;
    if (found.isEmpty) {
      issues.add(BoardIssue('The ${color.label} King is missing — place exactly '
          'one ${color.label} King.'));
    } else if (found.length > 1) {
      issues.add(BoardIssue(
          'There are ${found.length} ${color.label} Kings — exactly one is '
          'allowed.',
          found));
    }
  }

  if (badPawns.isNotEmpty) {
    issues.add(BoardIssue(
        'Pawns can\'t stand on the first or last rank '
        '(${badPawns.length} found).',
        badPawns));
  }

  final kingsOk = kings[PieceColor.white]!.length == 1 &&
      kings[PieceColor.black]!.length == 1;
  if (kingsOk && badPawns.isEmpty) {
    final blackKing = kings[PieceColor.black]!.first;
    if (isKingInCheck(board, PieceColor.black)) {
      issues.add(BoardIssue(
          'The Black King is in check, but White moves first. Move the King '
          'or the attacking piece (kings also can\'t touch).',
          [blackKing]));
    } else if (isCheckmate(board, PieceColor.white)) {
      issues.add(BoardIssue(
          'White is already checkmated, so the game couldn\'t start.',
          [kings[PieceColor.white]!.first]));
    } else if (isStalemate(board, PieceColor.white)) {
      issues.add(BoardIssue(
          'White has no legal moves (stalemate), so the game couldn\'t start.',
          [kings[PieceColor.white]!.first]));
    } else if (isInsufficientMaterial(board)) {
      issues.add(const BoardIssue(
          'Not enough material: neither side could ever deliver checkmate. '
          'Add a queen, rook, pawn or more minor pieces.'));
    }
  }
  return issues;
}

/// Null when [name] is acceptable; otherwise what's wrong with it.
/// [otherNames] are the names of the user's *other* saved boards.
String? validateBoardName(String name, Iterable<String> otherNames) {
  final n = name.trim();
  if (n.isEmpty) return 'Give the board a name.';
  if (n.length > maxBoardNameLength) {
    return 'Keep the name to $maxBoardNameLength characters or fewer.';
  }
  final lower = n.toLowerCase();
  if (otherNames.any((o) => o.trim().toLowerCase() == lower)) {
    return 'You already have a board called "$n". Pick another name.';
  }
  return null;
}
