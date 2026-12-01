import 'dart:async';
import 'dart:io' show Platform;

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import 'ai/stockfish_engine.dart';
import 'ai/uci/default_transport.dart';
import 'firebase_options.dart';
import 'screens/lan_menu_screen.dart';
import 'screens/lobby_screen.dart';
import 'screens/local_setup_screen.dart';
import 'screens/name_screen.dart';
import 'screens/offline_setup_screen.dart';
import 'services/active_game_tracker.dart';
import 'services/player_store.dart';
import 'services/sound_service.dart';
import 'theme/app_theme.dart';
import 'theme/board_theme.dart';
import 'widgets/app_background.dart';
import 'widgets/glass_card.dart';

bool get _isWindows => !kIsWeb && Platform.isWindows;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Saved board / piece choice, so the very first board is already styled.
  await AppearanceSettings.instance.load();
  await SoundService.instance.load();
  SoundService.instance.warmUp(); // not awaited: runs while the app starts

  // Stockfish plays "vs computer" and reviews games. It loads in the
  // background so the first move is not slow; if it cannot start, the
  // built-in engine takes over automatically.
  StockfishEngine.shared = StockfishEngine(
    transportFactory: startDefaultTransport,
  );
  unawaited(StockfishEngine.shared!.warmUp());

  if (_isWindows) {
    await windowManager.ensureInitialized();
    const options = WindowOptions(
      size: Size(1280, 820),
      minimumSize: Size(420, 640),
      center: true,
      title: 'ChessArena',
      titleBarStyle: TitleBarStyle.normal,
      backgroundColor: Color(0xFF0B1220),
    );
    await windowManager.waitUntilReadyToShow(options, () async {
      await windowManager.setPreventClose(true);
      await windowManager.show();
      await windowManager.focus();
    });
  }

  // The checked-in firebase_options.dart is a placeholder until
  // `flutterfire configure` replaces it with real credentials.
  if (DefaultFirebaseOptions.currentPlatform.apiKey.startsWith('YOUR_')) {
    runApp(const _FirebaseSetupApp());
    return;
  }

  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  runApp(const ChessArenaApp());
}

/// Shown until `flutterfire configure` has generated real credentials.
class _FirebaseSetupApp extends StatelessWidget {
  const _FirebaseSetupApp();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark(),
      builder: (context, child) =>
          AppBackground(child: child ?? const SizedBox.shrink()),
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: EdgeInsets.all(28),
            child: GlassCard(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Firebase is not configured yet',
                      style:
                          TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                  SizedBox(height: 12),
                  Text(
                    'Run these in the project folder, then restart the app:\n\n'
                    '  dart pub global activate flutterfire_cli\n'
                    '  flutterfire configure --platforms=android,windows\n\n'
                    'See README.md for the full Firebase setup.',
                    style: TextStyle(height: 1.5),
                  ),
                  const SizedBox(height: 20),
                  // Playing against the computer needs no Firebase at all.
                  Builder(
                    builder: (context) => OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const OfflineSetupScreen(),
                        ),
                      ),
                      icon: const Icon(Icons.smart_toy_outlined),
                      label: const Text('Play vs Computer (offline)'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Builder(
                    builder: (context) => OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const LocalSetupScreen(),
                        ),
                      ),
                      icon: const Icon(Icons.people_alt_outlined),
                      label: const Text('Local Multiplayer (offline)'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  // Wi-Fi / hotspot play needs no Firebase either.
                  Builder(
                    builder: (context) => OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const LanMenuScreen(),
                        ),
                      ),
                      icon: const Icon(Icons.wifi_tethering_rounded),
                      label: const Text('Wi-Fi / Hotspot Multiplayer (offline)'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ChessArenaApp extends StatelessWidget {
  const ChessArenaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ChessArena',
      scrollBehavior: const _NoScrollbarBehavior(), 
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark(),
      themeMode: ThemeMode.dark,
      builder: (context, child) =>
          AppBackground(child: child ?? const SizedBox.shrink()),
      home: const _Root(),
    );
  }
}

/// Decides between the name prompt and the lobby, and handles app-close
/// forfeits (the equivalent of the website's `beforeunload`).
class _Root extends StatefulWidget {
  const _Root();

  @override
  State<_Root> createState() => _RootState();
}

class _RootState extends State<_Root> with WidgetsBindingObserver, WindowListener {
  String? _name;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_isWindows) windowManager.addListener(this);
    PlayerStore.loadName().then((n) {
      if (!mounted) return;
      setState(() {
        _name = n;
        _loaded = true;
      });
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_isWindows) windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) {
      ActiveGameTracker.forfeitIfPlaying();
      unawaited(StockfishEngine.shared?.dispose() ?? Future<void>.value());
    }
  }

  @override
  void onWindowClose() async {
    await ActiveGameTracker.forfeitIfPlaying();
    // The engine runs on its own native thread; stop it so the process exits.
    await StockfishEngine.shared?.dispose();
    await windowManager.setPreventClose(false);
    await windowManager.close();
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      child: _name == null
          ? NameScreen(
              key: const ValueKey('name'),
              onNameSet: (n) => setState(() => _name = n),
            )
          : LobbyScreen(
              key: ValueKey('lobby-$_name'),
              playerName: _name!,
              onChangeName: () => setState(() => _name = null),
            ),
    );
  }
}

/// Hides the scrollbar everywhere; scrolling itself still works.
class _NoScrollbarBehavior extends MaterialScrollBehavior {
  const _NoScrollbarBehavior();

  @override
  Widget buildScrollbar(
          BuildContext context, Widget child, ScrollableDetails details) =>
      child;
}