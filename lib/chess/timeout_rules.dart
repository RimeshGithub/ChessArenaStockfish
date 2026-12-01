import 'models.dart';

/// Whether [color] still has enough material to checkmate in *some* legal
/// sequence: any pawn, rook or queen, or at least two minor pieces.
bool hasMatingMaterial(Board board, PieceColor color) {
  var minors = 0;
  for (final row in board) {
    for (final p in row) {
      if (p == null || p.color != color) continue;
      switch (p.type) {
        case PieceType.pawn:
        case PieceType.rook:
        case PieceType.queen:
          return true;
        case PieceType.knight:
        case PieceType.bishop:
          minors++;
        case PieceType.king:
          break;
      }
    }
  }
  return minors >= 2;
}

/// Who wins when [flagged] runs out of time. Null means a draw: under the
/// FIDE rules the opponent can't win on time if they could never checkmate.
PieceColor? timeoutWinner(Board board, PieceColor flagged) =>
    hasMatingMaterial(board, flagged.opposite) ? flagged.opposite : null;
