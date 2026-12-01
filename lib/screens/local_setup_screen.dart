import 'package:flutter/material.dart';

import '../chess/time_control.dart';
import '../offline/offline_prefs.dart';
import '../services/custom_board_store.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_card.dart';
import '../widgets/time_control_picker.dart';
import 'local_game_screen.dart';

/// Pick untimed play or a time control, then start a pass-and-play game.
class LocalSetupScreen extends StatefulWidget {
  const LocalSetupScreen({super.key, this.customBoard});

  /// Play this saved custom board instead of the standard start.
  final CustomBoard? customBoard;

  @override
  State<LocalSetupScreen> createState() => _LocalSetupScreenState();
}

class _LocalSetupScreenState extends State<LocalSetupScreen> {
  TimeControl? _timeControl;
  bool _loaded = false;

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
      builder: (_) => LocalGameScreen(
        timeControl: _timeControl,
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
                          Icon(Icons.people_alt_outlined, color: AppColors.gold),
                          SizedBox(width: 10),
                          Expanded(
                            child: Text('Local Multiplayer',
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
                                  ? 'Pass and play on one device'
                                  : 'Custom board: ${widget.customBoard!.name} — pass and play, no internet needed',
                              style: TextStyle(
                                  color: AppColors.textMuted, fontSize: 13),
                            ),
                          ),
                        ],
                      ),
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
}
