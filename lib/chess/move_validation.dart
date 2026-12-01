import 'models.dart';

const _rookDirs = [Position(0, 1), Position(0, -1), Position(1, 0), Position(-1, 0)];
const _bishopDirs = [Position(1, 1), Position(1, -1), Position(-1, 1), Position(-1, -1)];
const _queenDirs = [..._rookDirs, ..._bishopDirs];
const _knightOffsets = [
  Position(-2, -1), Position(-2, 1), Position(-1, -2), Position(-1, 2),
  Position(1, -2), Position(1, 2), Position(2, -1), Position(2, 1),
];

bool _inBounds(int r, int c) => r >= 0 && r < 8 && c >= 0 && c < 8;

bool isValidMove(Board board, Position from, Position to, Position? enPassant) {
  final piece = board[from.row][from.col];
  if (piece == null) return false;
  final target = board[to.row][to.col];
  if (target != null && target.color == piece.color) return false;
  return getValidMovesForPiece(board, from, enPassant).contains(to);
}

/// Pseudo-legal moves (ignores whether the mover's king is left in check).
List<Position> getValidMovesForPiece(Board board, Position pos, Position? enPassant) {
  final piece = board[pos.row][pos.col];
  if (piece == null) return const [];
  switch (piece.type) {
    case PieceType.pawn:
      return _pawnMoves(board, pos, enPassant);
    case PieceType.rook:
      return _sliding(board, pos, _rookDirs);
    case PieceType.bishop:
      return _sliding(board, pos, _bishopDirs);
    case PieceType.queen:
      return _sliding(board, pos, _queenDirs);
    case PieceType.knight:
      return _knightMoves(board, pos);
    case PieceType.king:
      return _kingMoves(board, pos);
  }
}

List<Position> _pawnMoves(Board board, Position pos, Position? enPassant) {
  final moves = <Position>[];
  final piece = board[pos.row][pos.col]!;
  final dir = piece.color == PieceColor.white ? -1 : 1;
  final startRow = piece.color == PieceColor.white ? 6 : 1;
  final fwd = pos.row + dir;

  if (fwd >= 0 && fwd < 8 && board[fwd][pos.col] == null) {
    moves.add(Position(fwd, pos.col));
    if (pos.row == startRow) {
      final dbl = pos.row + dir * 2;
      if (board[dbl][pos.col] == null) moves.add(Position(dbl, pos.col));
    }
  }

  for (final dc in const [-1, 1]) {
    final nc = pos.col + dc;
    if (nc >= 0 && nc < 8 && fwd >= 0 && fwd < 8) {
      final t = board[fwd][nc];
      if (t != null && t.color != piece.color) moves.add(Position(fwd, nc));
      if (enPassant != null && enPassant.row == fwd && enPassant.col == nc) {
        moves.add(Position(fwd, nc));
      }
    }
  }
  return moves;
}

List<Position> _sliding(Board board, Position pos, List<Position> dirs) {
  final moves = <Position>[];
  final piece = board[pos.row][pos.col]!;
  for (final d in dirs) {
    var r = pos.row + d.row;
    var c = pos.col + d.col;
    while (_inBounds(r, c)) {
      final t = board[r][c];
      if (t == null) {
        moves.add(Position(r, c));
      } else {
        if (t.color != piece.color) moves.add(Position(r, c));
        break;
      }
      r += d.row;
      c += d.col;
    }
  }
  return moves;
}

List<Position> _knightMoves(Board board, Position pos) {
  final moves = <Position>[];
  final piece = board[pos.row][pos.col]!;
  for (final o in _knightOffsets) {
    final r = pos.row + o.row;
    final c = pos.col + o.col;
    if (_inBounds(r, c)) {
      final t = board[r][c];
      if (t == null || t.color != piece.color) moves.add(Position(r, c));
    }
  }
  return moves;
}

List<Position> _kingMoves(Board board, Position pos) {
  final moves = <Position>[];
  final piece = board[pos.row][pos.col]!;
  for (var dr = -1; dr <= 1; dr++) {
    for (var dc = -1; dc <= 1; dc++) {
      if (dr == 0 && dc == 0) continue;
      final r = pos.row + dr;
      final c = pos.col + dc;
      if (_inBounds(r, c)) {
        final t = board[r][c];
        if (t == null || t.color != piece.color) moves.add(Position(r, c));
      }
    }
  }
  return moves;
}

Position? findKing(Board board, PieceColor color) {
  for (var r = 0; r < 8; r++) {
    for (var c = 0; c < 8; c++) {
      final p = board[r][c];
      if (p != null && p.type == PieceType.king && p.color == color) {
        return Position(r, c);
      }
    }
  }
  return null;
}

bool isKingInCheck(Board board, PieceColor kingColor) {
  final kingPos = findKing(board, kingColor);
  if (kingPos == null) return false;
  for (var r = 0; r < 8; r++) {
    for (var c = 0; c < 8; c++) {
      final p = board[r][c];
      if (p != null && p.color != kingColor) {
        if (getValidMovesForPiece(board, Position(r, c), null).contains(kingPos)) {
          return true;
        }
      }
    }
  }
  return false;
}

bool wouldMoveResultInCheck(Board board, Position from, Position to, PieceColor color) {
  final copy = copyBoard(board);
  copy[to.row][to.col] = copy[from.row][from.col];
  copy[from.row][from.col] = null;
  return isKingInCheck(copy, color);
}

