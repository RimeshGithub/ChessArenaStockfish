import 'package:flutter/material.dart';

import '../chess/board_validation.dart';
import '../chess/initial_board.dart';
import '../chess/models.dart';
import '../chess/notation.dart';
import '../services/custom_board_store.dart';
import '../theme/app_theme.dart';
import '../widgets/board_editor_grid.dart';
import '../widgets/chess_piece_view.dart';
import '../widgets/glass_card.dart';

/// Create or edit a custom board. A new board starts completely empty.
///
/// Pops with `true` once the board has been saved.
class CustomBoardEditorScreen extends StatefulWidget {
  const CustomBoardEditorScreen({
    super.key,
    this.existing,
    this.otherNames = const [],
  });

  /// The board being edited, or null to build a new one.
  final CustomBoard? existing;

  /// Names of the user's other saved boards (names must be unique).
  final List<String> otherNames;

  @override
  State<CustomBoardEditorScreen> createState() =>
      _CustomBoardEditorScreenState();
}

class _CustomBoardEditorScreenState extends State<CustomBoardEditorScreen> {
  late Board _board = widget.existing?.board ?? createEmptyBoard();
  late final _nameCtrl =
      TextEditingController(text: widget.existing?.name ?? 'Custom Board');
  late final String _startSig;
  late final String _startName;

  /// Selected palette tool. [_erase] wins over [_piece] when set.
  PieceType _type = PieceType.king;
  PieceColor _color = PieceColor.white;
  bool _erase = false;

  bool _touched = false; // show validation once the user has started
  String? _nameError;
  bool _saving = false;

  bool get _editing => widget.existing != null;

  bool get _dirty =>
      boardToJson(_board).join(',') != _startSig ||
      _nameCtrl.text.trim() != _startName.trim();

