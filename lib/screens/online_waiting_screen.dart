import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../chess/time_control.dart';
import '../lan/lan_protocol.dart' show LanColorChoice;
import '../services/active_game_tracker.dart';
import '../services/custom_board_store.dart';
import '../services/game_repository.dart';
import '../services/matchmaking.dart';
import '../services/models.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_card.dart';
import 'game_screen.dart';

enum OnlineMode { quick, privateRoom }

/// Waiting room for both online modes.
///
/// * Quick Start: puts us in the matchmaking queue and pairs us with the next
///   player searching with the same time control.
/// * Private Room: shows the Game ID (copy / share) until a friend enters it.
///
/// Either way, the moment an opponent is seated this screen swaps itself for
/// the [GameScreen].
class OnlineWaitingScreen extends StatefulWidget {
  const OnlineWaitingScreen({
    super.key,
    required this.playerName,
    required this.mode,
    required this.timeControl,
    this.customBoard,
    this.hostColor = LanColorChoice.white,
  });

  final String playerName;
  final OnlineMode mode;
  final TimeControl? timeControl;

  /// Private rooms only: the custom board the game starts from.
  final CustomBoard? customBoard;

  /// Private rooms only: the side the creator wants to play.
  final LanColorChoice hostColor;

  @override
  State<OnlineWaitingScreen> createState() => _OnlineWaitingScreenState();
}

class _OnlineWaitingScreenState extends State<OnlineWaitingScreen> {
  final _repo = GameRepository();

  String? _gameId;
  String? _error;
  bool _entered = false; // handed over to the game screen
  bool _merging = false; // folding our room into an older one
  bool _leaving = false;
  int _seconds = 0;

  StreamSubscription<GameData?>? _gameSub;
  StreamSubscription<List<QueueEntry>>? _queueSub;
  Timer? _heartbeat;
  Timer? _clock;

  bool get _quick => widget.mode == OnlineMode.quick;

