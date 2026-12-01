import 'package:chessground/chessground.dart' as cg;
import 'package:dartchess/dartchess.dart' as dc;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../chess/dartchess_bridge.dart';
import '../chess/models.dart';
import '../chess/move_validation.dart';
import '../theme/app_theme.dart';
import '../services/sound_service.dart';
import '../theme/board_theme.dart';
import 'promotion_picker.dart';

/// Chessground settings for the player's current board + piece set. Everything
/// but the two artwork choices is fixed for the life of the app.
cg.ChessboardSettings _boardSettings(AppearanceSettings look) =>
    cg.ChessboardSettings(
      colorScheme: look.boardColors,
      pieceAssets: look.pieceAssets,
      borderRadius: const BorderRadius.all(Radius.circular(6)),
      enableCoordinates: true,
      animationDuration: const Duration(milliseconds: 220),
      showLastMove: true,
      showValidMoves: true,
      // Chessground's own picker is switched off: when a pawn reaches the last
      // rank, ChessBoardView asks the player with its own dialog (Queen, Rook,
      // Bishop or Knight — see showPromotionPicker) and reports the choice
      // through onMove.
      autoQueenPromotion: true,
      // No premoves: you can only move on your own turn.
      enablePremoves: false,
      // Tap a piece then a square, or drag and drop — both work.
      pieceShiftMethod: cg.PieceShiftMethod.either,
    );

/// What the board is currently showing. When a parent rebuild leaves all of
/// these unchanged we skip touching the controller entirely.
typedef _BoardKey = (
  String fen,
  bool interactive,
  PieceColor playerColor,
  Position? lastFrom,
  Position? lastTo,
  Position? checkedKing,
);

/// Interactive board, rendered by `chessground`.
///
/// ChessArena still owns every rule: the legal destinations handed to the
/// widget come from [getLegalMoves], and [onMove] only ever fires for one of
/// them. Chessground provides the Staunton piece artwork, tap-to-move and
/// drag-and-drop, animated piece movement, and the last-move / selection /
/// legal-move / check highlights. The board flips for Black.
class ChessBoardView extends StatefulWidget {
  const ChessBoardView({
    super.key,
    required this.board,
    required this.currentTurn,
    required this.playerColor,
    required this.onMove,
    required this.isGameOver,
    this.orientation,
    this.lastMoveFrom,
    this.lastMoveTo,
    this.checkedKing,
  });

  final Board board;
  final PieceColor currentTurn;
  final PieceColor playerColor;

  /// Whose side is drawn at the bottom. Defaults to [playerColor]; local
  /// two-player games set it separately so the board can turn around while
  /// the side to move changes.
  final PieceColor? orientation;

  /// Called for every legal move the player makes. [promotion] is the piece
  /// the player chose when the move promotes a pawn, otherwise null.
  final void Function(Position from, Position to, PieceType? promotion) onMove;
  final bool isGameOver;
  final Position? lastMoveFrom;
  final Position? lastMoveTo;

  /// Square of the king currently in check (if any) for the red glow.
  final Position? checkedKing;

  /// Where the frame and the squares sit when the board is drawn into a
  /// [side] x [side] box on a screen with [devicePixelRatio].
  ///
  /// Everything is snapped to whole *physical* pixels. Android phones run at
  /// 2.625x, 2.75x, 3x…; Windows at 1x, 1.25x, 1.5x…. If a square were a
  /// fractional number of device pixels, neighbouring squares and pieces would
  /// resample differently and show hairline seams / uneven edges.
  ///
  /// Exposed so overlays (arrows, badges) can line up with the squares exactly.
  static ({double frame, double square, double outer}) layoutFor(
      double side, double devicePixelRatio) {
    double snap(double v) =>
        (v * devicePixelRatio).floorToDouble() / devicePixelRatio;
    final frame = snap((side * 0.028).clamp(6.0, 16.0));
    final square = snap((side - frame * 2) / 8);
    return (frame: frame, square: square, outer: square * 8 + frame * 2);
  }

