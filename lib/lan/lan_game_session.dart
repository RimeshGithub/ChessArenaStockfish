import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../chess/board_validation.dart' show validateBoard;
import '../chess/chess_clock.dart';
import '../chess/models.dart';
import '../chess/time_control.dart';
import '../chess/timeout_rules.dart';
import '../offline/offline_game.dart';
import 'lan_connection.dart';
import 'lan_discovery.dart';
import 'lan_protocol.dart';

enum LanRole { host, guest }

/// Where a session is in its life.
enum LanPhase {
  /// Opening the host's socket / connecting to the host.
  starting,

  /// Host only: the room is open and announced, nobody has joined yet.
  waiting,

  /// Two players are connected. The game may be finished — see
  /// [LanGameSession.isOver].
  playing,

  /// The connection dropped mid-game. Both sides hold the game for
  /// [LanTimings.reconnectWindow] while the guest keeps trying to rejoin.
  reconnecting,

  /// It didn't work out (couldn't connect, the other side left before a move
  /// was made…). [LanGameSession.errorText] says why.
  failed,
}

/// How a game ended other than by the rules of chess.
enum LanEnd {
  /// Someone resigned.
  resigned,

  /// The opponent left on purpose, or never came back after a dropout.
  opponentLeft,

  /// We lost the connection and couldn't restore it (or the two devices fell
  /// out of sync and couldn't be repaired).
  connectionLost,
}

/// Every timer in the session, so tests can run it in milliseconds.
class LanTimings {
  const LanTimings({
    this.heartbeat = kLanHeartbeatInterval,
    this.peerTimeout = kLanPeerTimeout,
    this.reconnectWindow = kLanReconnectWindow,
    this.retryInterval = const Duration(milliseconds: 1500),
    this.handshakeTimeout = const Duration(seconds: 5),
    this.connectTimeout = const Duration(seconds: 5),
  });

  final Duration heartbeat;
  final Duration peerTimeout;
  final Duration reconnectWindow;
  final Duration retryInterval;
  final Duration handshakeTimeout;
  final Duration connectTimeout;
}

/// One two-player game played over Wi-Fi or a hotspot — no internet, no
/// server.
///
/// **The host is the referee.** It owns the clocks, checks every move the
/// guest sends and announces when time runs out. The guest plays its own
/// move on screen straight away (so the board feels instant) and the host
/// confirms it; if the host ever disagrees it sends the whole game and the
/// guest adopts it. Both devices run the same rules engine ([OfflineGame]),
/// so checkmate, stalemate and the draw rules need no messages at all.
///
/// Drop-outs: a connection that goes quiet is detected by the heartbeat. The
/// game then freezes (clocks paused) for [LanTimings.reconnectWindow] while
/// the guest keeps retrying with a secret token; if it gets back in, the host
/// resends the whole game and play continues. If not, the host wins by
/// forfeit.
class LanGameSession extends ChangeNotifier {
  LanGameSession.host({
    required String name,
    this.timeControl,
    this.colorChoice = LanColorChoice.random,
    this.customBoard,
    this.customBoardName,
    this.countdownSeconds = 3,
    this.timings = const LanTimings(),
    this.gamePort = kLanGamePort,
    this.discoveryPort = kLanDiscoveryPort,
    this.beaconTargets,
    Random? random,
    int Function()? nowMs,
  })  : role = LanRole.host,
        myName = cleanLanName(name),
        hostAddress = null,
        hostPort = null,
        _random = random ?? Random.secure(),
        _nowMs = nowMs;

  LanGameSession.join({
    required String name,
    required String address,
    required int port,
    this.countdownSeconds = 3,
    this.timings = const LanTimings(),
    Random? random,
    int Function()? nowMs,
  })  : role = LanRole.guest,
        myName = cleanLanName(name),
        hostAddress = address,
        hostPort = port,
        colorChoice = LanColorChoice.random,
        gamePort = 0,
        discoveryPort = kLanDiscoveryPort,
        beaconTargets = null,
        _random = random ?? Random.secure(),
        _nowMs = nowMs;