/// Moves for [pos] that don't leave the mover's own king in check. Castling
/// is included: it appears as the king moving two squares towards a rook.
List<Position> getLegalMoves(Board board, Position pos, PieceColor color) {
  final piece = board[pos.row][pos.col];
  final candidates = [
    ...getValidMovesForPiece(board, pos, null),
    if (piece != null && piece.type == PieceType.king)
      ..._castlingMoves(board, pos, color),
  ];
  return [
    for (final m in candidates)
      if (!wouldMoveResultInCheck(board, pos, m, color)) m,
  ];
}

// ----------------------------------------------------------------- castling

bool _unmoved(ChessPiece? p, PieceType type, PieceColor color) =>
    p != null && p.type == type && p.color == color && p.hasMoved != true;

/// True when [color] still has the *right* to castle on one side: the king is
/// on e1/e8 and the rook on its corner, and neither has ever moved. This says
/// nothing about whether castling is possible right now (blocked squares,
/// check) — see [getLegalMoves] for that.
///
/// Custom boards get castling for free: a king and rook that start on their
/// home squares are treated as unmoved.
bool hasCastlingRight(Board board, PieceColor color, {required bool kingside}) {
  final row = color == PieceColor.white ? 7 : 0;
  return _unmoved(board[row][4], PieceType.king, color) &&
      _unmoved(board[row][kingside ? 7 : 0], PieceType.rook, color);
}

/// True when [from] → [to] is a king moving two files, i.e. a castling move.
bool isCastlingMove(Board board, Position from, Position to) {
  final p = board[from.row][from.col];
  return p != null &&
      p.type == PieceType.king &&
      from.row == to.row &&
      (to.col - from.col).abs() == 2;
}

/// Castling destinations for the king on [pos]. Requires: the right still
/// exists, the squares between king and rook are empty, the king is not in
/// check and does not cross an attacked square. (Whether the king *lands* on
/// an attacked square is checked by [getLegalMoves] like any other move.)
List<Position> _castlingMoves(Board board, Position pos, PieceColor color) {
  final home = color == PieceColor.white ? 7 : 0;
  if (pos.row != home || pos.col != 4) return const [];
  if (!_unmoved(board[home][4], PieceType.king, color)) return const [];
  if (isKingInCheck(board, color)) return const [];

  final moves = <Position>[];
  if (hasCastlingRight(board, color, kingside: true) &&
      board[home][5] == null &&
      board[home][6] == null &&
      !wouldMoveResultInCheck(board, pos, Position(home, 5), color)) {
    moves.add(Position(home, 6));
  }
  if (hasCastlingRight(board, color, kingside: false) &&
      board[home][1] == null &&
      board[home][2] == null &&
      board[home][3] == null &&
      !wouldMoveResultInCheck(board, pos, Position(home, 3), color)) {
    moves.add(Position(home, 2));
  }
  return moves;
}

/// The pieces a pawn may be promoted to (a pawn can't stay a pawn, and a
/// player can't promote to a king).
const List<PieceType> kPromotionPieces = [
  PieceType.queen,
  PieceType.rook,
  PieceType.bishop,
  PieceType.knight,
];

/// True when moving [from] → [to] takes a pawn onto the far rank, i.e. the
/// player must choose what it becomes.
bool isPromotionMove(Board board, Position from, Position to) {
  final piece = board[from.row][from.col];
  if (piece == null || piece.type != PieceType.pawn) return false;
  return to.row == (piece.color == PieceColor.white ? 0 : 7);
}

/// Plays [from] → [to] on a copy of [board] and returns it. Handles the
/// rook's jump when castling, pawn promotion, and marks kings and rooks as
/// moved so castling rights are lost. Assumes the move is legal.
///
/// A pawn reaching the last rank becomes [promotion] (a queen by default).
/// [promotion] is ignored for every other move.
Board applyMove(
  Board board,
  Position from,
  Position to, {
  PieceType promotion = PieceType.queen,
}) {
  assert(kPromotionPieces.contains(promotion),
      'A pawn can only promote to a queen, rook, bishop or knight.');
  final piece = board[from.row][from.col]!;
  final next = copyBoard(board);

  var placed = piece;
  if (piece.type == PieceType.king || piece.type == PieceType.rook) {
    placed = piece.copyWith(hasMoved: true);
  } else if (isPromotionMove(board, from, to)) {
    placed = piece.copyWith(type: promotion);
  }

  if (isCastlingMove(board, from, to)) {
    final kingside = to.col > from.col;
    final rookFrom = kingside ? 7 : 0;
    final rookTo = kingside ? 5 : 3;
    final rook = next[from.row][rookFrom];
    next[from.row][rookTo] = rook?.copyWith(hasMoved: true);
    next[from.row][rookFrom] = null;
  }

  next[to.row][to.col] = placed;
  next[from.row][from.col] = null;
  return next;
}

bool _hasAnyLegalMove(Board board, PieceColor color) {
  for (var r = 0; r < 8; r++) {
    for (var c = 0; c < 8; c++) {
      final p = board[r][c];
      if (p != null && p.color == color) {
        if (getLegalMoves(board, Position(r, c), color).isNotEmpty) return true;
      }
    }
  }
  return false;
}

bool isCheckmate(Board board, PieceColor color) =>
    isKingInCheck(board, color) && !_hasAnyLegalMove(board, color);

bool isStalemate(Board board, PieceColor color) =>
    !isKingInCheck(board, color) && !_hasAnyLegalMove(board, color);