  @override
  State<ChessBoardView> createState() => _ChessBoardViewState();
}

class _ChessBoardViewState extends State<ChessBoardView> {
  late final cg.ChessboardController _controller;
  late _BoardKey _key;
  bool _overMovablePiece = false;
  bool _promoting = false; // the promotion dialog is open

  /// The last board any [ChessBoardView] showed. Flutter may rebuild this
  /// widget's State from scratch (e.g. when the game-over banner is inserted
  /// above the board), so move sounds are decided against this static value
  /// rather than against `didUpdateWidget`'s old widget.
  static Board? _lastSeenBoard;

  /// One sound per move, whoever made it (you, the AI, a remote opponent).
  void _announceMove() {
    final prev = _lastSeenBoard;
    _lastSeenBoard = widget.board;
    if (prev == null || identical(prev, widget.board)) return;
    final sound = SoundService.soundForChange(
      prev,
      widget.board,
      sideToMove: widget.currentTurn,
    );
    if (sound != null) SoundService.instance.play(sound);
  }

  PieceColor get _view => widget.orientation ?? widget.playerColor;

  bool get _interactive =>
      !widget.isGameOver && widget.currentTurn == widget.playerColor;

  _BoardKey _keyFor(String fen) => (
        fen,
        _interactive,
        widget.playerColor,
        widget.lastMoveFrom,
        widget.lastMoveTo,
        widget.checkedKing,
      );

  cg.GameData _buildGame(String fen) {
    final turn = widget.currentTurn;
    final interactive = _interactive;
    final from = widget.lastMoveFrom;
    final to = widget.lastMoveTo;
    final check = widget.checkedKing;

    return cg.GameData(
      fen: fen,
      // Not your turn / game over / spectating => a fully inert board.
      playerSide: interactive
          ? (widget.playerColor == PieceColor.white
              ? cg.PlayerSide.white
              : cg.PlayerSide.black)
          : cg.PlayerSide.none,
      sideToMove: sideOf(turn),
      validMoves: interactive ? legalMoveMap(widget.board, turn) : const {},
      lastMove: (from != null && to != null)
          ? dc.NormalMove(
              from: positionToSquare(from),
              to: positionToSquare(to),
            )
          : null,
      kingSquareInCheck: check == null ? null : positionToSquare(check),
    );
  }

  @override
  void initState() {
    super.initState();
    _announceMove();
    final fen = boardToFen(widget.board, widget.currentTurn);
    _key = _keyFor(fen);
    _controller = cg.ChessboardController(game: _buildGame(fen));
  }