  final LanRole role;
  final String myName;
  final LanTimings timings;
  final int countdownSeconds;

  // Host only.
  final LanColorChoice colorChoice;
  final int gamePort;
  final int discoveryPort;
  final List<InternetAddress>? beaconTargets;

  // Guest only.
  final String? hostAddress;
  final int? hostPort;

  /// The host chooses it; the guest learns it from the host.
  TimeControl? timeControl;

  /// Custom Board Mode: the position the game starts from (null = the normal
  /// start). The host chooses it; the guest learns it from the host.
  Board? customBoard;
  String? customBoardName;

  final Random _random;
  final int Function()? _nowMs;
  final Stopwatch _sw = Stopwatch()..start();
  int _now() => (_nowMs ?? () => _sw.elapsedMilliseconds)();

  // ------------------------------------------------------------------ state

  LanPhase _phase = LanPhase.starting;
  String? _errorText;
  String? _opponentName;
  PieceColor? _myColor;

  OfflineGame _game = OfflineGame();
  ChessClock? _clock;
  int? _countdownEndsAt;

  PieceColor? _flagged;
  bool _timeoutIsDraw = false;
  LanEnd? _manualEnd;
  PieceColor? _resigner;

  int? _graceEndsAt;
  bool _disposed = false;

  LanConnection? _conn;
  String? _token;

  // Host only.
  ServerSocket? _server;
  LanBeacon? _beacon;
  late final String _roomId = _randomHex(8);
  final Set<LanConnection> _pending = {};
  Timer? _graceTimer;

  // Guest only.
  Timer? _retryTimer;
  Timer? _handshakeTimer;
  bool _connecting = false;
  bool _resyncRequested = false;

  // ---------------------------------------------------------------- getters

  LanPhase get phase => _phase;

  /// Why [phase] is [LanPhase.failed].
  String? get errorText => _errorText;

  OfflineGame get game => _game;
  ChessClock? get clock => _clock;
  bool get isTimed => timeControl != null;

  String get opponentLabel => _opponentName ?? 'Opponent';
  String? get opponentName => _opponentName;

  /// Our side; null until an opponent has joined.
  PieceColor? get myColor => _myColor;

  PieceColor get turn => _game.turn;

  /// TCP port the host is listening on (host only, once started).
  int? get port => _server?.port;

  /// Random id of this room, as announced in the beacon.
  String get roomId => _roomId;

  /// False while the other device is unreachable.
  bool get opponentConnected => _conn != null && !_conn!.isClosed;

  bool get isCountingDown => _countdownEndsAt != null;

  int get countdownLeft {
    final end = _countdownEndsAt;
    if (end == null) return 0;
    final ms = end - _now();
    return ms <= 0 ? 0 : (ms + 999) ~/ 1000;
  }

  /// Seconds left to get the connection back (0 when not reconnecting).
  int get reconnectSecondsLeft {
    final end = _graceEndsAt;
    if (end == null) return 0;
    final ms = end - _now();
    return ms <= 0 ? 0 : (ms + 999) ~/ 1000;
  }

  bool get isOver => _game.isOver || _flagged != null || _manualEnd != null;

  /// The non-chess reason the game ended (resignation, clock, a player
  /// leaving); null if it is still going or ended by the rules.
  LanEnd? get manualEnd => _manualEnd;

  /// Who resigned, when [manualEnd] is [LanEnd.resigned].
  PieceColor? get resigner => _resigner;

  /// Who ran out of time, if anyone.
  PieceColor? get timedOut => _flagged;
  bool get timeoutIsDraw => _timeoutIsDraw;

  /// The winner, or null for a draw / a game still in progress / a lost
  /// connection (nobody to blame).
  PieceColor? get winner {
    if (_flagged != null) return _timeoutIsDraw ? null : _flagged!.opposite;
    switch (_manualEnd) {
      case LanEnd.resigned:
        return _resigner?.opposite;
      case LanEnd.opponentLeft:
        return _myColor;
      case LanEnd.connectionLost:
        return null;
      case null:
        return _game.winner;
    }
  }

