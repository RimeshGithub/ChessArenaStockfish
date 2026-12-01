import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/game_repository.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_card.dart';
import 'game_screen.dart';
import 'online_setup_screen.dart';
import 'online_waiting_screen.dart';

/// Online Multiplayer: Quick Start (matchmaking) or Private Game (Game ID).
class OnlineMenuScreen extends StatefulWidget {
  const OnlineMenuScreen({super.key, required this.playerName});

  final String playerName;

  @override
  State<OnlineMenuScreen> createState() => _OnlineMenuScreenState();
}

class _OnlineMenuScreenState extends State<OnlineMenuScreen> {
  final _repo = GameRepository();
  final _idController = TextEditingController();

  bool _joining = false;
  String? _joinError;

  @override
  void dispose() {
    _idController.dispose();
    super.dispose();
  }

  void _openSetup(OnlineMode mode) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) =>
          OnlineSetupScreen(playerName: widget.playerName, mode: mode),
    ));
  }

  Future<void> _join() async {
    if (_joining) return;
    final id = GameRepository.normalizeGameId(_idController.text);
    if (!GameRepository.isValidGameId(id)) {
      setState(() => _joinError =
          'Enter the ${GameRepository.gameIdLength}-character Game ID.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _joining = true;
      _joinError = null;
    });

    String? error;
    var joined = false;
    try {
      switch (await _repo.joinPrivateGame(id, widget.playerName)) {
        case JoinResult.joined:
          joined = true;
        case JoinResult.notFound:
          error = 'No private game found with that ID. Check it and try again.';
        case JoinResult.unavailable:
          error = 'That game has already started or is full.';
        case JoinResult.sameName:
          error = 'The host is using the same name as you. One of you needs '
              'to change their name first.';
      }
    } catch (_) {
      error = 'Could not join the game. Check your connection.';
    }
    if (!mounted) return;
    setState(() {
      _joining = false;
      _joinError = error;
    });
    if (joined) {
      _idController.clear();
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => GameScreen(gameId: id, playerName: widget.playerName),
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
                _quickCard(),
                const SizedBox(height: 16),
                _privateCard(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _title(IconData icon, String text) => Row(
        children: [
          Icon(icon, color: AppColors.gold),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text,
                style:
                    const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          ),
        ],
      );

  Widget _quickCard() {
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _title(Icons.bolt_rounded, 'Quick Start'),
          const SizedBox(height: 6),
          const Text(
            'Join the matchmaking queue and get paired with the next '
            'available player automatically.',
            style: TextStyle(color: AppColors.textMuted, height: 1.35),
          ),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: () => _openSetup(OnlineMode.quick),
            icon: const Icon(Icons.search_rounded),
            label: const Text('Quick Start'),
          ),
        ],
      ),
    );
  }

  Widget _privateCard() {
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _title(Icons.lock_outline_rounded, 'Private Game'),
          const SizedBox(height: 6),
          const Text(
            'Play with a friend. Create a room and share its Game ID, or '
            'enter a Game ID you were given.',
            style: TextStyle(color: AppColors.textMuted, height: 1.35),
          ),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: () => _openSetup(OnlineMode.privateRoom),
            icon: const Icon(Icons.add_rounded),
            label: const Text('Create Private Room'),
          ),
          const SizedBox(height: 18),
          const Row(
            children: [
              Expanded(child: Divider(color: AppColors.outline)),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: 12),
                child: Text('OR JOIN WITH A GAME ID',
                    style: TextStyle(
                        fontSize: 11,
                        letterSpacing: 1.1,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textMuted)),
              ),
              Expanded(child: Divider(color: AppColors.outline)),
            ],
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _idController,
            enabled: !_joining,
            textCapitalization: TextCapitalization.characters,
            textInputAction: TextInputAction.go,
            autocorrect: false,
            enableSuggestions: false,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9 \-]')),
              LengthLimitingTextInputFormatter(16),
            ],
            onChanged: (_) {
              if (_joinError != null) setState(() => _joinError = null);
            },
            onSubmitted: (_) => _join(),
            style: const TextStyle(
                fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: 4),
            decoration: InputDecoration(
              hintText: 'Game ID',
              prefixIcon: const Icon(Icons.vpn_key_outlined),
              errorText: _joinError,
              errorMaxLines: 3,
              suffixIcon: IconButton(
                tooltip: 'Paste',
                icon: const Icon(Icons.content_paste_rounded),
                onPressed: _joining
                    ? null
                    : () async {
                        final data = await Clipboard.getData(Clipboard.kTextPlain);
                        final text = data?.text;
                        if (text == null || !mounted) return;
                        setState(() {
                          _idController.text =
                              GameRepository.normalizeGameId(text);
                          _joinError = null;
                        });
                      },
              ),
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _joining ? null : _join,
            icon: _joining
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2.4),
                  )
                : const Icon(Icons.login_rounded),
            label: Text(_joining ? 'Joining...' : 'Join Game'),
          ),
        ],
      ),
    );
  }
}
