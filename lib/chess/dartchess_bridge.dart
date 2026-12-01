import 'package:dartchess/dartchess.dart' as dc;

import 'models.dart';
import 'move_validation.dart';

/// Pure-Dart glue between ChessArena's own board model and the `dartchess`
/// types that the `chessground` board widget speaks.
///
/// ChessArena keeps owning every rule (move generation, check, mate,
/// persistence); this file only *translates*. Nothing in here decides whether
/// a move is legal.
///
/// Coordinate systems:
///  * ChessArena: `Position(row, col)`, row 0 = rank 8, col 0 = file a.
///  * dartchess:  `Square` 0..63, a1 = 0 … h8 = 63 (rank 1 first).

// ------------------------------------------------------------------ squares

dc.Square positionToSquare(Position p) =>
    dc.Square.fromCoords(dc.File(p.col), dc.Rank(7 - p.row));

Position squareToPosition(dc.Square s) =>
    Position(7 - s.rank.value, s.file.value);

// ------------------------------------------------------------------- pieces

dc.Side sideOf(PieceColor color) =>
    color == PieceColor.white ? dc.Side.white : dc.Side.black;

dc.Role roleOf(PieceType type) => switch (type) {
      PieceType.pawn => dc.Role.pawn,
      PieceType.rook => dc.Role.rook,
      PieceType.knight => dc.Role.knight,
      PieceType.bishop => dc.Role.bishop,
      PieceType.queen => dc.Role.queen,
      PieceType.king => dc.Role.king,
    };

/// One of the 12 piece kinds (colour + role), used to look up artwork.
dc.PieceKind pieceKindOf(PieceType type, PieceColor color) =>
    dc.Piece(color: sideOf(color), role: roleOf(type)).kind;

// ---------------------------------------------------------------------- FEN

/// FEN for [board]. The castling field lists the rights that still exist
/// (see [hasCastlingRight]); en passant is not part of ChessArena's rules, so
/// that field is always `-`. The board widget only draws the piece placement;
/// the rest keeps the string a valid FEN and lets repetition detection tell
/// positions with different castling rights apart.
String boardToFen(Board board, PieceColor turn) {
  final ranks = <String>[];
  for (final row in board) {
    final out = StringBuffer();
    var empty = 0;
    for (final piece in row) {
      if (piece == null) {
        empty++;
        continue;
      }
      if (empty > 0) {
        out.write(empty);
        empty = 0;
      }
      final role = roleOf(piece.type);
      out.write(
        piece.color == PieceColor.white ? role.uppercaseLetter : role.letter,
      );
    }
    if (empty > 0) out.write(empty);
    ranks.add(out.toString());
  }
  final castling = [
    if (hasCastlingRight(board, PieceColor.white, kingside: true)) 'K',
    if (hasCastlingRight(board, PieceColor.white, kingside: false)) 'Q',
    if (hasCastlingRight(board, PieceColor.black, kingside: true)) 'k',
    if (hasCastlingRight(board, PieceColor.black, kingside: false)) 'q',
  ].join();
  return '${ranks.join('/')} ${turn == PieceColor.white ? 'w' : 'b'} '
      '${castling.isEmpty ? '-' : castling} - 0 1';
}

// ------------------------------------------------------------- legal moves

/// Every legal destination for each of [color]'s pieces, keyed by origin
/// square, using ChessArena's own [getLegalMoves]. This is what the board
/// widget uses to decide what can be picked up, where it can be dropped and
/// which dots to show.
Map<dc.Square, Set<dc.Square>> legalMoveMap(Board board, PieceColor color) {
  final result = <dc.Square, Set<dc.Square>>{};
  for (var r = 0; r < 8; r++) {
    for (var c = 0; c < 8; c++) {
      final piece = board[r][c];
      if (piece == null || piece.color != color) continue;
      final from = Position(r, c);
      final moves = getLegalMoves(board, from, color);
      if (moves.isEmpty) continue;
      result[positionToSquare(from)] = {
        for (final m in moves) positionToSquare(m),
      };
    }
  }
  return result;
}