  /// True when we may make a move right now.
  bool get canMove =>
      _phase == LanPhase.playing &&
      opponentConnected &&
      !isOver &&
      !isCountingDown &&
      _myColor != null &&
      _game.turn == _myColor;

  // ------------------------------------------------------------------ start

  /// Host: opens the room. Guest: connects to the host.
  Future<void> start() => role == LanRole.host ? _startHost() : _startGuest();

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _fail(String message) {
    if (_disposed) return;
    _errorText = message;
    _phase = LanPhase.failed;
    _cancelTimers();
    _clock?.pause();
    _beacon?.stop();
    _beacon = null;
    final c = _conn;
    _conn = null;
    if (c != null) unawaited(c.close());
    _notify();
  }

  // ============================================================ host side

  Future<void> _startHost() async {
    try {
      try {
        _server = await ServerSocket.bind(InternetAddress.anyIPv4, gamePort);
      } catch (_) {
        // Port taken (another copy of the app?) — any free port will do, the
        // beacon says which one.
        _server = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
      }
    } catch (e) {
      _fail('Could not open a game on this device: $e');
      return;
    }
    _server!.listen(_onSocket, onError: (Object _) {}, cancelOnError: false);
    await _startBeacon();
    if (_disposed) return;
    _phase = LanPhase.waiting;
    _notify();
  }

  Future<void> _startBeacon() async {
    final server = _server;
    if (server == null || _disposed) return;
    _beacon?.stop();
    final beacon = LanBeacon(
      roomId: _roomId,
      hostName: myName,
      port: server.port,
      hostColor: colorChoice,
      timeControl: timeControl,
      boardName: customBoard == null ? null : customBoardName,
      discoveryPort: discoveryPort,
      targets: beaconTargets,
    );
    _beacon = beacon;
    // If this fails the room can still be joined by typing the IP address.
    await beacon.start();
  }

  void _onSocket(Socket socket) {
    if (_disposed || _pending.length >= 8) {
      socket.destroy();
      return;
    }
    final conn = LanConnection(
      socket,
      heartbeat: timings.heartbeat,
      timeout: timings.peerTimeout,
    );
    _pending.add(conn);
    conn.onMessage = (m) => _onHandshake(conn, m);
    conn.onClosed = (_) {
      _pending.remove(conn);
      _onConnectionClosed(conn);
    };
    // A socket that never says hello is dropped.
    Timer(timings.handshakeTimeout, () {
      if (_pending.contains(conn)) unawaited(conn.close());
    });
  }

  void _onHandshake(LanConnection conn, Map<String, dynamic> m) {
    if (m['t'] != LanType.hello) {
      unawaited(conn.close());
      return;
    }
    if (m['v'] != kLanProtocolVersion) {
      _refuse(conn, LanReject.version);
      return;
    }
    final name = cleanLanName('${m['name']}', fallback: 'Guest');
    final token = m['token'];

    if (_phase == LanPhase.waiting && _conn == null) {
      _acceptNewGuest(conn, name);
    } else if (_phase == LanPhase.reconnecting &&
        token is String &&
        token == _token) {
      _resumeGuest(conn);
    } else {
      _refuse(conn, LanReject.full);
    }
  }

  void _refuse(LanConnection conn, String reason) {
    _pending.remove(conn);
    conn.send(LanMsg.reject(reason));
    unawaited(conn.close());
  }

  void _adopt(LanConnection conn) {
    _pending.remove(conn);
    _conn = conn;
    conn.onMessage = _onGameMessage;
    conn.onClosed = (_) => _onConnectionClosed(conn);
  }

