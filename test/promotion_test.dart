import 'package:chess_arena/chess/models.dart';
import 'package:chess_arena/chess/move_validation.dart';
import 'package:chess_arena/chess/notation.dart';
import 'package:chess_arena/offline/offline_game.dart';
import 'package:flutter_test/flutter_test.dart';

Board _empty() => List.generate(8, (_) => List<ChessPiece?>.filled(8, null));
Position _sq(String s) => algebraicToPosition(s);

/// White pawn on a7 about to promote; kings far away.
Board _whitePromotionBoard() {
  final b = _empty();
  b[_sq('a7').row][_sq('a7').col] = const ChessPiece(PieceType.pawn, PieceColor.white);
  b[_sq('e1').row][_sq('e1').col] = const ChessPiece(PieceType.king, PieceColor.white);
  b[_sq('h8').row][_sq('h8').col] = const ChessPiece(PieceType.king, PieceColor.black);
  return b;
}

void main() {
  group('pawn promotion choice', () {
    test('offers queen, rook, bishop and knight', () {
      expect(
        kPromotionPieces,
        equals([
          PieceType.queen,
          PieceType.rook,
          PieceType.bishop,
          PieceType.knight,
        ]),
      );
    });

    test('isPromotionMove only for a pawn reaching the last rank', () {
      final b = _whitePromotionBoard();
      expect(isPromotionMove(b, _sq('a7'), _sq('a8')), isTrue);
      expect(isPromotionMove(b, _sq('e1'), _sq('e2')), isFalse);
    });

    for (final type in kPromotionPieces) {
      test('applyMove promotes to ${type.name}', () {
        final next = applyMove(
          _whitePromotionBoard(),
          _sq('a7'),
          _sq('a8'),
          promotion: type,
        );
        expect(next[0][0]!.type, equals(type));
        expect(next[0][0]!.color, equals(PieceColor.white));
        expect(next[_sq('a7').row][0], isNull);
      });
    }

    test('defaults to a queen', () {
      final next = applyMove(_whitePromotionBoard(), _sq('a7'), _sq('a8'));
      expect(next[0][0]!.type, equals(PieceType.queen));
    });

    test('black pawns promote too', () {
      final b = _empty();
      b[_sq('b2').row][1] = const ChessPiece(PieceType.pawn, PieceColor.black);
      b[_sq('e8').row][4] = const ChessPiece(PieceType.king, PieceColor.black);
      b[_sq('e3').row][4] = const ChessPiece(PieceType.king, PieceColor.white);
      final next = applyMove(b, _sq('b2'), _sq('b1'), promotion: PieceType.knight);
      expect(next[7][1]!.type, equals(PieceType.knight));
      expect(next[7][1]!.color, equals(PieceColor.black));
    });

    test('OfflineGame records the chosen piece', () {
      final g = OfflineGame.fromPosition(_whitePromotionBoard(), PieceColor.white);
      expect(
        g.tryMove(_sq('a7'), _sq('a8'), promotion: PieceType.rook),
        isTrue,
      );
      expect(g.board[0][0]!.type, equals(PieceType.rook));
      expect(g.moves.last.promotion, equals(PieceType.rook));
    });

    test('OfflineGame rejects promoting to a king or pawn', () {
      final g = OfflineGame.fromPosition(_whitePromotionBoard(), PieceColor.white);
      expect(g.tryMove(_sq('a7'), _sq('a8'), promotion: PieceType.king), isFalse);
      expect(g.tryMove(_sq('a7'), _sq('a8'), promotion: PieceType.pawn), isFalse);
      expect(g.moves, isEmpty);
    });

    test('undo restores the pawn', () {
      final g = OfflineGame.fromPosition(_whitePromotionBoard(), PieceColor.white);
      g.tryMove(_sq('a7'), _sq('a8'), promotion: PieceType.bishop);
      g.undoPly();
      expect(g.board[_sq('a7').row][0]!.type, equals(PieceType.pawn));
      expect(g.board[0][0], isNull);
    });

    test('non-promotion moves have no promotion recorded', () {
      final g = OfflineGame();
      g.tryMove(_sq('e2'), _sq('e4'));
      expect(g.moves.last.promotion, isNull);
    });
  });
}
