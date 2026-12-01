import 'package:flutter/material.dart';

import '../services/custom_board_store.dart';
import '../theme/app_theme.dart';
import '../widgets/board_editor_grid.dart';
import '../widgets/glass_card.dart';
import 'custom_board_editor_screen.dart';
import 'lan_menu_screen.dart';
import 'offline_setup_screen.dart';
import 'local_setup_screen.dart';
import 'online_setup_screen.dart';
import 'online_waiting_screen.dart';

/// Custom Board Mode: the user's saved boards, with create / edit / delete and
/// four ways to play any of them.
class CustomBoardsScreen extends StatefulWidget {
  const CustomBoardsScreen({super.key, required this.playerName});

  final String playerName;

  @override
  State<CustomBoardsScreen> createState() => _CustomBoardsScreenState();
}

class _CustomBoardsScreenState extends State<CustomBoardsScreen> {
  List<CustomBoard> _boards = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final boards = await CustomBoardStore.load();
    if (!mounted) return;
    setState(() {
      _boards = boards;
      _loading = false;
    });
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openEditor([CustomBoard? board]) async {
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => CustomBoardEditorScreen(
        existing: board,
        otherNames: [
          for (final b in _boards)
            if (b.id != board?.id) b.name,
        ],
      ),
    ));
    await _reload();
    if (saved == true) _toast(board == null ? 'Board saved' : 'Changes saved');
  }

  Future<void> _delete(CustomBoard board) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete "${board.name}"?'),
        content: const Text('This board will be removed from this device.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.ruby,
              foregroundColor: Colors.white,
              minimumSize: const Size(0, 44),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await CustomBoardStore.delete(board.id);
    } catch (_) {
      _toast('Could not delete the board.');
    }
    await _reload();
  }

  /// Ask how to play [board]: pass-and-play, a private online room, or over
  /// Wi-Fi / hotspot.
  Future<void> _play(CustomBoard board) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Play "${board.name}" custom board',
                  style: const TextStyle(
                      fontSize: 19, fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              ListTile(
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
                leading: const Icon(Icons.smart_toy_outlined,
                    color: AppColors.gold),
                title: const Text('Play vs Computer',
                    style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: const Text('Challenge the AI on this board'),
                onTap: () => Navigator.pop(ctx, 'computer'),
              ),
              ListTile(
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
                leading:
                    const Icon(Icons.people_alt_outlined, color: AppColors.gold),
                title: const Text('Local Multiplayer',
                    style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: const Text('Pass and play on this device'),
                onTap: () => Navigator.pop(ctx, 'local'),
              ),
              ListTile(
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
                leading: const Icon(Icons.lock_outline_rounded,
                    color: AppColors.gold),
                title: const Text('Private Online Multiplayer',
                    style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle:
                    const Text('Create a room and share the Game ID'),
                onTap: () => Navigator.pop(ctx, 'online'),
              ),
              ListTile(
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
                leading: const Icon(Icons.wifi_tethering_rounded,
                    color: AppColors.gold),
                title: const Text('Hotspot Multiplayer',
                    style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: const Text(
                    'Play against someone on the same Wi-Fi or hotspot'),
                onTap: () => Navigator.pop(ctx, 'hotspot'),
              ),
              const SizedBox(height: 100),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'computer') {
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => OfflineSetupScreen(
          playerName: widget.playerName,
          customBoard: board,
        ),
      ));
    } else if (choice == 'local') {
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => LocalSetupScreen(customBoard: board),
      ));
    } else if (choice == 'hotspot') {
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => LanMenuScreen(
          playerName: widget.playerName,
          customBoard: board,
        ),
      ));
    } else {
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => OnlineSetupScreen(
          playerName: widget.playerName,
          mode: OnlineMode.privateRoom,
          customBoard: board,
        ),
      ));
    }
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
                          Icon(Icons.grid_view_rounded, color: AppColors.gold),
                          SizedBox(width: 10),
                          Expanded(
                            child: Text('Custom Board Mode',
                                style: TextStyle(
                                    fontSize: 20, fontWeight: FontWeight.w800)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Design your own custom board, save it, then play it '
                        'against the computer, with a friend on this device, '
                        'online with a Game ID, or over Wi-Fi / hotspot.',
                        style:
                            TextStyle(color: AppColors.textMuted, height: 1.35),
                      ),
                      const SizedBox(height: 18),
                      FilledButton.icon(
                        onPressed: () => _openEditor(),
                        icon: const Icon(Icons.add_rounded),
                        label: const Text('Create New Board'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 40),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_boards.isEmpty)
                  _empty()
                else ...[
                  const Padding(
                    padding: EdgeInsets.only(left: 4, bottom: 10),
                    child: Text('YOUR BOARDS',
                        style: TextStyle(
                            fontSize: 12,
                            letterSpacing: 1.2,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textMuted)),
                  ),
                  for (final b in _boards)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _tile(b),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _empty() {
    return GlassCard(
      child: Column(
        children: [
          Icon(Icons.grid_view_rounded,
              size: 44, color: AppColors.textMuted.withValues(alpha: 0.7)),
          const SizedBox(height: 10),
          const Text(
            'No custom boards yet.\nCreate one to get started!',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.textMuted, height: 1.4),
          ),
        ],
      ),
    );
  }

  Widget _tile(CustomBoard b) {
    return GlassCard(
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          MiniBoard(board: b.board),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(b.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 17, fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text('${b.pieceCount} pieces',
                    style: const TextStyle(
                        fontSize: 13, color: AppColors.textMuted)),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 40)),
                        onPressed: () => _play(b),
                        icon: const Icon(Icons.play_arrow_rounded, size: 16),
                        label: const Text('Play'),
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      tooltip: 'Edit',
                      onPressed: () => _openEditor(b),
                      icon: const Icon(Icons.edit_outlined),
                    ),
                    IconButton(
                      tooltip: 'Delete',
                      onPressed: () => _delete(b),
                      icon: const Icon(Icons.delete_outline_rounded),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}