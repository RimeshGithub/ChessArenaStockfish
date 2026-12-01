import 'package:flutter/material.dart';

import '../widgets/appearance_sheet.dart';
import '../services/player_store.dart';
import '../services/sound_service.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_card.dart';
import 'custom_boards_screen.dart';
import 'game_history_screen.dart';
import 'lan_menu_screen.dart';
import 'local_setup_screen.dart';
import 'offline_setup_screen.dart';
import 'online_menu_screen.dart';

/// Home screen: one button per play mode. Each mode has its own menu where
/// the time control (and anything else) is chosen.
class LobbyScreen extends StatelessWidget {
  const LobbyScreen({
    super.key,
    required this.playerName,
    required this.onChangeName,
  });

  final String playerName;
  final VoidCallback onChangeName;

  Future<void> _changeName() async {
    await PlayerStore.clearName();
    onChangeName();
  }

  void _push(BuildContext context, Widget screen) {
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Align(
                  alignment: Alignment.centerRight,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ValueListenableBuilder<bool>(
                        valueListenable: SoundService.instance.enabled,
                        builder: (_, on, __) => IconButton.filledTonal(
                          tooltip: on ? 'Sound on' : 'Sound off',
                          onPressed: () =>
                              SoundService.instance.setEnabled(!on),
                          icon: Icon(on
                              ? Icons.volume_up_rounded
                              : Icons.volume_off_rounded),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filledTonal(
                        tooltip: 'Game history',
                        onPressed: () =>
                            _push(context, const GameHistoryScreen()),
                        icon: const Icon(Icons.history_rounded),
                      ),
                      const SizedBox(width: 8),
                      const AppearanceButton(),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    BrandMark(size: 56),
                    SizedBox(width: 14),
                    BrandTitle(fontSize: 36),
                  ],
                ),
                const SizedBox(height: 15),
                Center(child: _playerChip()),
                const SizedBox(height: 25),
                _ModeButton(
                  icon: Icons.smart_toy_outlined,
                  title: 'Play vs Computer',
                  subtitle: 'Play against the AI engine at your level',
                  badge: 'Offline',
                  onTap: () => _push(context, OfflineSetupScreen(playerName: playerName)),
                ),
                const SizedBox(height: 10),
                _ModeButton(
                  icon: Icons.people_alt_outlined,
                  title: 'Local Multiplayer',
                  subtitle: 'Pass and play with a friend on one device',
                  badge: 'Offline',
                  onTap: () => _push(context, const LocalSetupScreen()),
                ),
                const SizedBox(height: 10),
                _ModeButton(
                  icon: Icons.public_rounded,
                  title: 'Online Multiplayer',
                  subtitle: 'Play with anyone in the world or create a private game',
                  badge: 'Internet',
                  onTap: () =>
                      _push(context, OnlineMenuScreen(playerName: playerName)),
                ),
                const SizedBox(height: 10),
                _ModeButton(
                  icon: Icons.wifi_tethering_rounded,
                  title: 'Hotspot Multiplayer',
                  subtitle:
                      'Play a friend nearby over Wi-Fi or a hotspot',
                  badge: 'Offline',
                  onTap: () =>
                      _push(context, LanMenuScreen(playerName: playerName)),
                ),
                const SizedBox(height: 10),
                _ModeButton(
                  icon: Icons.grid_view_rounded,
                  title: 'Custom Board Mode',
                  subtitle:
                      'Design your own custom board, then play it',
                  badge: 'Editor',
                  onTap: () => _push(
                      context, CustomBoardsScreen(playerName: playerName)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _playerChip() {
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 6, 6, 6),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(40),
        border: Border.all(color: AppColors.outline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircleAvatar(
            radius: 16,
            backgroundColor: AppColors.gold,
            child: Text(
              playerName.isEmpty ? '?' : playerName[0].toUpperCase(),
              style: const TextStyle(
                  color: Color(0xFF1B1303), fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(width: 10),
          const Text('Playing as ',
              style: TextStyle(color: AppColors.textMuted)),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              playerName,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: 'Change name',
            visualDensity: VisualDensity.compact,
            onPressed: _changeName,
            icon: const Icon(Icons.edit_outlined, size: 18),
          ),
        ],
      ),
    );
  }
}

/// Large tappable tile for one play mode.
class _ModeButton extends StatelessWidget {
  const _ModeButton({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.badge,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final badgeColor = switch (badge) {
      'Internet' => AppColors.gold,
      'Editor' => const Color(0xFF60A5FA),
      _ => AppColors.emerald,
    };
    return Semantics(
      button: true,
      label: title,
      child: Material(
        color: AppColors.surface.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(22),
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: AppColors.outline),
            ),
            child: Row(
              children: [
                Container(
                  width: 54,
                  height: 54,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    color: AppColors.gold.withValues(alpha: 0.14),
                  ),
                  child: Icon(icon, color: AppColors.gold, size: 28),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(title,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 18, fontWeight: FontWeight.w800)),
                          ),
                          // const SizedBox(width: 8),
                          // Container(
                          //   padding: const EdgeInsets.symmetric(
                          //       horizontal: 8, vertical: 2),
                          //   decoration: BoxDecoration(
                          //     borderRadius: BorderRadius.circular(10),
                          //     color: badgeColor.withValues(alpha: 0.15),
                          //   ),
                          //   child: Text(badge,
                          //       style: TextStyle(
                          //           fontSize: 11,
                          //           fontWeight: FontWeight.w700,
                          //           color: badgeColor)),
                          // ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(subtitle,
                          style: const TextStyle(
                              color: AppColors.textMuted,
                              fontSize: 13.5,
                              height: 1.3)),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                const Icon(Icons.chevron_right_rounded,
                    color: AppColors.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
