import '../chess/models.dart';
import '../chess/move_validation.dart';

const _files = 'abcdefgh';

String _square(Position p) => '${_files[p.col]}${8 - p.row}';

String _letter(PieceType t) => switch (t) {
  PieceType.king => 'K',
  PieceType.queen => 'Q',
  PieceType.rook => 'R',
  PieceType.bishop => 'B',
  PieceType.knight => 'N',
  PieceType.pawn => '',
};

/// Standard algebraic notation for [from] → [to] played on [board]
/// ("Nf3", "exd5", "Nbd2", "O-O", "e8=Q+", "Qxh7#").
///
/// ChessArena has no en passant, so there is no special case for it. A pawn
/// that reaches the last rank becomes [promotion] (a queen when null). The move
/// must be legal on [board].
String moveToSan(
  Board board,
  Position from,
  Position to, {
  PieceType? promotion,
}) {
  final piece = board[from.row][from.col]!;
  final target = board[to.row][to.col];
  final isPromotion = isPromotionMove(board, from, to);
  final promoteTo = isPromotion ? (promotion ?? PieceType.queen) : null;

  final out = StringBuffer();
  if (isCastlingMove(board, from, to)) {
    out.write(to.col > from.col ? 'O-O' : 'O-O-O');
  } else if (piece.type == PieceType.pawn) {
    if (target != null) out.write('${_files[from.col]}x');
    out.write(_square(to));
    if (promoteTo != null) out.write('=${_letter(promoteTo)}');
  } else {
    out.write(_letter(piece.type));
    out.write(_disambiguation(board, from, to, piece));
    if (target != null) out.write('x');
    out.write(_square(to));
  }

  final after = applyMove(
    board,
    from,
    to,
    promotion: promoteTo ?? PieceType.queen,
  );
  final opponent = piece.color.opposite;
  if (isKingInCheck(after, opponent)) {
    out.write(isCheckmate(after, opponent) ? '#' : '+');
  }
  return out.toString();
}

/// The extra file / rank needed when two identical pieces can reach [to].
String _disambiguation(
  Board board,
  Position from,
  Position to,
  ChessPiece piece,
) {
  final rivals = <Position>[];
  for (var r = 0; r < 8; r++) {
    for (var c = 0; c < 8; c++) {
      if (r == from.row && c == from.col) continue;
      final p = board[r][c];
      if (p == null || p.type != piece.type || p.color != piece.color) continue;
      final pos = Position(r, c);
      if (getLegalMoves(board, pos, piece.color).contains(to)) rivals.add(pos);
    }
  }
  if (rivals.isEmpty) return '';
  final sameFile = rivals.any((p) => p.col == from.col);
  final sameRank = rivals.any((p) => p.row == from.row);
  if (!sameFile) return _files[from.col];
  if (!sameRank) return '${8 - from.row}';
  return '${_files[from.col]}${8 - from.row}';
}
