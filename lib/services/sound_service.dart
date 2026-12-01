import 'package:flutter/foundation.dart';
import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chess/models.dart';
import '../chess/move_validation.dart';

enum MoveSound { move, capture, check, checkmate, promote, castle }

/// Plays the short chess sound effects (move / capture / check) with the
/// SoLoud audio engine.
///
/// SoLoud keeps every effect decoded in memory and mixes overlapping plays
/// natively, so rapid moves (e.g. the AI replying instantly) never cut each
/// other off and there is no per-play file loading.
///
/// Failures are swallowed: a missing audio device must never break a game.
class SoundService {
  SoundService._();
  static final SoundService instance = SoundService._();

  /// Flip to mute every effect.
  final ValueNotifier<bool> enabled = ValueNotifier<bool>(true);

  static const _prefKey = 'sound_enabled';

  /// Restores the saved on/off choice. Call once at startup.
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      enabled.value = prefs.getBool(_prefKey) ?? true;
    } catch (_) {}
  }

  Future<void> setEnabled(bool value) async {
    enabled.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefKey, value);
    } catch (_) {}
  }

  final Map<MoveSound, AudioSource> _sources = {};
  Future<void>? _initFuture;
  bool _ready = false;

  static const _assets = {
    MoveSound.move: 'assets/sounds/move.mp3',
    MoveSound.capture: 'assets/sounds/capture.mp3',
    MoveSound.check: 'assets/sounds/check.mp3',
    MoveSound.checkmate: 'assets/sounds/checkmate.mp3',
    MoveSound.promote: 'assets/sounds/promote.mp3',
    MoveSound.castle: 'assets/sounds/castle.mp3',
  };

  Future<void> _init() => _initFuture ??= _doInit();

  Future<void> _doInit() async {
    try {
      final soloud = SoLoud.instance;
      if (!soloud.isInitialized) await soloud.init();
      for (final e in _assets.entries) {
        try {
          _sources[e.key] = await soloud.loadAsset(e.value);
        } catch (err) {
          debugPrint('SoundService could not load ${e.value}: $err');
        }
      }
      _ready = true;
    } catch (e) {
      debugPrint('SoundService init failed: $e');
    }
  }

  /// Starts the audio engine and decodes every effect at app start, so the
  /// very first real move sounds instantly.
  Future<void> warmUp() => _init();

  Future<void> play(MoveSound sound) async {
    if (!enabled.value) return;
    try {
      await _init();
      if (!_ready) return;
      final source = _sources[sound];
      if (source == null) return;
      await SoLoud.instance.play(source);
    } catch (e) {
      debugPrint('SoundService play failed: $e');
    }
  }

  /// Releases the audio engine (app shutdown).
  Future<void> dispose() async {
    try {
      if (SoLoud.instance.isInitialized) {
        for (final s in _sources.values) {
          await SoLoud.instance.disposeSource(s);
        }
        SoLoud.instance.deinit();
      }
    } catch (_) {}
    _sources.clear();
    _ready = false;
    _initFuture = null;
  }

  /// Works out which sound (if any) the change from [before] to [after]
  /// deserves. [sideToMove] is the side that moves next (so the opponent of
  /// whoever just moved). Returns null when the board did not change by a
  /// single move (new game, reset, position reload), so those stay silent.
  ///
  /// Priority: checkmate > promotion > castling > check > capture > move.
  static MoveSound? soundForChange(
    Board before,
    Board after, {
    required PieceColor sideToMove,
  }) {
    final mover = sideToMove.opposite;
    var changed = 0;
    var piecesBefore = 0;
    var piecesAfter = 0;
    var moverPawnsBefore = 0;
    var moverPawnsAfter = 0;
    Position? kingFrom;
    Position? kingTo;
    for (var r = 0; r < before.length; r++) {
      for (var c = 0; c < before[r].length; c++) {
        final a = before[r][c];
        final b = after[r][c];
        if (a != null) piecesBefore++;
        if (b != null) piecesAfter++;
        if (a?.type == PieceType.pawn && a?.color == mover) moverPawnsBefore++;
        if (b?.type == PieceType.pawn && b?.color == mover) moverPawnsAfter++;
        if (a?.type != b?.type || a?.color != b?.color) {
          changed++;
          if (a?.type == PieceType.king && a?.color == mover && b == null) {
            kingFrom = Position(r, c);
          }
          if (b?.type == PieceType.king && b?.color == mover && a == null) {
            kingTo = Position(r, c);
          }
        }
      }
    }
    // A normal move changes 2 squares, en passant 3, castling 4.
    if (changed < 2 || changed > 4) return null;
    if (piecesAfter > piecesBefore) return null;

    if (isCheckmate(after, sideToMove)) return MoveSound.checkmate;
    if (moverPawnsAfter < moverPawnsBefore) return MoveSound.promote;
    if (kingFrom != null &&
        kingTo != null &&
        kingFrom.row == kingTo.row &&
        (kingTo.col - kingFrom.col).abs() == 2) {
      return MoveSound.castle;
    }
    if (isKingInCheck(after, sideToMove)) return MoveSound.check;
    return piecesAfter < piecesBefore ? MoveSound.capture : MoveSound.move;
  }
}