  void _acceptNewGuest(LanConnection conn, String name) {
    _adopt(conn);
    _opponentName = name;
    _token = _randomHex(16);
    _beacon?.stop(); // the room is taken: stop announcing it
    _beacon = null;

    _myColor = switch (colorChoice) {
      LanColorChoice.white => PieceColor.white,
      LanColorChoice.black => PieceColor.black,
      LanColorChoice.random =>
        _random.nextBool() ? PieceColor.white : PieceColor.black,
    };
    _resetGame();
    _startCountdown();
    _phase = LanPhase.playing;
    conn.send(LanMsg.welcome(
      hostName: myName,
      token: _token!,
      guestColor: _myColor!.opposite,
      timeControl: timeControl,
      resumed: false,
      moves: const [],
      clock: _lanClock(),
      board: customBoard,
      boardName: customBoardName,
    ));
    _notify();
  }

  void _resumeGuest(LanConnection conn) {
    _adopt(conn);
    _graceTimer?.cancel();
    _graceEndsAt = null;
    _phase = LanPhase.playing;
    // Restart our clock *before* describing it to the guest, or the guest
    // would be told the clocks are stopped.
    if (!isOver && !isCountingDown) _clock?.start();
    conn.send(LanMsg.welcome(
      hostName: myName,
      token: _token!,
      guestColor: _myColor!.opposite,
      timeControl: timeControl,
      resumed: true,
      moves: _wireMoves(),
      clock: _lanClock(),
      board: customBoard,
      boardName: customBoardName,
    ));
    _notify();
  }

  /// Back to an open room: whoever was here left before a move was made.
  void _returnToWaiting() {
    final old = _conn;
    _conn = null;
    if (old != null) unawaited(old.close());
    _graceTimer?.cancel();
    _graceEndsAt = null;
    _opponentName = null;
    _myColor = null;
    _token = null;
    _countdownEndsAt = null;
    _resetGame();
    _phase = LanPhase.waiting;
    unawaited(_startBeacon());
    _notify();
  }

  void _graceExpired() {
    if (_phase != LanPhase.reconnecting) return;
    _graceEndsAt = null;
    if (_game.moves.isEmpty) {
      _returnToWaiting();
      return;
    }
    _manualEnd = LanEnd.opponentLeft;
    _clock?.pause();
    _phase = LanPhase.playing;
    _notify();
  }

  // The messages a host handles once a guest is in.
  void _onGameMessage(Map<String, dynamic> m) {
    if (role == LanRole.host) {
      _hostHandles(m);
    } else {
      _guestHandles(m);
    }
  }

  void _hostHandles(Map<String, dynamic> m) {
    switch (m['t']) {
      case LanType.move:
        _hostOnGuestMove(m);
      case LanType.resign:
        _onOpponentResigned();
      case LanType.bye:
        _onOpponentLeft();
      case LanType.resync:
        _sendState();
    }
  }

  void _hostOnGuestMove(Map<String, dynamic> m) {
    // The guest's countdown ends a few ms after ours; make sure ours is
    // settled before judging its first move.
    tickCountdown();
    final move = LanMove.tryParse(m);
    final ply = m['ply'];
    final guestColor = _myColor?.opposite;
    if (move == null ||
        ply is! int ||
        _phase != LanPhase.playing ||
        isOver ||
        isCountingDown ||
        _game.turn != guestColor ||
        ply != _game.moves.length) {
      _sendState();
      return;
    }
    if (_clock?.flagged != null) {
      // The guest's time was already up: that, not the move, is the result.
      checkTimeout();
      return;
    }
    if (!_playMove(move)) {
      _sendState();
      return;
    }
    _conn?.send(LanMsg.ack(ply, clock: _lanClock()));
    _notify();
  }

  void _sendState() {
    if (role != LanRole.host) return;
    _conn?.send(LanMsg.state(_wireMoves(), clock: _lanClock()));
  }

  // =========================================================== guest side

  Future<void> _startGuest() async {
    final ok = await _connectAndHello(rejoining: false);
    if (!ok && _phase == LanPhase.starting) {
      _fail('Could not reach ${hostAddress ?? 'the host'}. Make sure you are '
          'on the same Wi-Fi or hotspot, and that the game is still open.');
    }
  }

