import 'package:chess_arena/chess/board_validation.dart';
import 'package:chess_arena/chess/captured.dart';
import 'package:chess_arena/chess/initial_board.dart';
import 'package:chess_arena/chess/models.dart';
import 'package:chess_arena/chess/notation.dart';
import 'package:chess_arena/offline/local_game_controller.dart';
import 'package:chess_arena/services/custom_board_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// Builds a board from {'e1': 'wK', 'e8': 'bK', ...}.
Board boardOf(Map<String, String> pieces) {
  const types = {
    'K': PieceType.king,
    'Q': PieceType.queen,
    'R': PieceType.rook,
    'B': PieceType.bishop,
    'N': PieceType.knight,
    'P': PieceType.pawn,
  };
  final b = createEmptyBoard();
  pieces.forEach((sq, code) {
    final p = algebraicToPosition(sq);
    b[p.row][p.col] = ChessPiece(
        types[code[1]]!, code[0] == 'w' ? PieceColor.white : PieceColor.black);
  });
  return b;
}

String firstIssue(Board b) => validateBoard(b).first.message;

void main() {
  group('validateBoard', () {
    test('empty board is missing both kings', () {
      final issues = validateBoard(createEmptyBoard());
      expect(issues.length, 2);
      expect(issues[0].message, contains('White King is missing'));
      expect(issues[1].message, contains('Black King is missing'));
    });

    test('standard position is valid', () {
      expect(validateBoard(createInitialBoard()), isEmpty);
    });

    test('any number of pieces is fine as long as the kings are right', () {
      final b = boardOf({
        'e1': 'wK', 'e8': 'bK',
        'a2': 'wQ', 'b2': 'wQ', 'c2': 'wQ', 'd2': 'wQ',
        'a7': 'bN', 'b7': 'bN', 'c7': 'bN', 'd7': 'bN', 'h7': 'bP',
      });
      expect(validateBoard(b), isEmpty);
    });

    test('two kings of one colour are rejected with their squares', () {
      final b = boardOf({'e1': 'wK', 'a1': 'wK', 'e8': 'bK', 'd4': 'wQ'});
      final issues = validateBoard(b);
      expect(issues.single.message, contains('2 White Kings'));
      expect(issues.single.squares.length, 2);
    });

    test('pawns on the first or last rank are rejected', () {
      final b = boardOf({'e1': 'wK', 'e8': 'bK', 'a8': 'wP', 'h1': 'bP'});
      final issue = validateBoard(b).single;
      expect(issue.message, contains('first or last rank'));
      expect(issue.squares.length, 2);
    });

    test('Black in check on White\'s first move is rejected', () {
      final b = boardOf({'e1': 'wK', 'e8': 'bK', 'a8': 'wR'});
      expect(firstIssue(b), contains('Black King is in check'));
    });

    test('touching kings are rejected', () {
      final b = boardOf({'e4': 'wK', 'e5': 'bK', 'a2': 'wQ'});
      expect(firstIssue(b), contains('Black King is in check'));
    });

    test('White already checkmated is rejected', () {
      final b = boardOf({'h1': 'wK', 'g2': 'bQ', 'g3': 'bK'});
      expect(firstIssue(b), contains('checkmated'));
    });

    test('White already stalemated is rejected', () {
      final b = boardOf({'a1': 'wK', 'c2': 'bQ', 'e8': 'bK'});
      expect(firstIssue(b), contains('stalemate'));
    });

    test('bare kings (no possible win) are rejected', () {
      final b = boardOf({'e1': 'wK', 'e8': 'bK'});
      expect(firstIssue(b), contains('Not enough material'));
    });

    test('White in check at the start is allowed', () {
      final b = boardOf({'e1': 'wK', 'e8': 'bK', 'e5': 'bR'});
      expect(validateBoard(b), isEmpty);
    });
  });

  group('validateBoardName', () {
    test('requires a name', () {
      expect(validateBoardName('   ', const []), isNotNull);
    });
    test('limits the length', () {
      expect(validateBoardName('x' * (maxBoardNameLength + 1), const []),
          isNotNull);
      expect(validateBoardName('x' * maxBoardNameLength, const []), isNull);
    });
    test('names are unique, ignoring case and spaces', () {
      expect(validateBoardName(' my board ', const ['My Board']), isNotNull);
      expect(validateBoardName('Other', const ['My Board']), isNull);
    });
  });

  group('CustomBoard storage model', () {
    test('survives a JSON round trip', () {
      final saved = CustomBoard.create(
          '  Queens  ', boardOf({'e1': 'wK', 'e8': 'bK', 'd1': 'wQ'}));
      final back = CustomBoard.tryFromJson(saved.toJson())!;
      expect(back.id, saved.id);
      expect(back.name, 'Queens');
      expect(back.pieceCount, 3);
      expect(back.board[7][3]!.type, PieceType.queen);
    });

    test('malformed entries are ignored, not fatal', () {
      expect(CustomBoard.tryFromJson({'id': 'x'}), isNull);
      expect(
          CustomBoard.tryFromJson(
              {'id': 'x', 'name': 'n', 'cells': ['wK'], 'updated_at': 1}),
          isNull);
    });
  });

  group('playing a custom board', () {
    final start = boardOf({
      'e1': 'wK', 'e8': 'bK', 'a1': 'wR', 'h8': 'bR', 'a2': 'wQ',
    });

    test('local game starts from the custom position, White to move', () {
      final c = LocalGameController(initialBoard: start);
      expect(c.turn, PieceColor.white);
      expect(c.game.board[7][0]!.type, PieceType.rook);
      expect(c.game.board[6][4], isNull); // no standard pawns
      expect(c.move(algebraicToPosition('a2'), algebraicToPosition('a7')),
          isTrue);
    });

    test('restart returns to the custom position', () {
      final c = LocalGameController(initialBoard: start);
      c.move(algebraicToPosition('a2'), algebraicToPosition('a7'));
      c.restart();
      expect(c.game.moves, isEmpty);
      expect(c.game.board[6][0]!.type, PieceType.queen);
    });

    test('captured pieces are measured against the custom start', () {
      // Black began with a king and a rook only: nothing is "captured".
      final now = boardOf({'e1': 'wK', 'e8': 'bK', 'h8': 'bR'});
      expect(capturedPiecesOf(now, PieceColor.black, startBoard: start),
          isEmpty);
      // Against the standard start the same position would look like a
      // massacre.
      expect(capturedPiecesOf(now, PieceColor.black), isNotEmpty);
      // Losing the rook shows up.
      final lost = boardOf({'e1': 'wK', 'e8': 'bK'});
      expect(capturedPiecesOf(lost, PieceColor.black, startBoard: start),
          [PieceType.rook]);
    });
  });
}
