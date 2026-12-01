/// Lets app-level code (window close, lifecycle) forfeit the game currently
/// being played, mirroring the web app's `beforeunload` behaviour.
class ActiveGameTracker {
  static Future<void> Function()? _onAppClosing;

  static void register(Future<void> Function() onAppClosing) =>
      _onAppClosing = onAppClosing;

  static void unregister() => _onAppClosing = null;

  /// Clears the hook only if it is still [callback], so a screen that is
  /// being replaced can't wipe the registration of the screen replacing it.
  static void unregisterIf(Future<void> Function() callback) {
    if (_onAppClosing == callback) _onAppClosing = null;
  }

  static Future<void> forfeitIfPlaying() async {
    final cb = _onAppClosing;
    if (cb == null) return;
    try {
      await cb().timeout(const Duration(seconds: 3));
    } catch (_) {}
  }
}