  /// Connects and sends hello; the host's answer arrives in [_onHandshakeReply].
  Future<bool> _connectAndHello({required bool rejoining}) async {
    if (_connecting || _disposed) return false;
    _connecting = true;
    final LanConnection conn;
    try {
      conn = await LanConnection.connect(
        hostAddress!,
        hostPort!,
        timeout: timings.connectTimeout,
        heartbeat: timings.heartbeat,
        peerTimeout: timings.peerTimeout,
      );
    } catch (_) {
      _connecting = false;
      return false;
    }
    _connecting = false;
    if (_disposed || (_phase == LanPhase.failed)) {
      unawaited(conn.close());
      return false;
    }
    conn.onMessage = (m) => _onHandshakeReply(conn, m, rejoining);
    conn.onClosed = (_) => _onConnectionClosed(conn);
    _conn = conn;
    conn.send(LanMsg.hello(name: myName, token: rejoining ? _token : null));
    _handshakeTimer?.cancel();
    _handshakeTimer = Timer(timings.handshakeTimeout, () {
      // Connected, but the host never answered.
      if (identical(_conn, conn) && !_welcomed) unawaited(conn.close());
    });
    return true;
  }

  bool _welcomed = false;

  void _onHandshakeReply(
      LanConnection conn, Map<String, dynamic> m, bool rejoining) {
    switch (m['t']) {
      case LanType.reject:
        _conn = null;
        unawaited(conn.close());
        final reason = m['reason'];
        if (rejoining) {
          _giveUpReconnecting();
        } else {
          _fail(reason == LanReject.version
              ? 'That device runs a different version of ChessArena. Update '
                  'both devices to the same version.'
              : 'That game is already in progress.');
        }
      case LanType.welcome:
        _onWelcome(conn, m);
    }
  }

  void _onWelcome(LanConnection conn, Map<String, dynamic> m) {
    final moves = LanMove.tryParseList(m['moves']);
    final token = m['token'];
    // A custom board must arrive intact, or the two games would differ.
    final hasBoard = m.containsKey('board');
    final board = hasBoard ? tryParseLanBoard(m['board']) : null;
    if (moves == null || token is! String || (hasBoard && (board == null || validateBoard(board).isNotEmpty))) {
      _conn = null;
      unawaited(conn.close());
      _fail('The host sent data this version cannot read.');
      return;
    }
    _handshakeTimer?.cancel();
    _welcomed = true;
    _token = token;
    conn.onMessage = _onGameMessage;
    final resumed = m['resumed'] == true;

    if (!resumed) {
      final tc = m['tc'];
      timeControl = tc is Map<String, dynamic> ? TimeControl.fromMap(tc) : null;
      customBoard = board;
      customBoardName = board == null
          ? null
          : cleanLanName('${m['cname']}', fallback: 'Custom board');
      _myColor = PieceColor.parse('${m['you']}');
      _opponentName = cleanLanName('${m['host']}', fallback: 'Host');
      _resetGame();
      _startCountdown();
    } else {
      _retryTimer?.cancel();
      _graceEndsAt = null;
      if (!_rebuildGame(moves)) {
        _manualEnd = LanEnd.connectionLost;
        _errorText = 'The two devices disagree about the game.';
      }
      _countdownEndsAt = null;
      _applyClock(LanClock.tryParse(m['clock']));
    }
    _phase = LanPhase.playing;
    _notify();
  }

  void _guestHandles(Map<String, dynamic> m) {
    switch (m['t']) {
      case LanType.move:
        _guestOnHostMove(m);
      case LanType.ack:
        _applyClock(LanClock.tryParse(m['clock']));
        _notify();
      case LanType.clock:
        _applyClock(LanClock.tryParse(m['clock']));
        _notify();
      case LanType.state:
        _guestOnState(m);
      case LanType.timeout:
        _guestOnTimeout(m);
      case LanType.resign:
        _onOpponentResigned();
      case LanType.bye:
        _onOpponentLeft();
    }
  }