  @override
  void initState() {
    super.initState();
    // Snapshot now (not lazily) so unsaved-change detection has a baseline.
    _startSig = boardToJson(_board).join(',');
    _startName = _nameCtrl.text;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- editing

  void _onSquareTap(Position p) {
    String? note;
    setState(() {
      _touched = true;
      final current = _board[p.row][p.col];
      if (_erase) {
        _board[p.row][p.col] = null;
        return;
      }
      // Tapping the same piece again takes it off.
      if (current != null && current.type == _type && current.color == _color) {
        _board[p.row][p.col] = null;
        return;
      }
      // One king per side: placing a second one moves the first.
      if (_type == PieceType.king) {
        for (var r = 0; r < 8; r++) {
          for (var c = 0; c < 8; c++) {
            final q = _board[r][c];
            if (q != null && q.type == PieceType.king && q.color == _color) {
              _board[r][c] = null;
              note = 'The ${_color.label} King moved to '
                  '${positionToAlgebraic(p)} — only one per side is allowed.';
            }
          }
        }
      }
      _board[p.row][p.col] = ChessPiece(_type, _color);
    });
    if (note != null) _toast(note!);
  }

  Future<void> _replaceBoard(Board next, String what) async {
    final hasPieces = _board.any((row) => row.any((p) => p != null));
    if (hasPieces &&
        !await _confirm(
            what, 'This replaces every piece currently on the board.', what)) {
      return;
    }
    setState(() {
      _board = next;
      _touched = true;
    });
  }

  // ------------------------------------------------------------------ save

  Future<void> _save() async {
    if (_saving) return;
    final nameError = validateBoardName(_nameCtrl.text, widget.otherNames);
    final issues = validateBoard(_board);
    setState(() {
      _touched = true;
      _nameError = nameError;
    });
    if (nameError != null || issues.isNotEmpty) {
      final n = issues.length + (nameError == null ? 0 : 1);
      _toast('Can\'t save yet — fix the $n problem${n == 1 ? '' : 's'} shown.');
      return;
    }

    setState(() => _saving = true);
    try {
      final saved = _editing
          ? widget.existing!.copyWith(name: _nameCtrl.text, board: _board)
          : CustomBoard.create(_nameCtrl.text, _board);
      await CustomBoardStore.save(saved);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      _toast('Could not save the board. Please try again.');
    }
  }

  Future<void> _onBack() async {
    if (_dirty &&
        !await _confirm('Discard changes?',
            'Your edits to this board haven\'t been saved.', 'Discard')) {
      return;
    }
    if (mounted) Navigator.of(context).pop(false);
  }

  Future<bool> _confirm(String title, String body, String action) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    );
    return ok == true;
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final issues = _touched ? validateBoard(_board) : const <BoardIssue>[];
    final errorSquares = [for (final i in issues) ...i.squares];

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBack();
      },
      child: Scaffold(
        body: SafeArea(
          child: LayoutBuilder(builder: (context, c) {
            final wide = c.maxWidth >= 900;
            final board = BoardEditorGrid(
              board: _board,
              onSquareTap: _onSquareTap,
              errorSquares: errorSquares,
            );

            if (wide) {
              return Padding(
                padding: const EdgeInsets.all(24),
                child: Row(
                  children: [
                    Expanded(
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 720),
                          child: AspectRatio(aspectRatio: 1, child: board),
                        ),
                      ),
                    ),
                    const SizedBox(width: 24),
                    SizedBox(
                      width: 400,
                      child: ListView(
                        children: [
                          _header(),
                          const SizedBox(height: 14),
                          ..._controls(issues),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }

            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: ListView(
                  padding: const EdgeInsets.all(14),
                  children: [
                    _header(),
                    const SizedBox(height: 12),
                    _nameField(),
                    const SizedBox(height: 12),
                    AspectRatio(aspectRatio: 1, child: board),
                    const SizedBox(height: 14),
                    ..._controls(issues, includeName: false),
                  ],
                ),
              ),
            );
          }),
        ),
      ),
    );
  }

  Widget _header() {
    return Row(
      children: [
        IconButton.filledTonal(
          tooltip: 'Back',
          onPressed: _onBack,
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(_editing ? 'Edit Board' : 'New Custom Board',
              style:
                  const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
        ),
      ],
    );
  }

  Widget _nameField() {
    return TextField(
      controller: _nameCtrl,
      maxLength: maxBoardNameLength,
      textInputAction: TextInputAction.done,
      onChanged: (_) => setState(() => _nameError = null),
      decoration: InputDecoration(
        labelText: 'Board name',
        hintText: 'e.g. Queens vs Rooks',
        prefixIcon: const Icon(Icons.edit_outlined),
        errorText: _nameError,
        counterText: '',
      ),
    );
  }

  List<Widget> _controls(List<BoardIssue> issues, {bool includeName = true}) {
    return [
      if (includeName) ...[_nameField(), const SizedBox(height: 14)],
      GlassCard(
        padding: const EdgeInsets.all(14),
        child: _palette(),
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => _replaceBoard(createEmptyBoard(), 'Clear board'),
              icon: const Icon(Icons.layers_clear_outlined),
              label: const Text('Clear Board'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () =>
                  _replaceBoard(createInitialBoard(), 'Standard position'),
              icon: const Icon(Icons.restart_alt_rounded),
              label: const Text('Standard'),
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      _validationCard(issues),
      const SizedBox(height: 14),
      FilledButton.icon(
        onPressed: _saving ? null : _save,
        icon: _saving
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2.4))
            : const Icon(Icons.save_rounded),
        label: Text(_saving
            ? 'Saving...'
            : (_editing ? 'Save Changes' : 'Save Board')),
      ),
      const SizedBox(height: 8),
    ];
  }

  // ---------------------------------------------------------------- palette

  int _count(PieceColor color) => _board
      .expand((row) => row)
      .where((p) => p != null && p.color == color)
      .length;

  Widget _palette() {
    Widget row(PieceColor color) => Row(
          children: [
            for (final t in const [
              PieceType.king,
              PieceType.queen,
              PieceType.rook,
              PieceType.bishop,
              PieceType.knight,
              PieceType.pawn,
            ])
              Expanded(
                child: _ToolButton(
                  tooltip: '${color.label} ${t.name}',
                  selected: !_erase && _type == t && _color == color,
                  onTap: () => setState(() {
                    _erase = false;
                    _type = t;
                    _color = color;
                  }),
                  child: PieceGlyph(type: t, color: color, size: 36),
                ),
              ),
          ],
        );

    Widget label(String text, int count) => Padding(
          padding: const EdgeInsets.fromLTRB(2, 0, 2, 4),
          child: Row(
            children: [
              Text(text,
                  style: const TextStyle(
                      fontSize: 12,
                      letterSpacing: 1.2,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textMuted)),
              const Spacer(),
              Text('$count piece${count == 1 ? '' : 's'}',
                  style: const TextStyle(
                      fontSize: 12, color: AppColors.textMuted)),
            ],
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        label('WHITE', _count(PieceColor.white)),
        row(PieceColor.white),
        const SizedBox(height: 10),
        label('BLACK', _count(PieceColor.black)),
        row(PieceColor.black),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 44),
            side: BorderSide(
                color: _erase ? AppColors.gold : AppColors.outline,
                width: _erase ? 2 : 1),
            backgroundColor:
                _erase ? AppColors.gold.withValues(alpha: 0.12) : null,
          ),
          onPressed: () => setState(() => _erase = !_erase),
          icon: const Icon(Icons.auto_fix_normal_outlined),
          label: Text(_erase ? 'Eraser on — tap a piece' : 'Eraser'),
        ),
        const SizedBox(height: 10),
        const Text(
          'Pick a piece, then tap squares to place it. Tap a piece again to '
          'remove it. One King per side.',
          style: TextStyle(
              fontSize: 12.5, color: AppColors.textMuted, height: 1.35),
        ),
      ],
    );
  }

  // ------------------------------------------------------------- validation

  Widget _validationCard(List<BoardIssue> issues) {
    if (!_touched) {
      return GlassCard(
        padding: const EdgeInsets.all(14),
        child: const Row(
          children: [
            Icon(Icons.info_outline_rounded, color: AppColors.textMuted),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Start by placing both Kings. Any other pieces are optional, '
                'in any number.',
                style: TextStyle(color: AppColors.textMuted, height: 1.35),
              ),
            ),
          ],
        ),
      );
    }

    final ok = issues.isEmpty;
    final color = ok ? AppColors.emerald : AppColors.ruby;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        color: color.withValues(alpha: 0.12),
        border: Border.all(color: color, width: 1.4),
      ),
      child: ok
          ? const Row(
              children: [
                Icon(Icons.check_circle_rounded, color: AppColors.emerald),
                SizedBox(width: 10),
                Expanded(
                  child: Text('Board is valid — ready to save.',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.error_outline_rounded,
                        color: AppColors.ruby),
                    const SizedBox(width: 10),
                    Text(
                        '${issues.length} problem${issues.length == 1 ? '' : 's'} to fix',
                        style: const TextStyle(fontWeight: FontWeight.w800)),
                  ],
                ),
                const SizedBox(height: 8),
                for (final i in issues)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(top: 2),
                          child: Icon(Icons.circle,
                              size: 7, color: AppColors.ruby),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(i.message,
                              style: const TextStyle(height: 1.35)),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({
    required this.child,
    required this.selected,
    required this.onTap,
    required this.tooltip,
  });

  final Widget child;
  final bool selected;
  final VoidCallback onTap;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(2),
      child: Tooltip(
        message: tooltip,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Container(
            height: 52,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: selected
                  ? AppColors.gold.withValues(alpha: 0.18)
                  : AppColors.surfaceHigh.withValues(alpha: 0.6),
              border: Border.all(
                  color: selected ? AppColors.gold : AppColors.outline,
                  width: selected ? 2 : 1),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}