  @override
  void initState() {
    super.initState();
    ActiveGameTracker.register(_cancelOnAppClose);
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && !_entered) setState(() => _seconds++);
    });
    _start();
  }

  @override
  void dispose() {
    ActiveGameTracker.unregisterIf(_cancelOnAppClose);
    _clock?.cancel();
    _heartbeat?.cancel();
    _gameSub?.cancel();
    _queueSub?.cancel();
    super.dispose();
  }

  // ------------------------------------------------------------- lifecycle

  Future<void> _start() async {
    if (_error != null) setState(() => _error = null);
    try {
      final id = _quick
          ? await _repo.createQueueGame(
              widget.playerName,
              timeControl: widget.timeControl,
            )
          : await _repo.createPrivateGame(
              widget.playerName,
              timeControl: widget.timeControl,
              customBoard: widget.customBoard?.board,
              customBoardName: widget.customBoard?.name,
              hostColor: widget.hostColor,
            );
      if (!mounted) {
        // Backed out while the room was being created: don't leave it behind.
        unawaited(_repo.cancelWaitingGame(id).then((_) {}, onError: (_) {}));
        return;
      }
      setState(() => _gameId = id);

      _gameSub = _repo.watchGame(id).listen(_onGame, onError: (Object _) {});
      if (_quick) {
        _queueSub = _repo
            .watchQueue(widget.timeControl)
            .listen(_onQueue, onError: (Object _) {});
        _heartbeat = Timer.periodic(
          queueHeartbeatEvery,
          (_) => _repo.heartbeat(id),
        );
      }
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _error = _quick
            ? 'Could not start searching. Check your connection.'
            : 'Could not create the room. Check your connection.',
      );
    }
  }

  /// Our own room changed: if someone sat down opposite us, play.
  void _onGame(GameData? g) {
    if (g == null || _entered) return;
    if (g.status == GameStatus.active && g.blackPlayerName != null) {
      _openGame(g.id);
    }
  }

  /// Quick Start only: look for an older searching player to join.
  void _onQueue(List<QueueEntry> queue) {
    final id = _gameId;
    if (id == null || _entered || _merging || _leaving) return;
    final me = queue.where((e) => e.id == id).firstOrNull;
    if (me == null) return;
    final target = pickOpponent(
      me: me,
      myName: widget.playerName,
      queue: queue,
    );
    if (target != null) _mergeInto(target);
  }

  Future<void> _mergeInto(QueueEntry target) async {
    final myId = _gameId;
    if (myId == null) return;
    _merging = true; // our room is about to vanish; ignore that snapshot
    try {
      final ok = await _repo.mergeIntoQueueGame(
        myGameId: myId,
        targetId: target.id,
        playerName: widget.playerName,
      );
      if (!mounted) return;
      if (ok) {
        _openGame(target.id);
      } else {
        _merging = false; // target was taken, or someone joined us instead
      }
    } catch (_) {
      _merging = false; // retried on the next queue update
    }
  }

  void _openGame(String id) {
    if (_entered || !mounted) return;
    _entered = true;
    _heartbeat?.cancel();
    _queueSub?.cancel();
    _gameSub?.cancel();
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => GameScreen(gameId: id, playerName: widget.playerName),
      ),
    );
  }

  Future<void> _cancelOnAppClose() async {
    final id = _gameId;
    if (id == null || _entered) return;
    await _repo.cancelWaitingGame(id);
  }

  Future<void> _cancel() async {
    if (_leaving) return;
    final id = _gameId;
    if (id == null || _entered) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    setState(() => _leaving = true);
    try {
      final result = await _repo.cancelWaitingGame(id);
      if (!mounted) return;
      if (result == CancelResult.started) {
        // An opponent joined at the very last moment: the game is on.
        _openGame(id);
        return;
      }
      Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() => _leaving = false);
      _toast('Could not cancel. Check your connection and try again.');
    }
  }

  // ---------------------------------------------------------------- actions

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String _inviteText(String id) {
    final tc = widget.timeControl;
    final custom = widget.customBoard;
    return 'Play chess with me on ChessArena!\n'
        'Game ID: $id'
        '${tc == null ? '' : ' (${tc.fullLabel})'}'
        '${custom == null ? '' : '\nCustom board: ${custom.name}'}\n'
        'Open ChessArena → Online Multiplayer → Private Game → '
        'enter the Game ID.';
  }

  Future<void> _copyId(String id) async {
    await Clipboard.setData(ClipboardData(text: id));
    _toast('Game ID copied');
  }

  Future<void> _share(String id) async {
    try {
      await Share.share(_inviteText(id), subject: 'ChessArena game invite');
    } catch (_) {
      // No share sheet on this platform: put the invite on the clipboard.
      await Clipboard.setData(ClipboardData(text: _inviteText(id)));
      _toast('Invite copied — paste it into any chat');
    }
  }

  // ------------------------------------------------------------------ build

  String get _elapsed {
    final m = _seconds ~/ 60;
    final s = (_seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _cancel();
      },
      child: Scaffold(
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
                        onPressed: _leaving ? null : _cancel,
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
                    child: _error != null
                        ? _errorBody()
                        : (_quick ? _searchingBody() : _privateBody()),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _timeChip() {
    final tc = widget.timeControl;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(
          tc == null ? Icons.all_inclusive_rounded : Icons.timer_outlined,
          size: 16,
          color: AppColors.gold,
        ),
        const SizedBox(width: 6),
        Text(
          tc == null ? 'No time limit' : tc.fullLabel,
          style: const TextStyle(
            fontWeight: FontWeight.w700,
            color: AppColors.gold,
          ),
        ),
      ],
    );
  }

  Widget _cancelButton(String label) => OutlinedButton.icon(
    onPressed: _leaving ? null : _cancel,
    icon: const Icon(Icons.close_rounded),
    label: Text(_leaving ? 'Cancelling...' : label),
  );

  Widget _searchingBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        const Center(
          child: SizedBox(
            width: 64,
            height: 64,
            child: CircularProgressIndicator(strokeWidth: 5),
          ),
        ),
        const SizedBox(height: 22),
        const Text(
          'Searching for an opponent...',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        Text(
          'Waiting $_elapsed — the game starts as soon as someone is found',
          textAlign: TextAlign.center,
          style: const TextStyle(color: AppColors.textMuted),
        ),
        const SizedBox(height: 14),
        _timeChip(),
        const SizedBox(height: 24),
        _cancelButton('Cancel Search'),
      ],
    );
  }

  Widget _privateBody() {
    final id = _gameId;
    if (id == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 40),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final tc = widget.timeControl;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Row(
          children: [
            SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
            SizedBox(width: 14),
            Expanded(
              child: Text(
                'Waiting for an opponent...',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        const Text(
          'Your private game is accessible to others via the Game'
          'ID. It starts as soon as they join.',
          style: TextStyle(color: AppColors.textMuted, height: 1.4),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _InfoChip(
              Icons.timer_outlined,
              tc == null ? 'Untimed' : tc.fullLabel,
            ),
            _InfoChip(
              Icons.person_outline_rounded,
              'You play ${widget.hostColor.label}',
            ),
            if (widget.customBoard != null)
              _InfoChip(
                Icons.grid_view_rounded,
                'Custom board: ${widget.customBoard!.name}',
              ),
          ],
        ),
        const SizedBox(height: 18),
        _gameIdBox(id),
        const SizedBox(height: 18),
        _cancelButton('Cancel'),
      ],
    );
  }

  /// The Game ID to hand to a friend, with copy and share buttons.
  Widget _gameIdBox(String id) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: AppColors.surfaceHigh,
        border: Border.all(color: AppColors.outline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'SHARE YOUR GAME ID',
            style: TextStyle(
              fontSize: 11,
              letterSpacing: 1.1,
              fontWeight: FontWeight.w700,
              color: AppColors.textMuted,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Tell them to choose Private Game and enter:',
            style: TextStyle(color: AppColors.textMuted, fontSize: 13),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: SelectableText(
                  id,
                  style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 4,
                    color: AppColors.gold,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Copy',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.copy_rounded, size: 18),
                onPressed: () => _copyId(id),
              ),
              IconButton(
                tooltip: 'Share',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.share_rounded, size: 18),
                onPressed: () => _share(id),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _errorBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Icon(
          Icons.wifi_off_rounded,
          size: 44,
          color: AppColors.textMuted,
        ),
        const SizedBox(height: 12),
        Text(
          _error!,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 16),
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: _start,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Try Again'),
        ),
      ],
    );
  }
}

/// Small pill with an icon, like the one on the Hotspot waiting card.
class _InfoChip extends StatelessWidget {
  const _InfoChip(this.icon, this.label);

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: AppColors.gold.withValues(alpha: 0.15),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: AppColors.gold),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: AppColors.gold,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
