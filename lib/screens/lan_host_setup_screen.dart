import 'package:flutter/material.dart';

import '../chess/time_control.dart';
import '../lan/lan_game_session.dart';
import '../lan/lan_protocol.dart';
import '../offline/offline_prefs.dart';
import '../services/custom_board_store.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_card.dart';
import '../widgets/start_countdown_overlay.dart';
import '../widgets/time_control_picker.dart';
import 'lan_game_screen.dart';

/// Host a game: pick a time control and a side, then open the room. Other
/// devices on the network see it (with your name) in their list.
class LanHostSetupScreen extends StatefulWidget {
  const LanHostSetupScreen(
      {super.key, required this.playerName, this.customBoard});

  final String playerName;

  /// Custom Board Mode: host the game on this board instead of the normal one.
  final CustomBoard? customBoard;

  @override
  State<LanHostSetupScreen> createState() => _LanHostSetupScreenState();
}

class _LanHostSetupScreenState extends State<LanHostSetupScreen> {
  TimeControl? _timeControl;
  LanColorChoice _color = LanColorChoice.random;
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

  void _create() {
    OfflinePrefs.saveTimeControl(_timeControl);
    final session = LanGameSession.host(
      name: widget.playerName,
      timeControl: _timeControl,
      colorChoice: _color,
      customBoard: widget.customBoard?.board,
      customBoardName: widget.customBoard?.name,
      countdownSeconds: kLocalStartCountdownSeconds,
    );
    Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
      builder: (_) => LanGameScreen(session: session),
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
                          Icon(Icons.wifi_tethering_rounded, color: AppColors.gold),
                          SizedBox(width: 10),
                          Expanded(
                            child: Text('Host a Game',
                                style: TextStyle(
                                    fontSize: 20, fontWeight: FontWeight.w800)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Your game will appear as "${cleanLanName(widget.playerName)}" '
                        'for everyone on this Wi-Fi or hotspot.'
                        '${widget.customBoard == null ? '' : '\nCustom board: ${widget.customBoard!.name}'}',
                        style: const TextStyle(
                            color: AppColors.textMuted, fontSize: 13),
                      ),
                      const SizedBox(height: 22),
                      const _Label('YOU PLAY'),
                      const SizedBox(height: 10),
                      SegmentedButton<LanColorChoice>(
                        showSelectedIcon: false,
                        segments: [
                          for (final c in LanColorChoice.values)
                            ButtonSegment(value: c, label: Text(c.label)),
                        ],
                        selected: {_color},
                        onSelectionChanged: (s) => setState(() => _color = s.first),
                      ),
                      const SizedBox(height: 22),
                      const _Label('TIME CONTROL'),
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
                        onPressed: _loaded ? _create : null,
                        icon: const Icon(Icons.wifi_tethering_rounded),
                        label: const Text('Open Room'),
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

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: const TextStyle(
          fontSize: 12,
          letterSpacing: 1.2,
          fontWeight: FontWeight.w700,
          color: AppColors.textMuted,
        ),
      );
}
