import 'models.dart';

Board createInitialBoard() {
  final board = List.generate(8, (_) => List<ChessPiece?>.filled(8, null));

  for (var col = 0; col < 8; col++) {
    board[1][col] = const ChessPiece(PieceType.pawn, PieceColor.black);
    board[6][col] = const ChessPiece(PieceType.pawn, PieceColor.white);
  }

  const backRank = [
    PieceType.rook,
    PieceType.knight,
    PieceType.bishop,
    PieceType.queen,
    PieceType.king,
    PieceType.bishop,
    PieceType.knight,
    PieceType.rook,
  ];
  for (var col = 0; col < 8; col++) {
    board[0][col] = ChessPiece(backRank[col], PieceColor.black);
    board[7][col] = ChessPiece(backRank[col], PieceColor.white);
  }
  return board;
}

/// A board with no pieces, the starting point of the custom board editor.
Board createEmptyBoard() =>
    List.generate(8, (_) => List<ChessPiece?>.filled(8, null));
