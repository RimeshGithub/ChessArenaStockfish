import 'package:shared_preferences/shared_preferences.dart';

/// Persists the display name (the original app used localStorage
/// key `chess_player_name`).
class PlayerStore {
  static const _key = 'chess_player_name';

  static Future<String?> loadName() async {
    final prefs = await SharedPreferences.getInstance();
    final v = prefs.getString(_key);
    return (v == null || v.trim().isEmpty) ? null : v;
  }

  static Future<void> saveName(String name) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, name);
  }

  static Future<void> clearName() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }
}