  @override
  void didUpdateWidget(covariant ChessBoardView old) {
    super.didUpdateWidget(old);
    _announceMove();
    final fen = boardToFen(widget.board, widget.currentTurn);
    final key = _keyFor(fen);
    if (key == _key) return;
    _key = key;
    // Changed pieces glide to their new squares; a piece the user just dropped
    // is not animated a second time (chessground tracks that itself).
    _controller.updatePosition(_buildGame(fen));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Chessground only offers squares from [cg.GameData.validMoves], but we
  /// re-check against ChessArena's own rules so [ChessBoardView.onMove] keeps
  /// the guarantee it always had: it is only called for a legal move.
  Future<void> _handleMove(dc.Move move, {bool? viaDragAndDrop}) async {
    if (move is! dc.NormalMove) return;
    if (_promoting) return;
    final from = squareToPosition(move.from);
    final to = squareToPosition(move.to);
    if (!_interactive) return;
    if (!getLegalMoves(widget.board, from, widget.currentTurn).contains(to)) {
      return;
    }

    PieceType? promotion;
    if (isPromotionMove(widget.board, from, to)) {
      final mover = widget.currentTurn;
      _promoting = true;
      try {
        promotion = await showPromotionPicker(context, mover);
      } finally {
        _promoting = false;
      }
      if (!mounted) return;
      // The game may have moved on while the dialog was open (clock ran out,
      // opponent resigned…). If so, drop the move and redraw the real board.
      if (!_interactive ||
          widget.currentTurn != mover ||
          !getLegalMoves(widget.board, from, mover).contains(to)) {
        _controller.updatePosition(
          _buildGame(boardToFen(widget.board, widget.currentTurn)),
        );
        return;
      }
    }
    widget.onMove(from, to, promotion);
  }

  /// Pointer cursor over pieces that can be moved (desktop).
  void _onHover(Offset local, double boardSize, bool flipped) {
    var over = false;
    if (_interactive) {
      final sq = boardSize / 8;
      final x = (local.dx / sq).floor();
      final y = (local.dy / sq).floor();
      if (x >= 0 && x < 8 && y >= 0 && y < 8) {
        final pos = flipped ? Position(7 - y, 7 - x) : Position(y, x);
        over = _controller.game.validMoves.containsKey(positionToSquare(pos));
      }
    }
    if (over != _overMovablePiece) setState(() => _overMovablePiece = over);
  }

  void _clearHover() {
    if (_overMovablePiece) setState(() => _overMovablePiece = false);
  }

  @override
  Widget build(BuildContext context) {
    // Rebuild when the player picks another board or piece set.
    return ListenableBuilder(
      listenable: AppearanceSettings.instance,
      builder: (context, _) => _buildBoard(context),
    );
  }

  Widget _buildBoard(BuildContext context) {
    final flipped = _view == PieceColor.black;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final settings = _boardSettings(AppearanceSettings.instance);

    return LayoutBuilder(builder: (context, constraints) {
      final side = constraints.biggest.shortestSide;
      if (!side.isFinite || side <= 0) return const SizedBox.shrink();

      final geometry = ChessBoardView.layoutFor(side, dpr);
      final frame = geometry.frame;
      final square = geometry.square;
      if (square <= 0) return const SizedBox.shrink();
      final boardSize = square * 8;
      final outer = geometry.outer;

      return Center(
        child: Container(
          width: outer,
          height: outer,
          padding: EdgeInsets.all(frame),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(frame + 6),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [AppColors.boardFrameLight, AppColors.boardFrameDark],
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.55),
                blurRadius: 34,
                offset: const Offset(0, 16),
              ),
            ],
          ),
          child: MouseRegion(
            cursor: _overMovablePiece
                ? SystemMouseCursors.click
                : SystemMouseCursors.basic,
            onHover: (e) => _onHover(e.localPosition, boardSize, flipped),
            onExit: (_) => _clearHover(),
            // The screens put the board inside a scrollable list. Chessground
            // reads raw pointer events, so without this the list also sees the
            // drag and scrolls along with the piece.
            //
            // A pan recognizer is NOT enough: it only claims a drag after ~36 px
            // of movement, while the list's vertical-drag recognizer claims at
            // ~18 px and wins the gesture arena first. [EagerGestureRecognizer]
            // claims the touch the instant the finger goes down, so the list
            // never gets the drag. Chessground's own raw-pointer handling (tap
            // to select, drag and drop) is unaffected by the arena. Only while
            // the board is playable, so the page can still be scrolled by
            // swiping over an inert board.
            child: RawGestureDetector(
              behavior: HitTestBehavior.translucent,
              gestures: _interactive
                  ? <Type, GestureRecognizerFactory>{
                      EagerGestureRecognizer:
                          GestureRecognizerFactoryWithHandlers<
                              EagerGestureRecognizer>(
                        () => EagerGestureRecognizer(),
                        (_) {},
                      ),
                    }
                  : const <Type, GestureRecognizerFactory>{},
              child: cg.Chessboard(
                size: boardSize,
                controller: _controller,
                settings: settings,
                orientation: sideOf(_view),
                onMove: _handleMove,
              ),
            ),
          ),
        ),
      );
    });
  }
}