  void _guestOnHostMove(Map<String, dynamic> m) {
    final move = LanMove.tryParse(m);
    final ply = m['ply'];
    if (move == null || ply is! int) {
      _requestResync();
      return;
    }
    if (ply < _game.moves.length) {
      // Already have it.
      _applyClock(LanClock.tryParse(m['clock']));
      return;
    }
    if (ply > _game.moves.length || isOver) {
      _requestResync();
      return;
    }
    if (!_applyRemoteMove(move, LanClock.tryParse(m['clock']))) {
      _requestResync();
      return;
    }
    _notify();
  }

  void _requestResync() {
    if (_resyncRequested) return;
    _resyncRequested = true;
    _conn?.send(LanMsg.resync());
  }

  void _guestOnState(Map<String, dynamic> m) {
    _resyncRequested = false;
    final moves = LanMove.tryParseList(m['moves']);
    if (moves == null || !_rebuildGame(moves)) {
      _manualEnd = LanEnd.connectionLost;
      _errorText = 'The two devices disagree about the game.';
      _clock?.pause();
      _notify();
      return;
    }
    _applyClock(LanClock.tryParse(m['clock']));
    _notify();
  }

  void _guestOnTimeout(Map<String, dynamic> m) {
    final flagged = PieceColor.parse('${m['flagged']}');
    final ply = m['ply'];
    // A move we made in the last instant, which the host didn't accept.
    if (ply is int) {
      while (_game.moves.length > ply && _game.undoPly()) {}
    }
    _flagged = flagged;
    _timeoutIsDraw = m['draw'] == true;
    _clock?.pause();
    _notify();
  }

  /// The guest's reconnect loop: try again every [LanTimings.retryInterval]
  /// until the window runs out.
  void _beginRetrying() {
    _retryTimer?.cancel();
    unawaited(_retryOnce());
    _retryTimer = Timer.periodic(timings.retryInterval, (_) => _retryOnce());
  }

  Future<void> _retryOnce() async {
    if (_phase != LanPhase.reconnecting || _disposed) return;
    if (reconnectSecondsLeft <= 0) {
      _giveUpReconnecting();
      return;
    }
    if (_conn != null && !_conn!.isClosed) return; // an attempt is in flight
    _welcomed = false;
    await _connectAndHello(rejoining: true);
  }

  void _giveUpReconnecting() {
    if (_phase != LanPhase.reconnecting) return;
    _retryTimer?.cancel();
    _graceEndsAt = null;
    _manualEnd = LanEnd.connectionLost;
    _errorText = 'Lost connection to $opponentLabel.';
    _phase = LanPhase.playing;
    _notify();
  }

  // ======================================================== shared logic

  /// A fresh game from the normal start, or from the custom board.
  OfflineGame _newGame() {
    final b = customBoard;
    return b == null
        ? OfflineGame()
        : OfflineGame.fromPosition(b, PieceColor.white);
  }

  void _resetGame() {
    _game = _newGame();
    _flagged = null;
    _timeoutIsDraw = false;
    _manualEnd = null;
    _resigner = null;
    _resyncRequested = false;
    final tc = timeControl;
    _clock = tc == null ? null : ChessClock(tc, nowMs: _nowMs);
  }

  void _startCountdown() {
    if (countdownSeconds > 0) {
      _countdownEndsAt = _now() + countdownSeconds * 1000;
    } else {
      _countdownEndsAt = null;
      _clock?.start();
    }
  }

  /// Ends the pre-game countdown once it is up and starts the clocks. Call it
  /// regularly (the screen does). Returns true if the game just began.
  bool tickCountdown() {
    final end = _countdownEndsAt;
    if (end == null || _now() < end) return false;
    _countdownEndsAt = null;
    _clock?.start();
    if (role == LanRole.host && _clock != null) {
      final c = _lanClock();
      if (c != null) _conn?.send(LanMsg.clockMsg(c));
    }
    _notify();
    return true;
  }

