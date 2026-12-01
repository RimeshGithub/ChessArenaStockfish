import 'package:chessground/chessground.dart' as cg;
import 'package:flutter/material.dart';

import '../chess/models.dart';
import '../theme/app_theme.dart';
import '../theme/board_theme.dart';
import 'chess_piece_view.dart';

/// Palette button that opens the board / piece picker. Drop it into any header
/// row; it needs no state of its own.
class AppearanceButton extends StatelessWidget {
  const AppearanceButton({super.key});

  @override
  Widget build(BuildContext context) {
    return IconButton.filledTonal(
      tooltip: 'Board & Pieces',
      onPressed: () => showAppearanceSheet(context),
      icon: const Icon(Icons.palette_outlined),
    );
  }
}

/// Bottom sheet to choose the board and the piece set. Changes apply (and are
/// saved) immediately, including to a game that is on screen behind the sheet.
Future<void> showAppearanceSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.6),
    constraints: const BoxConstraints(maxWidth: 680),
    builder: (_) => const _AppearanceSheet(),
  );
}

enum _Tab { board, pieces }

class _AppearanceSheet extends StatefulWidget {
  const _AppearanceSheet();

  @override
  State<_AppearanceSheet> createState() => _AppearanceSheetState();
}

class _AppearanceSheetState extends State<_AppearanceSheet> {
  _Tab _tab = _Tab.board;

  @override
  Widget build(BuildContext context) {
    final settings = AppearanceSettings.instance;
    final screenH = MediaQuery.sizeOf(context).height;
    // Short windows (phone in landscape): shrink the preview so the list still
    // gets room.
    final compact = screenH < 700;

    return SizedBox(
      height: screenH * (compact ? 0.96 : 0.9),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [AppColors.surfaceHigh, AppColors.bgMid],
          ),
          border: Border.all(color: AppColors.outline),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.5),
              blurRadius: 30,
            ),
          ],
        ),
        child: ListenableBuilder(
          listenable: settings,
          builder: (context, _) => Column(
            children: [
              // ---- fixed part: stays put while the list scrolls ----
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                child: Column(
                  children: [
                    Container(
                      width: 42,
                      height: 4,
                      decoration: BoxDecoration(
                        color: AppColors.textMuted.withValues(alpha: 0.5),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    SizedBox(height: compact ? 10 : 16),
                    _Header(settings: settings),
                    SizedBox(height: compact ? 10 : 18),
                    _LivePreview(settings: settings, compact: compact),
                    SizedBox(height: compact ? 10 : 20),
                    _SegmentedTabs(
                      tab: _tab,
                      onChanged: (t) => setState(() => _tab = t),
                    ),
                    const SizedBox(height: 14),
                  ],
                ),
              ),
              // ---- scrolling part: only the option list ----
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 220),
                  switchInCurve: Curves.easeOutCubic,
                  transitionBuilder: (child, anim) =>
                      FadeTransition(opacity: anim, child: child),
                  child: SingleChildScrollView(
                    // Own scroll position per tab.
                    key: ValueKey(_tab),
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
                    child: _tab == _Tab.board
                        ? _BoardGrid(settings: settings)
                        : _PieceGrid(settings: settings),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ header

class _Header extends StatelessWidget {
  const _Header({required this.settings});

  final AppearanceSettings settings;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [AppColors.gold, AppColors.goldDeep],
            ),
            boxShadow: [
              BoxShadow(
                color: AppColors.gold.withValues(alpha: 0.35),
                blurRadius: 14,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: const Icon(Icons.palette_rounded,
              color: Color(0xFF1B1303), size: 26),
        ),
        const SizedBox(width: 14),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Board & Pieces',
                style: TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.2,
                ),
              ),
              SizedBox(height: 2),
              Text(
                'Pick a look for the board & the pieces',
                style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
              ),
            ],
          ),
        ),
        AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          opacity: settings.isDefault ? 0.35 : 1,
          child: OutlinedButton.icon(
            onPressed: settings.isDefault ? null : settings.reset,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 38),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              shape: const StadiumBorder(),
              side: const BorderSide(color: AppColors.outline),
            ),
            icon: const Icon(Icons.restart_alt_rounded, size: 18),
            label: const Text('Reset'),
          ),
        ),
      ],
    );
  }
}

