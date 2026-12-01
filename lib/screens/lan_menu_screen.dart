import 'package:flutter/material.dart';

import '../services/custom_board_store.dart';
import '../services/player_store.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_card.dart';
import 'lan_host_setup_screen.dart';
import 'lan_join_screen.dart';

/// Wi-Fi / Hotspot Multiplayer: host a game, or find one on this network.
///
/// Needs no internet and no server — the two devices talk directly to each
/// other over the same Wi-Fi network or phone hotspot.
class LanMenuScreen extends StatefulWidget {
  const LanMenuScreen({super.key, this.playerName, this.customBoard});

  /// Custom Board Mode: hosting uses this board; joining takes whatever board
  /// the host picked.
  final CustomBoard? customBoard;

  /// The player's display name; loaded from storage when not given.
  final String? playerName;

  @override
  State<LanMenuScreen> createState() => _LanMenuScreenState();
}

class _LanMenuScreenState extends State<LanMenuScreen> {
  String? _name;

  @override
  void initState() {
    super.initState();
    _name = widget.playerName;
    if (_name == null) {
      PlayerStore.loadName().then((n) {
        if (mounted) setState(() => _name = n ?? 'Player');
      });
    }
  }

  void _push(Widget screen) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));

  @override
  Widget build(BuildContext context) {
    final name = _name;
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
                            child: Text('Wi-Fi / Hotspot Multiplayer',
                                style: TextStyle(
                                    fontSize: 20, fontWeight: FontWeight.w800)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        widget.customBoard == null
                            ? 'Play a friend on a different device — Android or Windows '
                                'in any combination. Both devices just need to be on the '
                                'same Wi-Fi network or phone hotspot. No internet needed.'
                            : 'Play \"${widget.customBoard!.name}\" against a friend on '
                                'another device over the same Wi-Fi network or phone '
                                'hotspot. No internet needed. Host to use this board, or '
                                'join a friend\'s game — the host\'s board is sent to you.',
                        style: const TextStyle(
                            color: AppColors.textMuted, height: 1.4),
                      ),
                      const SizedBox(height: 20),
                      FilledButton.icon(
                        onPressed: name == null
                            ? null
                            : () => _push(LanHostSetupScreen(
                                playerName: name,
                                customBoard: widget.customBoard)),
                        icon: const Icon(Icons.add_rounded),
                        label: Text(widget.customBoard == null
                            ? 'Host a Game'
                            : 'Host with this Board'),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: name == null
                            ? null
                            : () => _push(LanJoinScreen(playerName: name)),
                        icon: const Icon(Icons.search_rounded),
                        label: const Text('Join a Game'),
                      ),
                    ],
                  ),
                ),
                // const SizedBox(height: 14),
                // const _Tip(
                //   icon: Icons.phone_android_rounded,
                //   text: 'No Wi-Fi around? Turn on a mobile hotspot on one device '
                //       'and connect the other device to it. On Windows use '
                //       'Settings → Network → Mobile hotspot.',
                // ),
                // const SizedBox(height: 8),
                // const _Tip(
                //   icon: Icons.shield_outlined,
                //   text: 'On Windows, allow ChessArena through the firewall when '
                //       'asked, so the other device can reach your game.',
                // ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Tip extends StatelessWidget {
  const _Tip({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: AppColors.textMuted),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text,
                style: const TextStyle(
                    color: AppColors.textMuted, fontSize: 12.5, height: 1.4)),
          ),
        ],
      ),
    );
  }
}
