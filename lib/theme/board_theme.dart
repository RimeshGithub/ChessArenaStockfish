import 'package:chessground/chessground.dart' as cg;
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Board + piece artwork for the whole app, chosen by the player.
///
/// Pieces come from `chessground`'s bundled piece sets (every one has 2x/3x/4x
/// WebP variants, so they stay sharp on Android phones and on Windows at
/// 100–200 % display scaling). Boards are chessground colour schemes — plain
/// colours or textured (wood, marble, canvas…). The default is the original
/// ChessArena look: Staunty pieces on the brown board.
///
/// Everything that draws a piece or the board — the playing board, move
/// history, captured-pieces tray, promotion picker — reads from
/// [AppearanceSettings.instance], so one choice re-skins the whole app.

/// One selectable board look.
class BoardStyle {
  const BoardStyle(this.id, this.label, this.colors);

  /// Stable key stored in preferences. Never rename an existing id.
  final String id;
  final String label;
  final cg.ChessboardColorScheme colors;

  Color get light => colors.lightSquare;
  Color get dark => colors.darkSquare;
}

/// Gold last-move, emerald selection / legal-move markers, on every board.
cg.ChessboardColorScheme _styled(cg.ChessboardColorScheme scheme) =>
    scheme.copyWith(
      // gold, 40 %
      lastMove: const cg.HighlightDetails(solidColor: Color(0x66F2B84B)),
      // emerald, 50 %
      selected: const cg.HighlightDetails(solidColor: Color(0x8034D399)),
      // emerald, 55 % — dots on empty squares, corner rings on captures
      validMoves: const Color(0x8C34D399),
    );

/// All boards the player can pick. The first one is the default.
final List<BoardStyle> kBoardStyles = List.unmodifiable([
  BoardStyle('brown', 'Classic', _styled(cg.ChessboardColorScheme.brown)),
  BoardStyle('green', 'Green', _styled(cg.ChessboardColorScheme.green)),
  BoardStyle('blue', 'Blue', _styled(cg.ChessboardColorScheme.blue)),
  BoardStyle('ic', 'IC', _styled(cg.ChessboardColorScheme.ic)),
  BoardStyle('grey', 'Grey', _styled(cg.ChessboardColorScheme.grey)),
  BoardStyle('olive', 'Olive', _styled(cg.ChessboardColorScheme.olive)),
  BoardStyle('purple', 'Purple', _styled(cg.ChessboardColorScheme.purple)),
  BoardStyle('purple-diag',
      'Purple diag', _styled(cg.ChessboardColorScheme.purpleDiag)),
  BoardStyle('pink-pyramid',
      'Pink', _styled(cg.ChessboardColorScheme.pinkPyramid)),
  BoardStyle('wood', 'Wood', _styled(cg.ChessboardColorScheme.wood)),
  BoardStyle('wood2', 'Wood 2', _styled(cg.ChessboardColorScheme.wood2)),
  BoardStyle('wood3', 'Wood 3', _styled(cg.ChessboardColorScheme.wood3)),
  BoardStyle('wood4', 'Wood 4', _styled(cg.ChessboardColorScheme.wood4)),
  BoardStyle('maple', 'Maple', _styled(cg.ChessboardColorScheme.maple)),
  BoardStyle('maple2', 'Maple 2', _styled(cg.ChessboardColorScheme.maple2)),
  BoardStyle('leather', 'Leather', _styled(cg.ChessboardColorScheme.leather)),
  BoardStyle('canvas', 'Canvas', _styled(cg.ChessboardColorScheme.canvas)),
  BoardStyle('blue2', 'Ocean', _styled(cg.ChessboardColorScheme.blue2)),
  BoardStyle('blue3', 'Slate', _styled(cg.ChessboardColorScheme.blue3)),
  BoardStyle('blue-marble',
      'Blue marble', _styled(cg.ChessboardColorScheme.blueMarble)),
  BoardStyle('marble', 'Marble', _styled(cg.ChessboardColorScheme.marble)),
  BoardStyle('metal', 'Metal', _styled(cg.ChessboardColorScheme.metal)),
  BoardStyle('green-plastic',
      'Plastic', _styled(cg.ChessboardColorScheme.greenPlastic)),
  BoardStyle('newspaper',
      'Newspaper', _styled(cg.ChessboardColorScheme.newspaper)),
  BoardStyle('horsey', 'Horsey', _styled(cg.ChessboardColorScheme.horsey)),
]);

/// The piece set used until the player picks another one.
const cg.PieceSet kDefaultPieceSet = cg.PieceSet.staunty;

/// The player's chosen board and piece set. Persisted; listen to rebuild when
/// either changes.
class AppearanceSettings extends ChangeNotifier {
  AppearanceSettings._();

  static final AppearanceSettings instance = AppearanceSettings._();

  static const _boardKey = 'appearance_board';
  static const _piecesKey = 'appearance_pieces';

  BoardStyle _board = kBoardStyles.first;
  cg.PieceSet _pieces = kDefaultPieceSet;

  BoardStyle get board => _board;
  cg.PieceSet get pieces => _pieces;

  cg.ChessboardColorScheme get boardColors => _board.colors;
  cg.PieceAssets get pieceAssets => _pieces.assets;

  bool get isDefault =>
      _board == kBoardStyles.first && _pieces == kDefaultPieceSet;

  /// Reads the saved choice. Call once before `runApp`; failures (or an id
  /// from a future/older version) quietly fall back to the defaults.
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final boardId = prefs.getString(_boardKey);
      final piecesId = prefs.getString(_piecesKey);
      _board = kBoardStyles.firstWhere(
        (b) => b.id == boardId,
        orElse: () => kBoardStyles.first,
      );
      _pieces = cg.PieceSet.values.firstWhere(
        (p) => p.name == piecesId,
        orElse: () => kDefaultPieceSet,
      );
    } catch (_) {
      _board = kBoardStyles.first;
      _pieces = kDefaultPieceSet;
    }
    notifyListeners();
  }

  Future<void> setBoard(BoardStyle style) async {
    if (style == _board) return;
    _board = style;
    notifyListeners();
    await _save((p) => p.setString(_boardKey, style.id));
  }

  Future<void> setPieces(cg.PieceSet set) async {
    if (set == _pieces) return;
    _pieces = set;
    notifyListeners();
    await _save((p) => p.setString(_piecesKey, set.name));
  }

  Future<void> reset() async {
    _board = kBoardStyles.first;
    _pieces = kDefaultPieceSet;
    notifyListeners();
    await _save((p) async {
      await p.remove(_boardKey);
      await p.remove(_piecesKey);
    });
  }

  Future<void> _save(Future<void> Function(SharedPreferences) write) async {
    try {
      await write(await SharedPreferences.getInstance());
    } catch (_) {
      // A style is a convenience; never let a storage problem break the UI.
    }
  }
}

/// Decodes the current piece images before the board first appears, so pieces
/// are there on the very first frame instead of popping in.
///
/// [devicePixelRatio] must be the real one for the current screen: the image
/// cache keeps whichever resolution (2x/3x/4x) it was first asked for.
/// Failures are ignored — the board will simply load the images itself.
Future<void> preloadPieceImages(double devicePixelRatio) {
  return cg.ChessgroundImages.instance
      .loadAll(AppearanceSettings.instance.pieceAssets,
          devicePixelRatio: devicePixelRatio)
      .catchError((Object _) {});
}