// ----------------------------------------------------------------- preview

/// A slice of board in the same wooden frame as the game, drawn with the
/// current choices, with the names of the board and set underneath.
class _LivePreview extends StatelessWidget {
  const _LivePreview({required this.settings, this.compact = false});

  final AppearanceSettings settings;

  /// Smaller squares and no name chips, for short windows.
  final bool compact;

  static const _back = [
    PieceType.rook,
    PieceType.knight,
    PieceType.bishop,
    PieceType.queen,
    PieceType.king,
    PieceType.pawn,
  ];

  @override
  Widget build(BuildContext context) {
    final board = settings.board;
    // Squares shrink to fit narrow phones, capped at a comfortable size.
    final width = MediaQuery.sizeOf(context).width - 40 - 24;
    final side = (width / _back.length).clamp(28.0, compact ? 34.0 : 58.0);

    Widget row(PieceColor color, bool startsLight) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < _back.length; i++)
              AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                width: side,
                height: side,
                color: (i.isEven == startsLight) ? board.light : board.dark,
                child: PieceGlyph(
                  type: _back[i],
                  color: color,
                  size: side,
                  halo: false,
                ),
              ),
          ],
        );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [AppColors.boardFrameLight, AppColors.boardFrameDark],
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.5),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                row(PieceColor.black, true),
                row(PieceColor.white, false),
              ],
            ),
          ),
        ),
        if (!compact) ...[
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          alignment: WrapAlignment.center,
          children: [
            _Chip(icon: Icons.grid_on_rounded, text: board.label),
            _Chip(icon: Icons.extension_rounded, text: settings.pieces.label),
          ],
        ),
        ],
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 5, 12, 5),
      decoration: BoxDecoration(
        color: AppColors.gold.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.gold.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: AppColors.gold),
          const SizedBox(width: 6),
          Text(
            text,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: AppColors.gold,
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- tab bar

class _SegmentedTabs extends StatelessWidget {
  const _SegmentedTabs({required this.tab, required this.onChanged});

  final _Tab tab;
  final ValueChanged<_Tab> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget seg(_Tab t, IconData icon, String label, int count) {
      final on = tab == t;
      return Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onChanged(t),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(vertical: 11),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              gradient: on
                  ? const LinearGradient(
                      colors: [AppColors.gold, AppColors.goldDeep],
                    )
                  : null,
              boxShadow: on
                  ? [
                      BoxShadow(
                        color: AppColors.gold.withValues(alpha: 0.3),
                        blurRadius: 12,
                        offset: const Offset(0, 3),
                      ),
                    ]
                  : null,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon,
                    size: 18,
                    color: on ? const Color(0xFF1B1303) : AppColors.textMuted),
                const SizedBox(width: 8),
                Text(
                  '$label  ·  $count',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                    color: on ? const Color(0xFF1B1303) : AppColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.bgBottom.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.outline),
      ),
      child: Row(
        children: [
          seg(_Tab.board, Icons.grid_on_rounded, 'Boards', kBoardStyles.length),
          seg(_Tab.pieces, Icons.extension_rounded, 'Pieces',
              cg.PieceSet.values.length),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------- grids

/// Lays [children] out in equal-width columns (3 on phones, up to 5 wide).
class _TileGrid extends StatelessWidget {
  const _TileGrid({required this.children});

  final List<Widget Function(double width)> children;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      const gap = 12.0;
      final cols = c.maxWidth >= 560 ? 5 : (c.maxWidth >= 380 ? 4 : 3);
      final w = (c.maxWidth - gap * (cols - 1)) / cols;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [for (final build in children) build(w)],
      );
    });
  }
}

class _BoardGrid extends StatelessWidget {
  const _BoardGrid({required this.settings});

  final AppearanceSettings settings;

  @override
  Widget build(BuildContext context) {
    return _TileGrid(
      children: [
        for (final style in kBoardStyles)
          (w) => _ChoiceTile(
                width: w,
                label: style.label,
                selected: style == settings.board,
                onTap: () => settings.setBoard(style),
                art: _BoardSwatch(style: style, size: w - 16),
              ),
      ],
    );
  }
}

