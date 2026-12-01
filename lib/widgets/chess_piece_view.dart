import 'dart:ui' as ui;

import 'package:chessground/chessground.dart' as cg;
import 'package:flutter/material.dart';

import '../chess/dartchess_bridge.dart';
import '../chess/models.dart';
import '../theme/board_theme.dart';

/// A piece drawn from the player's chosen piece set (see [AppearanceSettings]).
///
/// The playing board draws its own pieces through `chessground`; this widget is
/// for everywhere else — move history, captured pieces — so those match the
/// board exactly.
class ChessPieceView extends StatelessWidget {
  const ChessPieceView({super.key, required this.piece, required this.size});

  final ChessPiece piece;
  final double size;

  @override
  Widget build(BuildContext context) {
    return PieceGlyph(type: piece.type, color: piece.color, size: size);
  }
}

class PieceGlyph extends StatelessWidget {
  const PieceGlyph({
    super.key,
    required this.type,
    required this.color,
    required this.size,
    bool? halo,
    this.assets,
  }) : _halo = halo;

  final PieceType type;
  final PieceColor color;
  final double size;

  /// Draw from this set instead of the player's chosen one (used by the
  /// appearance picker to preview sets other than the current one).
  final cg.PieceAssets? assets;

  /// Soft light glow behind the piece. Defaults to on for black pieces, whose
  /// charcoal body would otherwise sink into ChessArena's dark UI surfaces.
  /// (On the board itself the squares provide the contrast, so none is needed.)
  final bool? _halo;

  bool get _showHalo => _halo ?? color == PieceColor.black;

  @override
  Widget build(BuildContext context) {
    final explicit = assets;
    if (explicit != null) return _draw(explicit);
    // Re-skin live when the player picks another piece set.
    return ListenableBuilder(
      listenable: AppearanceSettings.instance,
      builder: (context, _) => _draw(AppearanceSettings.instance.pieceAssets),
    );
  }

  Widget _draw(cg.PieceAssets set) {
    final asset = set[pieceKindOf(type, color)]!;

    Image image() => Image(
          image: asset,
          width: size,
          height: size,
          fit: BoxFit.contain,
          // Downscaling a 128–512 px source to icon size: medium quality keeps
          // thin strokes (crosses, crowns) crisp instead of shimmering.
          filterQuality: FilterQuality.medium,
          isAntiAlias: true,
          gaplessPlayback: true,
          excludeFromSemantics: true,
        );

    final glow = size * 0.055;

    return Semantics(
      image: true,
      label: '${color.label} ${type.name}',
      child: SizedBox(
        width: size,
        height: size,
        child: _showHalo
            ? Stack(
                clipBehavior: Clip.none,
                fit: StackFit.expand,
                children: [
                  ImageFiltered(
                    imageFilter: ui.ImageFilter.blur(
                      sigmaX: glow,
                      sigmaY: glow,
                      tileMode: TileMode.decal,
                    ),
                    child: ColorFiltered(
                      colorFilter: const ColorFilter.mode(
                        Color(0xE6F1E6D0),
                        BlendMode.srcIn,
                      ),
                      child: image(),
                    ),
                  ),
                  image(),
                ],
              )
            : image(),
      ),
    );
  }
}
