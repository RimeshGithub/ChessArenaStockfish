import 'package:chess_arena/theme/board_theme.dart';
import 'package:chessground/chessground.dart' as cg;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final look = AppearanceSettings.instance;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await look.reset();
  });

  test('defaults to the classic board with Staunty pieces', () {
    expect(look.board.id, 'brown');
    expect(look.pieces, cg.PieceSet.staunty);
    expect(look.isDefault, isTrue);
  });

  test('board ids are unique', () {
    final ids = kBoardStyles.map((b) => b.id).toSet();
    expect(ids.length, kBoardStyles.length);
  });

  test('choices notify listeners and survive a reload', () async {
    var notified = 0;
    look.addListener(() => notified++);

    final wood = kBoardStyles.firstWhere((b) => b.id == 'wood');
    await look.setBoard(wood);
    await look.setPieces(cg.PieceSet.cburnett);
    expect(notified, 2);
    expect(look.isDefault, isFalse);

    // Forget the in-memory choice, then read it back from preferences.
    await look.load();
    expect(look.board.id, 'wood');
    expect(look.pieces, cg.PieceSet.cburnett);
  });

  test('an unknown saved id falls back to the defaults', () async {
    SharedPreferences.setMockInitialValues({
      'appearance_board': 'no-such-board',
      'appearance_pieces': 'no-such-set',
    });
    await look.load();
    expect(look.board.id, 'brown');
    expect(look.pieces, cg.PieceSet.staunty);
  });

  test('reset restores the defaults', () async {
    await look.setPieces(cg.PieceSet.merida);
    await look.reset();
    expect(look.isDefault, isTrue);
  });
}
