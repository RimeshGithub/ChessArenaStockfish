import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../lan/lan_discovery.dart';
import '../lan/lan_game_session.dart';
import '../lan/lan_protocol.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_card.dart';
import '../widgets/start_countdown_overlay.dart';
import 'lan_game_screen.dart';

/// Join a game: lists every game that is waiting for an opponent on this
/// network (with the host's name), live. If the network blocks broadcasts,
/// the host's IP address can be typed in instead.
class LanJoinScreen extends StatefulWidget {
  const LanJoinScreen({super.key, required this.playerName});

  final String playerName;

  @override
  State<LanJoinScreen> createState() => _LanJoinScreenState();
}

class _LanJoinScreenState extends State<LanJoinScreen> {
  final _scanner = LanRoomScanner();
  final _ipController = TextEditingController();
  StreamSubscription<List<LanRoom>>? _sub;
  List<LanRoom> _rooms = const [];
  String? _scanError;
  String? _ipError;
  bool _joining = false;

  @override
  void initState() {
    super.initState();
    _startScan();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _scanner.dispose();
    _ipController.dispose();
    super.dispose();
  }

  Future<void> _startScan() async {
    _sub ??= _scanner.rooms.listen((rooms) {
      if (mounted) setState(() => _rooms = rooms);
    });
    final ok = await _scanner.start();
    if (!mounted) return;
    setState(() {
      _scanError = ok ? null : _scanner.error;
      _rooms = _scanner.current;
    });
  }

  Future<void> _refresh() async {
    _scanner.clear();
    await _scanner.stop();
    await _startScan();
  }

  /// Opens the game screen for [address]:[port], and rescans on return.
  Future<void> _join(String address, int port) async {
    if (_joining) return;
    _joining = true;
    await _scanner.stop(); // the game uses the network now
    if (!mounted) return;
    final session = LanGameSession.join(
      name: widget.playerName,
      address: address,
      port: port,
      countdownSeconds: kLocalStartCountdownSeconds,
    );
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => LanGameScreen(session: session),
    ));
    _joining = false;
    if (!mounted) return;
    _scanner.clear();
    await _startScan();
  }

  void _joinTyped() {
    final parsed = parseLanAddress(_ipController.text);
    if (parsed == null) {
      setState(() => _ipError = 'Enter the host\'s IP address, e.g. 192.168.1.20');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _ipError = null);
    _join(parsed.host, parsed.port);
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
                          const Icon(Icons.search_rounded, color: AppColors.gold),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text('Games on this network',
                                style: TextStyle(
                                    fontSize: 20, fontWeight: FontWeight.w800)),
                          ),
                          IconButton(
                            tooltip: 'Search again',
                            onPressed: _refresh,
                            icon: const Icon(Icons.refresh_rounded),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (_rooms.isEmpty) _emptyState() else ..._roomTiles(),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                _manualCard(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _roomTiles() => [
        for (final room in _rooms) ...[
          _RoomTile(room: room, onTap: () => _join(room.address, room.port)),
          const SizedBox(height: 10),
        ],
      ];

  Widget _emptyState() {
    if (_scanError != null) {
      return Text(
        '$_scanError\nYou can still join by typing the host\'s IP address below.',
        style: const TextStyle(color: AppColors.ruby, height: 1.4),
      );
    }
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 8),
      child: Column(
        children: [
          SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(strokeWidth: 3),
          ),
          SizedBox(height: 14),
          Text('Looking for games...',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
          SizedBox(height: 6),
          Text(
            'Ask your friend to choose Host a Game, and make sure you are '
            'both on the same Wi-Fi or hotspot. If this device has mobile '
            'data on and the network has no internet, try turning mobile '
            'data off.',
            textAlign: TextAlign.center,
            style: TextStyle(
                color: AppColors.textMuted, fontSize: 12.5, height: 1.4),
          ),
        ],
      ),
    );
  }

  Widget _manualCard() {
    return GlassCard(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 14),
          title: const Text('Can\'t see the game? Join by IP address',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          children: [
            const Text(
              'The host\'s screen shows its IP address while it waits for '
              'an opponent. Type it here.',
              style: TextStyle(color: AppColors.textMuted, fontSize: 13),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _ipController,
              keyboardType: TextInputType.url, // digits, '.' and ':' (a port) in one layout
              textInputAction: TextInputAction.go,
              autocorrect: false,
              enableSuggestions: false,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.:]')),
                LengthLimitingTextInputFormatter(21),
              ],
              onChanged: (_) {
                if (_ipError != null) setState(() => _ipError = null);
              },
              onSubmitted: (_) => _joinTyped(),
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              decoration: InputDecoration(
                hintText: '192.168.1.20',
                prefixIcon: const Icon(Icons.lan_outlined),
                errorText: _ipError,
                errorMaxLines: 2,
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _joinTyped,
              icon: const Icon(Icons.login_rounded),
              label: const Text('Join'),
            ),
          ],
        ),
      ),
    );
  }
}

class _RoomTile extends StatelessWidget {
  const _RoomTile({required this.room, required this.onTap});

  final LanRoom room;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tc = room.timeControl;
    final yours = room.yourColor;
    return Material(
      color: AppColors.surfaceHigh,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.outline),
          ),
          child: Row(
            children: [
              CircleAvatar(
                radius: 22,
                backgroundColor: AppColors.gold,
                child: Text(
                  room.hostName.isEmpty ? '?' : room.hostName[0].toUpperCase(),
                  style: const TextStyle(
                      color: Color(0xFF1B1303),
                      fontWeight: FontWeight.w800,
                      fontSize: 18),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(room.hostName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 17, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 3),
                    Text(
                      '${tc == null ? 'Untimed' : tc.fullLabel} · '
                      'You play ${yours == null ? 'a random side' : yours.label}'
                      '${room.boardName == null ? '' : ' · Custom board: ${room.boardName}'}',
                      style: const TextStyle(
                          color: AppColors.textMuted, fontSize: 13),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}
