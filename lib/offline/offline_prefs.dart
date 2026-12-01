import 'package:shared_preferences/shared_preferences.dart';

import '../ai/ai_engine.dart';
import '../chess/models.dart';
import '../chess/time_control.dart';

/// Remembers the last colour and difficulty chosen for vs-Computer games.
class OfflinePrefs {
  static const _colorKey = 'offline_player_color';
  static const _levelKey = 'offline_difficulty';
  static const _rotateKey = 'local_auto_rotate';
  static const _timeKey = 'last_time_control';

  static Future<({PieceColor color, AiDifficulty difficulty})> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final level = AiDifficulty.fromSaved(prefs.getString(_levelKey)) ??
          AiDifficulty.defaultLevel;
      return (
        color: PieceColor.parse(prefs.getString(_colorKey) ?? 'white'),
        difficulty: level,
      );
    } catch (_) {
      return (color: PieceColor.white, difficulty: AiDifficulty.defaultLevel);
    }
  }

  static Future<void> save(PieceColor color, AiDifficulty difficulty) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_colorKey, color.name);
      await prefs.setString(_levelKey, difficulty.name);
    } catch (_) {
      // Preferences are a convenience; never block starting a game.
    }
  }

  /// Local two-player: turn the board toward whoever is to move (default on).
  static Future<bool> loadAutoRotate() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_rotateKey) ?? true;
    } catch (_) {
      return true;
    }
  }

  static Future<void> saveAutoRotate(bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_rotateKey, value);
    } catch (_) {}
  }

  /// The last time control picked ('none' = untimed/classical). Shared by the
  /// online lobby and local two-player setup.
  static Future<TimeControl?> loadTimeControl() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return TimeControl.decode(prefs.getString(_timeKey));
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveTimeControl(TimeControl? tc) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_timeKey, tc?.encode() ?? 'none');
    } catch (_) {}
  }
}
