import 'package:flutter/material.dart';

import '../chess/time_control.dart';
import '../lan/lan_protocol.dart' show LanColorChoice;
import '../offline/offline_prefs.dart';
import '../services/custom_board_store.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_card.dart';
import '../widgets/time_control_picker.dart';
import 'online_waiting_screen.dart';

/// Pick untimed play or a time control for an online game, then start
/// searching (Quick Start) or open a private room. Mirrors the local
/// multiplayer setup so both feel the same.
class OnlineSetupScreen extends StatefulWidget {
  const OnlineSetupScreen({
    super.key,
    required this.playerName,
    required this.mode,
    this.customBoard,
  });

  final String playerName;
  final OnlineMode mode;

  /// Private rooms only: play this saved custom board.
  final CustomBoard? customBoard;

  @override
  State<OnlineSetupScreen> createState() => _OnlineSetupScreenState();
}

class _OnlineSetupScreenState extends State<OnlineSetupScreen> {
  TimeControl? _timeControl;
  LanColorChoice _color = LanColorChoice.random;
  bool _loaded = false;

  bool get _quick => widget.mode == OnlineMode.quick;

  @override
  void initState() {
    super.initState();
    OfflinePrefs.loadTimeControl().then((tc) {
      if (!mounted) return;
      setState(() {
        _timeControl = tc;
        _loaded = true;
      });
    });
  }

  void _start() {
    OfflinePrefs.saveTimeControl(_timeControl);
    Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
      builder: (_) => OnlineWaitingScreen(
        playerName: widget.playerName,
        mode: widget.mode,
        timeControl: _timeControl,
        customBoard: widget.customBoard,
        hostColor: _color,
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
                      Row(
                        children: [
                          Icon(
                              _quick
                                  ? Icons.bolt_rounded
                                  : Icons.lock_outline_rounded,
                              color: AppColors.gold),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                                _quick ? 'Quick Start' : 'Create Private Room',
                                style: const TextStyle(
                                    fontSize: 20, fontWeight: FontWeight.w800)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          // const Icon(Icons.public_rounded,
                          //     size: 16, color: AppColors.emerald),
                          // const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              _quick
                                  ? 'You\'ll be matched with another player '
                                      'who picked the same time control'
                                  : widget.customBoard == null
                                      ? 'You\'ll get a Game ID to share with a friend'
                                      : 'Custom board: ${widget.customBoard!.name} — you\'ll get a Game ID to share',
                              style: const TextStyle(
                                  color: AppColors.textMuted, fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                      if (!_quick) ...[
                        const SizedBox(height: 22),
                        const Text(
                          'YOU PLAY',
                          style: TextStyle(
                            fontSize: 12,
                            letterSpacing: 1.2,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textMuted,
                          ),
                        ),
                        const SizedBox(height: 10),
                        SegmentedButton<LanColorChoice>(
                          showSelectedIcon: false,
                          segments: [
                            for (final c in LanColorChoice.values)
                              ButtonSegment(value: c, label: Text(c.label)),
                          ],
                          selected: {_color},
                          onSelectionChanged: (s) =>
                              setState(() => _color = s.first),
                        ),
                      ],
                      const SizedBox(height: 22),
                      const Text(
                        'TIME CONTROL',
                        style: TextStyle(
                          fontSize: 12,
                          letterSpacing: 1.2,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textMuted,
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (_loaded)
                        TimeControlPicker(
                          value: _timeControl,
                          onChanged: (tc) => _timeControl = tc,
                        )
                      else
                        const SizedBox(height: 160),
                      const SizedBox(height: 22),
                      FilledButton.icon(
                        onPressed: _loaded ? _start : null,
                        icon: Icon(_quick
                            ? Icons.search_rounded
                            : Icons.add_rounded),
                        label: Text(_quick ? 'Find Match' : 'Create Room'),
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
}