/// Every piece set, with the default (Staunty) first.
final List<cg.PieceSet> _orderedSets = [
  kDefaultPieceSet,
  ...cg.PieceSet.values.where((s) => s != kDefaultPieceSet),
];

class _PieceGrid extends StatelessWidget {
  const _PieceGrid({required this.settings});

  final AppearanceSettings settings;

  @override
  Widget build(BuildContext context) {
    return _TileGrid(
      children: [
        for (final set in _orderedSets)
          (w) => _ChoiceTile(
                width: w,
                label: set.label,
                selected: set == settings.pieces,
                onTap: () => settings.setPieces(set),
                art: _PieceSample(
                    set: set, board: settings.board, size: w - 16),
              ),
      ],
    );
  }
}

/// A selectable tile: artwork on top, name underneath. The chosen one gets a
/// gold ring, a soft glow and a check badge.
class _ChoiceTile extends StatelessWidget {
  const _ChoiceTile({
    required this.width,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.art,
  });

  final double width;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Widget art;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedScale(
          duration: const Duration(milliseconds: 180),
          scale: selected ? 1.0 : 0.97,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: width,
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 9),
            decoration: BoxDecoration(
              color: selected
                  ? AppColors.gold.withValues(alpha: 0.10)
                  : AppColors.surface.withValues(alpha: 0.8),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: selected ? AppColors.gold : AppColors.outline,
                width: selected ? 2 : 1,
              ),
              boxShadow: selected
                  ? [
                      BoxShadow(
                        color: AppColors.gold.withValues(alpha: 0.28),
                        blurRadius: 14,
                      ),
                    ]
                  : null,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(9),
                      child: art,
                    ),
                    Positioned(
                      top: -4,
                      right: -4,
                      child: AnimatedScale(
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOutBack,
                        scale: selected ? 1 : 0,
                        child: Container(
                          padding: const EdgeInsets.all(2),
                          decoration: const BoxDecoration(
                            color: AppColors.gold,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.check_rounded,
                              size: 14, color: Color(0xFF1B1303)),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    color: selected ? AppColors.gold : AppColors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The top-left 4×4 squares of the board itself — the real artwork, so wood,
/// marble, canvas and the other textured boards show their texture, and plain
/// ones show their exact colours.
class _BoardSwatch extends StatelessWidget {
  const _BoardSwatch({required this.style, required this.size});

  final BoardStyle style;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Plain-colour checker underneath: also what you see if a texture
          // is still decoding.
          Column(
            children: [
              for (var r = 0; r < 4; r++)
                Expanded(
                  child: Row(
                    children: [
                      for (var c = 0; c < 4; c++)
                        Expanded(
                          child: ColoredBox(
                            color: (r + c).isEven ? style.light : style.dark,
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
          // The real board drawn twice as large and cropped to one corner.
          ClipRect(
            child: OverflowBox(
              alignment: Alignment.topLeft,
              minWidth: size * 2,
              maxWidth: size * 2,
              minHeight: size * 2,
              maxHeight: size * 2,
              child: style.colors.background,
            ),
          ),
        ],
      ),
    );
  }
}

/// A king and a knight of each colour from [set], on the current board's
/// colours — so both piece colours are seen on both square colours.
class _PieceSample extends StatelessWidget {
  const _PieceSample({
    required this.set,
    required this.board,
    required this.size,
  });

  final cg.PieceSet set;
  final BoardStyle board;
  final double size;

  @override
  Widget build(BuildContext context) {
    final side = size / 2;

    Widget sq(Color bg, PieceType type, PieceColor color) => Container(
          width: side,
          height: side,
          color: bg,
          child: PieceGlyph(
            type: type,
            color: color,
            size: side,
            assets: set.assets,
            // The square provides the contrast here, no glow needed.
            halo: false,
          ),
        );

    return SizedBox(
      width: size,
      height: size,
      child: Column(
        children: [
          Row(children: [
            sq(board.light, PieceType.king, PieceColor.white),
            sq(board.dark, PieceType.king, PieceColor.black),
          ]),
          Row(children: [
            sq(board.dark, PieceType.knight, PieceColor.black),
            sq(board.light, PieceType.knight, PieceColor.white),
          ]),
        ],
      ),
    );
  }
}
