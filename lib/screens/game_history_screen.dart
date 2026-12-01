import 'package:flutter/material.dart';

import '../analysis/analysis_cache.dart';
import '../chess/models.dart';
import '../services/game_history_store.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_card.dart';
import 'game_analysis_screen.dart';

/// Every finished game saved on this device: open the review, or delete one
/// game (or all of them).
class GameHistoryScreen extends StatefulWidget {
  const GameHistoryScreen({super.key});

  @override
  State<GameHistoryScreen> createState() => _GameHistoryScreenState();
}

class _GameHistoryScreenState extends State<GameHistoryScreen> {
  List<SavedGame> _games = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final games = await GameHistoryStore.load();
    if (!mounted) return;
    setState(() {
      _games = games;
      _loading = false;
    });
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<bool> _confirm(String title, String body, String yes) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.ruby),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(yes),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> _review(SavedGame g) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) =>
            GameAnalysisScreen(game: g.game, bottom: g.me ?? PieceColor.white),
      ),
    );
    // A finished review is now cached: refresh to show its accuracy.
    if (mounted) setState(() {});
  }

  Future<void> _delete(SavedGame g) async {
    final ok = await _confirm(
      'Delete this game?',
      '${g.whiteName} vs ${g.blackName} will be removed from your history. '
          'This can\'t be undone.',
      'Delete',
    );
    if (!ok) return;
    try {
      await GameHistoryStore.delete(g.id);
      if (!mounted) return;
      setState(
        () => _games = [
          for (final x in _games)
            if (x.id != g.id) x,
        ],
      );
      _toast('Game deleted');
    } catch (_) {
      _toast('Could not delete the game');
    }
  }

  Future<void> _clearAll() async {
    final ok = await _confirm(
      'Delete all games?',
      'All ${_games.length} saved games will be removed. This can\'t be '
          'undone.',
      'Delete all',
    );
    if (!ok) return;
    try {
      await GameHistoryStore.clear();
      if (!mounted) return;
      setState(() => _games = const []);
      _toast('History cleared');
    } catch (_) {
      _toast('Could not clear the history');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Column(
                children: [
                  _header(),
                  const SizedBox(height: 14),
                  Expanded(child: _body()),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header() {
    return Row(
      children: [
        IconButton.filledTonal(
          tooltip: 'Back',
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        const SizedBox(width: 12),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Game History',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
              ),
              // Text(
              //   _loading
              //       ? 'Loading…'
              //       : '${_games.length} saved game${_games.length == 1 ? '' : 's'}',
              //   style: const TextStyle(
              //     fontSize: 12.5,
              //     color: AppColors.textMuted,
              //   ),
              // ),
            ],
          ),
        ),
        if (_games.isNotEmpty)
          IconButton.filledTonal(
            tooltip: 'Delete all',
            onPressed: _clearAll,
            icon: const Icon(Icons.delete_sweep_outlined),
          ),
      ],
    );
  }

  Widget _body() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_games.isEmpty) {
      return const Center(
        child: GlassCard(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.history_rounded, size: 46, color: AppColors.textMuted),
              SizedBox(height: 12),
              Text(
                'No games yet',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
              ),
              SizedBox(height: 6),
              Text(
                'Finished games are saved here automatically, so you can '
                'review them later.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.textMuted),
              ),
            ],
          ),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: 20),
      itemCount: _games.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (_, i) => _tile(_games[i]),
    );
  }

  Widget _tile(SavedGame g) {
    final analysis = AnalysisCache.instance.deepest(g.game);
    final white = analysis?.whiteAccuracy;
    final black = analysis?.blackAccuracy;

    return GlassCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _review(g),
            child: Row(
              children: [
                _modeBadge(g),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${g.whiteName}  vs  ${g.blackName}',
                        // maxLines: 1,
                        // overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${g.mode.label} · ${g.moveCount} moves\n'
                        '${_formatDate(g.savedAt)}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textMuted,
                        ),
                      ),
                      // if (white != null || black != null) ...[
                      //   const SizedBox(height: 3),
                      //   Text(
                      //     'Accuracy  White ${_pct(white)} · Black ${_pct(black)}',
                      //     style: const TextStyle(
                      //       fontSize: 12.5,
                      //       fontWeight: FontWeight.w600,
                      //       color: AppColors.gold,
                      //     ),
                      //   ),
                      // ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _resultChip(g),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: () => _review(g),
                  icon: const Icon(Icons.analytics_rounded),
                  label: Text(analysis == null ? 'Review game' : 'Open review'),
                  style: FilledButton.styleFrom(
                    textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.outlined(
                tooltip: 'Delete game',
                onPressed: () => _delete(g),
                color: AppColors.ruby,
                icon: const Icon(Icons.delete_outline_rounded),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _modeBadge(SavedGame g) {
    final icon = switch (g.mode) {
      GameMode.computer => Icons.smart_toy_outlined,
      GameMode.local => Icons.people_alt_outlined,
      GameMode.lan => Icons.wifi_tethering_rounded,
      GameMode.online => Icons.public_rounded,
    };
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: AppColors.surfaceHigh,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.outline),
      ),
      child: Icon(icon, color: AppColors.gold),
    );
  }

  Widget _resultChip(SavedGame g) {
    final color = switch (g.resultLabel) {
      'Won' => AppColors.emerald,
      'Lost' => AppColors.ruby,
      'Draw' => AppColors.gold,
      _ => const Color(0xFF60A5FA),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.7)),
      ),
      child: Text(
        g.resultLabel,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    );
  }

  String _pct(double? v) => v == null ? '—' : '${v.round()}%';

  static const _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  String _formatDate(DateTime d) {
    final hh = d.hour.toString().padLeft(2, '0');
    final mm = d.minute.toString().padLeft(2, '0');
    return '${_months[d.month - 1]} ${d.day}, ${d.year} · $hh:$mm';
  }
}