  /// Ends the game if a clock has run out. Only the host decides this (it is
  /// the referee); on a guest it does nothing and the host's announcement
  /// arrives a moment later. Returns true if the game just ended.
  bool checkTimeout() {
    if (role != LanRole.host) return false;
    final clock = _clock;
    if (clock == null || isOver || _phase != LanPhase.playing) return false;
    final flagged = clock.flagged;
    if (flagged == null) return false;
    clock.pause();
    _flagged = flagged;
    _timeoutIsDraw = timeoutWinner(_game.board, flagged) == null;
    _conn?.send(LanMsg.timeout(
      flagged: flagged,
      draw: _timeoutIsDraw,
      ply: _game.moves.length,
    ));
    _notify();
    return true;
  }

  /// Plays a move on this device's copy of the game, with the clock. False
  /// (and nothing changed) if it was illegal or the mover's time was up.
  bool _playMove(LanMove m) {
    final clock = _clock;
    if (clock != null && clock.flagged != null) return false;
    if (!_game.tryMove(m.from, m.to, promotion: m.promotion ?? PieceType.queen)) {
      return false;
    }
    if (clock != null) {
      if (!clock.completeMove()) {
        _game.undoPly();
        return false;
      }
      if (_game.isOver) clock.pause();
    }
    return true;
  }

  /// Applies a move the other device made. Its clock reading, when given,
  /// is the truth.
  bool _applyRemoteMove(LanMove m, LanClock? clock) {
    if (!_game.tryMove(m.from, m.to, promotion: m.promotion ?? PieceType.queen)) {
      return false;
    }
    final own = _clock;
    if (own != null) {
      if (clock != null) {
        _applyClock(clock);
      } else {
        own.completeMove();
      }
      if (_game.isOver) own.pause();
    }
    return true;
  }

  /// Replaces our game with the one described by [moves]. False (leaving the
  /// current game alone) if they don't replay legally.
  bool _rebuildGame(List<LanMove> moves) {
    final g = _newGame();
    for (final m in moves) {
      if (!g.tryMove(m.from, m.to, promotion: m.promotion ?? PieceType.queen)) {
        return false;
      }
    }
    _game = g;
    return true;
  }

  List<LanMove> _wireMoves() => [
        for (final m in _game.moves) LanMove(m.from, m.to, m.promotion),
      ];

  LanClock? _lanClock() {
    final c = _clock;
    if (c == null) return null;
    return LanClock(
      whiteMs: c.remainingMs(PieceColor.white),
      blackMs: c.remainingMs(PieceColor.black),
      turn: c.turn,
      running: c.isRunning,
    );
  }

  void _applyClock(LanClock? c) {
    final own = _clock;
    if (c == null || own == null) return;
    own.sync(
      whiteMs: c.whiteMs,
      blackMs: c.blackMs,
      turn: c.turn,
      running: c.running && !_game.isOver && _manualEnd == null && _flagged == null,
    );
    // The host says the clocks are running, so its countdown is over.
    if (c.running && _countdownEndsAt != null) _countdownEndsAt = null;
  }

  // ----------------------------------------------------- the local player

  /// Plays a move for us. Returns false (nothing happens) if it isn't our
  /// turn, the game is over or paused for a dropout, or the move is illegal.
  bool move(Position from, Position to,
      {PieceType promotion = PieceType.queen}) {
    tickCountdown();
    if (!canMove) return false;
    if (role == LanRole.host && _clock?.flagged != null) {
      checkTimeout();
      return false;
    }
    final ply = _game.moves.length;
    if (!_playMove(LanMove(from, to, promotion))) return false;
    final played = _game.moves.last;
    final wire = LanMove(from, to, played.promotion);
    _conn?.send(LanMsg.move(
      ply,
      wire,
      clock: role == LanRole.host ? _lanClock() : null,
    ));
    _notify();
    return true;
  }

