# ChessArena

Flutter rebuild of the Next.js **Online Chess** game — realtime multiplayer
chess for **Android** and **Windows desktop**, backed by **Firebase Cloud
Firestore**.

## Features (carried over from the web app)

- Name-only entry (no accounts); name is remembered on the device
- Home screen with separate buttons for Online Multiplayer, Local Multiplayer, Wi-Fi / Hotspot Multiplayer and Play vs Computer
- Online Multiplayer: **Quick Start** (matchmaking queue) and **Private Game** (shareable Game ID)
- Realtime sync through Firestore snapshot listeners (no polling)
- Full move validation: all piece moves, pawn double-step, can't leave your king in check, check / checkmate / stalemate detection, pawn promotion (choose Queen, Rook, Bishop or Knight)
- Board flips for Black; selected square, legal-move dots, capture rings
- Quit-with-confirmation (forfeit), disconnect forfeit on window/app close, results banners, finished games cleaned up from the database

### New in the Flutter version

Staunton-style pieces (the `staunty` set) and the board are rendered by the
[`chessground`](https://pub.dev/packages/chessground) package, with animated
moves and both tap-to-move and drag-and-drop. Swap the set in
`lib/theme/board_theme.dart`.

Last-move and king-in-check highlighting, captured pieces, a live move
history, board coordinates, animated turn indicator, responsive layouts
(two-pane desktop / single-column phone), and atomic moves (a Firestore
transaction rejects a move if the turn already changed).

> Rules note: like the original, castling and en passant are **not**
> implemented, and pawns promote to a piece of your choice (the computer always picks a queen).

### Online Multiplayer

Both options first open a time-control menu (the same one Local Multiplayer
uses), then a waiting screen.

- **Quick Start** — creates a room in the matchmaking queue and searches for
  another player who picked the *same time control*. When two players search at
  once, the newer room folds into the older one in a single Firestore
  transaction, so both always land in the same game. Rooms whose owner stopped
  sending heartbeats (app killed) are ignored. Cancelling deletes the room.
- **Private Game** — **Create Private Room** generates a unique 6-character
  Game ID (no 0/O/1/I), shown with **Copy ID** and **Share** buttons. Anyone
  who enters that exact ID under **Join with a Game ID** takes the Black seat.
  Private rooms never appear in the quick queue, and there is no public list of
  games. Both players need different display names.

Every multiplayer game (local, quick-start and private, custom boards included) begins with a countdown (**3 seconds** in Local Multiplayer, **5 seconds** online): moves are blocked and clocks stay stopped until it ends, and Restart in Local Multiplayer counts down again. Play vs Computer is unaffected. Online, each player counts down on their own screen from the moment the game is live, so the two may differ by a fraction of a second.

Quick Start adds `queue_key` and `heartbeat_at` to the game document, and
private rooms set `is_private`; the existing `firestore.rules` already allow
this. Sharing uses the `share_plus` package (run `flutter pub get`); where a
platform has no share sheet the invite text is copied instead.

### Custom Board Mode

The home screen's **Custom Board Mode** opens your saved boards.

- **Editor** — **Create New Board** starts from an empty board. Pick a White or
  Black piece (King, Queen, Rook, Bishop, Knight, Pawn) and tap squares to
  place it; tap a piece again, or use the **Eraser**, to remove it. Any number
  of pieces is allowed, but a second King of the same colour *moves* the first
  so there is always at most one per side. **Clear Board** and **Standard**
  (the normal starting position) ask before replacing a non-empty board.
- **Validation** — shown live and again on **Save**; offending squares turn
  red and every problem is listed. A board must have exactly one White and one
  Black King, no pawns on the first/last rank, Black not in check (White moves
  first, so kings can't touch either), White not already mated or stalemated,
  and enough material to win. Names are required, at most 24 characters and
  unique.
- **Saved boards** — stored on the device (`shared_preferences`); each can be
  **played**, **edited** or **deleted**.
- **Playing** — **Local Multiplayer** (pass and play, with the usual time
  control menu; Restart returns to the custom position), **Private Online
  Multiplayer** (time control menu, then a Game ID to share) or
  **Wi-Fi / Hotspot Multiplayer** (no internet: **Host with this Board** opens
  a room on the local network; the friend uses **Join a Game** and the board
  is sent to them in the `welcome` message — `board` + `cname` — so nothing has
  to be saved on their device. The room list shows the board's name). The friend joins
  from Online Multiplayer → Private Game → Join with a Game ID; the board
  travels in the game document (`board_state`, plus `initial_board` and
  `custom_name`), so nothing has to be saved on their device. Captured-piece
  trays are measured against the custom starting position.

### Play vs Computer (offline)

The home screen has **Play vs Computer** and **Local Multiplayer** buttons (also reachable before Firebase is
configured), neither of which needs internet. **Play vs Computer**: Choose White or Black and a difficulty from
Level 1 (weakest) to Level 10 (full strength) — and play a local game that needs no account, server or
internet. The computer replies automatically while a "thinking" indicator
shows. Undo takes back your last move (and the computer's reply), Restart
replays with the same settings, and New game returns to the setup screen.
Checkmate, stalemate and the automatic draws (insufficient material, threefold
repetition, fifty-move rule) are detected.

The computer is **Stockfish 19**, the official build, run as a child process
on both Windows (`stockfish.exe`) and Android (the arm64 executable shipped as
`libstockfish.so`), so both platforms use the same engine version. It runs off
the UI thread, so the UI never freezes. Difficulty uses Stockfish's strength
limiter, so the weaker levels make human-looking mistakes rather than playing
shallow chess: Levels 1-2 are Skill Level 0 plus an occasional random move (30% / 12%),
Levels 3-9 are Elo-limited (1350 / 1500 / 1700 / 1900 / 2100 / 2400 / 2800 on
Stockfish's own scale, **not** FIDE or chess.com ratings), and Level 10 is
full strength for 2 seconds a move. The mapping lives in `StockfishProfile`
(`lib/ai/stockfish_engine.dart`).

Stockfish is given only a position (FEN with no en passant square, real castling
rights and the fifty-move counter), and every move it returns is re-checked
against ChessArena's own rules. It does not see the game's history, so the
engine layer steers it away from moves that would make a threefold repetition
unless it is clearly worse off. The built-in alpha-beta engine (`minimax_engine.dart`)
stays as the **automatic fallback**: it plays whenever Stockfish cannot start,
crashes or times out, and for custom boards Stockfish can't safely take (more
than 32 pieces, or no/extra kings).

- Only a standard starting position is supported in this mode (no custom boards
  yet), and there are no draw offers or rematch button — leave and host again.

**Swapping the engine:** everything outside `lib/ai/` talks to the
`ChessAiEngine` interface (`lib/ai/ai_engine.dart`). `AiService` uses
`StockfishEngine.shared` (created in `main.dart`) and falls back to the built-in
engine when it is null, e.g. in unit tests. The platform choice is in
`lib/ai/uci/default_transport.dart`; any UCI engine executable can be used by
pointing a `ProcessUciTransport` at it.

### Game Review (post-game analysis)

Every finished game — against the computer, pass-and-play, Wi-Fi/hotspot or
online — shows a **Game review** button under the result banner. It analyses
every move with Stockfish (or the built-in engine if Stockfish is unavailable)
and opens a review screen:

- **Move classes** with Chess.com-style badges beside every move (in the review
  and, afterwards, in the in-game move list): Brilliant `!!`, Great `!`, Best,
  Excellent, Good, Inaccuracy `?!`, Mistake `?`, Blunder `??` and Miss.
- **Accuracy** for White and Black (0–100 %), average centipawn loss, and a
  table counting each class per player.
- **Move-by-move evaluation:** eval bar and board that step through the game
  (buttons, tapping a move, tapping/dragging the graph, or ← → keys on desktop),
  an evaluation graph with the notable moves marked, and the engine's preferred
  move drawn as an arrow.
- **Missed opportunities:** every miss, mistake and blunder with what was
  missed ("Missed a forced mate in 2 — Qxh7+ was best"); tap one to jump to it.
- **Depth:** Quick (4), Standard (6, default) or Deep (8) plies. The search is
  bounded by depth and node count, never by the clock, so the same game gives
  the same review on every device. Positions are shared out between background
  isolates, so the UI stays smooth.

How a move is judged: the engine scores the position before the move (best
move), and the move that was actually played, **searched to the same depth**.
Scores become *win chances* (so +1.0 matters more in a level game than at
+9.0), and the drop in win chance — "expected points lost" — decides the class:

| Class | Rule (expected points lost unless noted) |
| --- | --- |
| Best / Excellent / Good | engine's best (or ≈0) / < 0.02 / < 0.05 |
| Inaccuracy / Mistake / Blunder | < 0.10 / < 0.20 / ≥ 0.20 |
| Great | essentially best **and** the runner-up is ≥ 0.15 worse (an only move); not a recapture, a free capture or a mating blow |
| Brilliant | best or within 0.02, gives up ≥ 150 cp of material after the obvious exchanges (a real sacrifice), still ≥ 45 % afterwards, and you were not already winning |
| Miss | lost ≥ 0.10 (or missed a forced mate) while the best move was clearly winning (≥ 70 %) and you are still roughly level or better; if the game is thrown away it is a Blunder instead |

Accuracy uses the published Lichess win-chance and accuracy formulas (the
volatility-weighted mean and harmonic mean of the move accuracies). Chess.com's
own CAPS system is proprietary, so percentages will not match theirs exactly.
All thresholds live in `lib/analysis/move_classifier.dart`.

Reviews use Stockfish with a fixed node budget per position (Quick 40k, Standard
150k, Deep 600k nodes; tune `AnalysisLevelStockfish` in
`lib/ai/stockfish_engine.dart`), one thread and a cleared hash, so the same game
gives the same review on every device. Positions are analysed one after another
(there is one engine), so Deep takes longer than before on a long game. If
Stockfish cannot run, the review silently uses the built-in engine on background
isolates as before. Limits: there is no opening-book class; Stockfish assumes en
passant exists deep in its search although ChessArena has none (a rare, small
inaccuracy); and a custom board with more than 32 pieces is reviewed by the
built-in engine.
Online games can only be reviewed while their move list is still available (it
is deleted when the players leave).

### Game History

The **history** button on the main menu (next to the sound and theme buttons)
lists every finished game saved on this device: opponent, mode (vs Computer,
Pass & play, Hotspot, Online), number of moves, date and result (Won / Lost /
Draw). From there you can:

- **Review** any game (opens the Game Review above; once reviewed, the
  accuracy of both players is shown on the card);
- **Delete** one game, or **Delete all** — both ask for confirmation.

Games are saved automatically the moment they end (checkmate, draw, clock,
resignation, or the opponent leaving), exactly once; if a finished game is
undone or resumed it is taken out of the history again. A Hotspot game that
ends because the connection dropped is not saved. History lives in
SharedPreferences (`game_history_v1`) and keeps the latest 100 games. Online
games are saved on this device when they finish, so they can be reviewed even
after the server deletes them.

## 1. Firebase project

1. Create a project at <https://console.firebase.google.com>.
2. **Build → Firestore Database → Create database** (production mode is fine).
3. **Firestore → Rules**: paste the contents of `firestore.rules` and publish.
   (Like the original app there is no sign-in, so the rules are open apart
   from basic validation — fine for friends/testing, tighten before wider use.
   Adding Firebase Anonymous Auth is the natural next step.)

No indexes are required.

## 2. Build setup

Requires **Flutter 3.29+** (Dart 3.7+, needed by `chessground`):

```bash
# macOS/Linux shell or Git Bash         # Windows PowerShell
./setup.sh                              ./setup.ps1
```

This runs `flutter create` for Android + Windows, adds the Android `INTERNET`
permission, raises `minSdk` to 23 (Firebase), names the app ChessArena and
generates launcher icons. Then connect Firebase:

```bash
dart pub global activate flutterfire_cli
flutterfire configure --platforms=android,windows
```

That generates the real `lib/firebase_options.dart` (the checked-in one is a
placeholder — until it's replaced the app shows a setup screen) and, for
Android, `google-services.json` and the Gradle plugin entries.

## 3. Run

```bash
flutter run -d windows
flutter run -d <android-device-id>
flutter test
```

Windows notes: enable **Developer Mode** (Settings → For developers) for plugin
symlinks, install Visual Studio with the "Desktop development with C++"
workload, and expect the **first Windows build to be slow** (it downloads the
Firebase C++ SDK). Keep the project path short.

Release builds: `flutter build windows` / `flutter build apk --release`.

## Timed games

Every game mode can be played **untimed** (classical, the default) or with a
clock. Pick a time control when creating an online game or starting a local
two-player game:

| Category | Presets            |
|----------|--------------------|
| Bullet   | 1+0, 2+1           |
| Blitz    | 3+0, 5+0           |
| Rapid    | 10+0, 15+10        |
| Custom   | 1–180 min, 0–60 s increment |

"5+3" means 5 minutes each plus 3 seconds added after every move you complete
(Fischer increment). The side to move's clock counts down, the clocks swap the
moment a legal move is made, and a player who reaches zero loses on time. If
the opponent could never checkmate (bare king, or king + one minor piece) the
game is a draw instead, as in FIDE rules.

**Online sync.** Firestore stores each side's time *as of the last move*.
Every client anchors a local monotonic clock to those values when a move
arrives, so the countdown costs no writes. The mover reports their own
remaining time (increment included) together with the move, in the same
transaction. Either player's client may claim a flag fall; `flagTimeout` is a
transaction guarded on the game being active, the flagged side being on move
and the move counter (`ply`) matching, so exactly one claim wins and a move
that lands first beats a late claim. Clocks start when the opponent joins.
Network latency (typically tens of ms per move) is not compensated for.

**Interruptions.**
- *Online:* clocks can't be paused (that would be unfair to the opponent).
  Backgrounding the app doesn't stop them; on return the app re-checks the
  flag. If a claim fails because you're offline it retries every few seconds.
  Quitting still forfeits as before.
- *Local pass-and-play:* there's a Pause/Resume button, clocks stop while a
  confirm dialog (Leave/Restart) is open, and they stop automatically when the
  app is sent to the background or minimised — staying paused until someone
  taps Resume. Undo restores the clocks to just before the undone move (time
  already spent thinking is not refunded) and reopens a game that ended on time.

Vs-Computer games remain untimed.

> After pulling this change, redeploy the rules:
> `firebase deploy --only firestore:rules`

## Data model

```
games/{gameId}
  white_player_name, black_player_name, current_turn,
  board_state  (64 strings, a8 first: '' empty, 'wP' 'bK' ...),
  game_status  (waiting|active|checkmate|stalemate|draw|resigned|timeout),
  winner, quit_by, created_at, updated_at,
  time_initial_ms, time_increment_ms   (both null = untimed classical game),
  white_time_ms, black_time_ms         (time left as of the last move),
  ply, turn_started_at, end_reason
games/{gameId}/moves/{moveId}
  player_name, from_square, to_square, piece, captured_piece,
  is_check, is_checkmate, created_at
```

`board_state` is a flat list because Firestore forbids nested arrays. This data
is **not** compatible with the old Supabase/Next.js client.

## Layout

```
lib/
  chess/      rules engine (pure Dart): models, move validation, notation,
              time controls, chess clock, timeout rules
  ai/         computer opponent: engine interface, Stockfish engine + UCI layer (uci/),
              built-in minimax fallback, service
              (also `analyzePosition`, the single-position search the game
              review uses)
  analysis/   game review (pure Dart): move classes, win-chance/accuracy maths,
              classifier, SAN, background analysis job, result cache
  offline/    local game rules (draws, undo), vs-Computer + two-player controllers
  lan/        Wi-Fi / hotspot play (pure Dart, dart:io only): wire protocol, TCP
              connection with heartbeat, UDP room discovery, host/guest session
  services/   Firestore repository, local name store, data models, saved game
              history
  screens/    name entry, lobby, game
  widgets/    board, pieces, player bars, status card, move history
  theme/      colors + Material 3 theme
firestore.rules, firebase.json
```


## Stockfish build notes

Stockfish is not compiled by the build. Download the official binaries once
(about 80 MB each; run from the project folder), then build as usual:

```powershell
powershell -ExecutionPolicy Bypass -File tool\get_stockfish.ps1             # Windows + Android
powershell -ExecutionPolicy Bypass -File tool\get_stockfish.ps1 -Target android
flutter run
```

* **Windows:** installs `windows/stockfish/stockfish.exe`; the CMake install
  step copies it next to `chess_arena.exe`. The `CHESSARENA_STOCKFISH`
  environment variable (a full path) also works. `windows/CMakeLists.txt` prints
  a warning at build time if the exe is missing.
* **Android:** installs `android/app/src/main/jniLibs/arm64-v8a/libstockfish.so`
  (the executable under a library name: Android lets an app run files from its
  native-library folder). `android/app/build.gradle.kts` extracts it at install
  time (`useLegacyPackaging`) and keeps it unstripped. The APK grows by about
  100 MB. Only 64-bit ARM phones get Stockfish; emulators and 32-bit phones use
  the built-in engine.
* If a binary is missing or will not start, the app still works with the
  built-in engine (the engine name in the game screen then says Stockfish is
  unavailable).
* No Flutter Stockfish plugin is used: `flutter_stockfish_plugin` does not
  compile with Visual Studio and `stockfish_flutter_plus` does not build with
  current Android Gradle tooling.
* Android caveat: the official Android binary is statically linked with 4 KB
  segment alignment, so it is not 16 KB-page aligned. That is fine on normal
  phones but would trip Google Play's 16 KB check for apps targeting Android 15+;
  revisit before publishing to Play.
* Stockfish is GPLv3, which applies to your app when you distribute it; keep
  the licence text the script saves next to the binaries.
