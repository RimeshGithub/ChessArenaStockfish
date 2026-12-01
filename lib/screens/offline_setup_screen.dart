import 'package:flutter/material.dart';

import '../ai/ai_engine.dart';
import '../chess/models.dart';
import '../offline/offline_prefs.dart';
import '../services/custom_board_store.dart';
import '../theme/app_theme.dart';
import '../widgets/chess_piece_view.dart';
import '../widgets/glass_card.dart';
import 'offline_game_screen.dart';

/// Pick a colour and a difficulty, then start a game against the computer.
class OfflineSetupScreen extends StatefulWidget {
  const OfflineSetupScreen(
      {super.key, this.playerName = 'You', this.customBoard});

  final String playerName;

  /// Custom Board Mode: play this saved board against the computer.
  final CustomBoard? customBoard;

  @override
  State<OfflineSetupScreen> createState() => _OfflineSetupScreenState();
}

class _OfflineSetupScreenState extends State<OfflineSetupScreen> {
  PieceColor _color = PieceColor.white;
  AiDifficulty _level = AiDifficulty.defaultLevel;

  @override
  void initState() {
    super.initState();
    OfflinePrefs.load().then((p) {
      if (!mounted) return;
      setState(() {
        _color = p.color;
        _level = p.difficulty;
      });
    });
  }

  void _start() {
    OfflinePrefs.save(_color, _level);
    Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
      builder: (_) => OfflineGameScreen(
        playerColor: _color,
        difficulty: _level,
        playerName: widget.playerName,
        customBoard: widget.customBoard,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Row(
                  children: [
                    IconButton.filledTonal(
                      tooltip: 'Back',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.arrow_back_rounded),
                    ),
                    const SizedBox(width: 12),
                    const BrandMark(size: 40),
                    const SizedBox(width: 10),
                    const BrandTitle(fontSize: 26),
                  ],
                ),
                const SizedBox(height: 16),
                GlassCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.smart_toy_outlined, color: AppColors.gold),
                          SizedBox(width: 10),
                          Expanded(
                            child: Text('Play vs Computer',
                                style: TextStyle(
                                    fontSize: 20, fontWeight: FontWeight.w800)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          // Icon(Icons.wifi_off_rounded,
                          //     size: 16, color: AppColors.emerald),
                          // SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              widget.customBoard == null
                                  ? 'Play against the AI engine at your level'
                                  : 'Custom board: ${widget.customBoard!.name} — play against the AI engine at your level',
                              style: TextStyle(
                                  color: AppColors.textMuted, fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 22),
                      const _SectionLabel('Play as'),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(child: _colorTile(PieceColor.white)),
                          const SizedBox(width: 12),
                          Expanded(child: _colorTile(PieceColor.black)),
                        ],
                      ),
                      const SizedBox(height: 22),
                      const _SectionLabel('Difficulty (1-10)'),
                      const SizedBox(height: 10),
                      _levelPicker(),
                      const SizedBox(height: 12),
                      _levelSummary(_level),
                      const SizedBox(height: 10),
                      FilledButton.icon(
                        onPressed: _start,
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: const Text('Start Game'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _colorTile(PieceColor c) {
    return _ChoiceTile(
      selected: _color == c,
      onTap: () => setState(() => _color = c),
      child: Column(
        children: [
          PieceGlyph(type: PieceType.king, color: c, size: 52),
          const SizedBox(height: 6),
          Text(c.label,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 2),
          Text(
            c == PieceColor.white ? 'You move\nfirst' : 'Computer moves\nfirst',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }

  /// Two rows of five numbered buttons: 1-5 and 6-10.
  Widget _levelPicker() {
    final all = AiDifficulty.values;
    Widget row(List<AiDifficulty> levels) => Row(
          children: [
            for (var i = 0; i < levels.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(child: _levelButton(levels[i])),
            ],
          ],
        );
    return Column(
      children: [
        row(all.sublist(0, 5)),
        const SizedBox(height: 8),
        row(all.sublist(5)),
      ],
    );
  }

  Widget _levelButton(AiDifficulty d) {
    final selected = _level == d;
    return Semantics(
      button: true,
      selected: selected,
      label: d.label,
      child: _ChoiceTile(
        selected: selected,
        onTap: () => setState(() => _level = d),
        child: Center(
          child: Text(
            '${d.number}',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: selected ? AppColors.gold : null,
            ),
          ),
        ),
      ),
    );
  }

  /// Name, rough rating and one-line description of the chosen level.
  Widget _levelSummary(AiDifficulty d) {
    return _ChoiceTile(
      selected: false,
      onTap: () {},
      child: Row(
        children: [
          _StrengthBars(filled: d.number, active: true),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${d.label}    ${d.eloHint} Elo',
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(d.description,
                    style: const TextStyle(
                        fontSize: 13, color: AppColors.textMuted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
        text.toUpperCase(),
        style: const TextStyle(
          fontSize: 12,
          letterSpacing: 1.2,
          fontWeight: FontWeight.w700,
          color: AppColors.textMuted,
        ),
      );
}

class _ChoiceTile extends StatelessWidget {
  const _ChoiceTile({
    required this.selected,
    required this.onTap,
    required this.child,
  });

  final bool selected;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            color: selected
                ? AppColors.gold.withValues(alpha: 0.12)
                : AppColors.surfaceHigh.withValues(alpha: 0.5),
            border: Border.all(
              color: selected ? AppColors.gold : AppColors.outline,
              width: selected ? 1.8 : 1,
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Ten little bars; the first [filled] are lit.
class _StrengthBars extends StatelessWidget {
  const _StrengthBars({required this.filled, required this.active});
  final int filled;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (var i = 0; i < 10; i++)
          Container(
            width: 4,
            height: 6.0 + i * 2.5,
            margin: const EdgeInsets.only(right: 2),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(2),
              color: i < filled
                  ? (active ? AppColors.gold : AppColors.textMuted)
                  : AppColors.outline,
            ),
          ),
      ],
    );
  }
}