  /// Gives up the game. No-op unless two players are connected and playing.
  void resign() {
    if (_phase != LanPhase.playing || isOver || !opponentConnected) return;
    _conn?.send(LanMsg.resign());
    _manualEnd = LanEnd.resigned;
    _resigner = _myColor;
    _clock?.pause();
    _notify();
  }

  void _onOpponentResigned() {
    if (isOver) return;
    _manualEnd = LanEnd.resigned;
    _resigner = _myColor?.opposite;
    _clock?.pause();
    _notify();
  }

  /// The other player pressed "leave" (or closed the app cleanly).
  void _onOpponentLeft() {
    final conn = _conn;
    _conn = null;
    if (conn != null) unawaited(conn.close());
    if (isOver) {
      _notify();
      return;
    }
    if (_game.moves.isEmpty) {
      if (role == LanRole.host) {
        _returnToWaiting();
      } else {
        _fail('$opponentLabel left the game.');
      }
      return;
    }
    _graceTimer?.cancel();
    _retryTimer?.cancel();
    _graceEndsAt = null;
    _manualEnd = LanEnd.opponentLeft;
    _clock?.pause();
    _phase = LanPhase.playing;
    _notify();
  }

  // ------------------------------------------------------------ dropouts

  void _onConnectionClosed(LanConnection conn) {
    if (_disposed || !identical(conn, _conn)) return;
    _conn = null;

    // A guest whose socket closed before the host ever said welcome.
    if (role == LanRole.guest && !_welcomed && _phase == LanPhase.starting) {
      _fail('The host closed the connection.');
      return;
    }
    if (_phase != LanPhase.playing) {
      _notify();
      return;
    }
    if (isOver) {
      _notify(); // game already decided; just show they're gone
      return;
    }
    if (_game.moves.isEmpty) {
      // Nothing to protect yet.
      if (role == LanRole.host) {
        _returnToWaiting();
      } else {
        _fail('Lost connection to $opponentLabel.');
      }
      return;
    }

    // Mid-game: freeze everything and give the other side a chance to return.
    _phase = LanPhase.reconnecting;
    _clock?.pause();
    _graceEndsAt = _now() + timings.reconnectWindow.inMilliseconds;
    if (role == LanRole.host) {
      _graceTimer?.cancel();
      _graceTimer = Timer(timings.reconnectWindow, _graceExpired);
    } else {
      _beginRetrying();
    }
    _notify();
  }

  /// Test hook: closes the connection without saying goodbye, exactly as a
  /// network failure would look to the other device.
  @visibleForTesting
  Future<void> debugDropConnection() async => _conn?.close();

  // -------------------------------------------------------------- leaving

  /// Leaves on purpose: tells the other device, then closes everything.
  Future<void> leave() async {
    final conn = _conn;
    _conn = null;
    if (conn != null && !conn.isClosed) {
      conn.send(LanMsg.bye());
      await conn.close();
    }
    await _shutdown();
  }

  void _cancelTimers() {
    _graceTimer?.cancel();
    _retryTimer?.cancel();
    _handshakeTimer?.cancel();
  }

  Future<void> _shutdown() async {
    _cancelTimers();
    _beacon?.stop();
    _beacon = null;
    for (final c in List.of(_pending)) {
      unawaited(c.close());
    }
    _pending.clear();
    final server = _server;
    _server = null;
    try {
      await server?.close();
    } catch (_) {}
  }

  @override
  void dispose() {
    if (_disposed) return;
    final conn = _conn;
    _conn = null;
    if (conn != null && !conn.isClosed) {
      conn.send(LanMsg.bye());
      unawaited(conn.close());
    }
    unawaited(_shutdown());
    _disposed = true;
    super.dispose();
  }

  String _randomHex(int length) {
    const digits = '0123456789abcdef';
    return List.generate(length, (_) => digits[_random.nextInt(16)]).join();
  }
}
