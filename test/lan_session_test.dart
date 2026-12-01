import 'dart:async';
import 'dart:io';

import 'package:chess_arena/chess/dartchess_bridge.dart' show boardToFen;
import 'package:chess_arena/chess/models.dart';
import 'package:chess_arena/chess/notation.dart';
import 'package:chess_arena/chess/time_control.dart';
import 'package:chess_arena/lan/lan_connection.dart';
import 'package:chess_arena/lan/lan_discovery.dart';
import 'package:chess_arena/lan/lan_game_session.dart';
import 'package:chess_arena/lan/lan_protocol.dart';
import 'package:chess_arena/offline/offline_game.dart' show GameEnd;
import 'package:flutter_test/flutter_test.dart';

import 'lan_test_utils.dart';

Position sq(String s) => algebraicToPosition(s);

/// Short timers so drop-out handling runs in a fraction of a second.
const _fast = LanTimings(
  heartbeat: Duration(milliseconds: 100),
  peerTimeout: Duration(milliseconds: 700),
  reconnectWindow: Duration(milliseconds: 3000),
  retryInterval: Duration(milliseconds: 100),
  handshakeTimeout: Duration(seconds: 2),
  connectTimeout: Duration(seconds: 2),
);

final List<LanGameSession> _sessions = [];
final List<LanConnection> _conns = [];
final List<ServerSocket> _servers = [];
int _portOffset = 0;

LanGameSession hostSession({
  LanColorChoice color = LanColorChoice.white,
  TimeControl? tc,
  int countdown = 0,
  LanTimings timings = _fast,
  int Function()? nowMs,
}) {
  final s = LanGameSession.host(
    name: 'Alice',
    colorChoice: color,
    timeControl: tc,
    countdownSeconds: countdown,
    timings: timings,
    gamePort: 0,
    discoveryPort: testUdpPort(20 + _portOffset++),
    beaconTargets: [InternetAddress.loopbackIPv4],
    nowMs: nowMs,
  );
  _sessions.add(s);
  return s;
}

LanGameSession guestSession(LanGameSession host,
    {int countdown = 0, LanTimings timings = _fast, int Function()? nowMs}) {
  final s = LanGameSession.join(
    name: 'Bob',
    address: '127.0.0.1',
    port: host.port!,
    countdownSeconds: countdown,
    timings: timings,
    nowMs: nowMs,
  );
  _sessions.add(s);
  return s;
}

/// A started host and a joined guest, both in the playing phase.
Future<(LanGameSession, LanGameSession)> pair({
  LanColorChoice color = LanColorChoice.white,
  TimeControl? tc,
  int countdown = 0,
  int Function()? hostNow,
  int Function()? guestNow,
}) async {
  final host = hostSession(color: color, tc: tc, countdown: countdown, nowMs: hostNow);
  await host.start();
  final guest = guestSession(host, countdown: countdown, nowMs: guestNow);
  await guest.start();
  await waitUntil(
    () => host.phase == LanPhase.playing && guest.phase == LanPhase.playing,
    what: 'both players in the game',
  );
  return (host, guest);
}

/// Plays [moves] ("e2e4" or "a7b8n") alternately starting with whoever
/// [first] is; waits for the other side to catch up each time.
Future<void> play(LanGameSession host, LanGameSession guest, List<String> moves) async {
  for (final m in moves) {
    final mover = host.canMove ? host : guest;
    final other = identical(mover, host) ? guest : host;
    final promo = m.length > 4
        ? {'q': PieceType.queen, 'r': PieceType.rook, 'b': PieceType.bishop, 'n': PieceType.knight}[m[4]]!
        : PieceType.queen;
    final n = mover.game.moves.length;
    expect(mover.move(sq(m.substring(0, 2)), sq(m.substring(2, 4)), promotion: promo), isTrue,
        reason: 'move $m should be playable');
    await waitUntil(() => other.game.moves.length == n + 1, what: 'other side received $m');
  }
}

String fen(LanGameSession s) => boardToFen(s.game.board, s.game.turn);

/// A hand-made guest for protocol-level tests of the host.
Future<LanConnection> rawGuest(LanGameSession host, List<Map<String, dynamic>> inbox,
    {Duration heartbeat = const Duration(milliseconds: 100), void Function(String)? onClosed}) async {
  final c = await LanConnection.connect('127.0.0.1', host.port!,
      onMessage: inbox.add, onClosed: onClosed, heartbeat: heartbeat);
  _conns.add(c);
  return c;
}

void main() {
  tearDown(() async {
    for (final c in _conns) {
      await c.close();
    }
    _conns.clear();
    for (final s in _sessions) {
      s.dispose();
    }
    _sessions.clear();
    for (final s in _servers) {
      await s.close();
    }
    _servers.clear();
  });

  group('hosting and joining', () {
    test('a waiting host is announced on the network under its name', () async {
      final host = hostSession(tc: TimeControl.blitz5, color: LanColorChoice.black);
      await host.start();
      expect(host.phase, equals(LanPhase.waiting));
      expect(host.port, isNotNull);

      final scanner = LanRoomScanner(discoveryPort: host.discoveryPort);
      expect(await scanner.start(), isTrue);
      await waitUntil(() => scanner.current.isNotEmpty, what: 'room announced');
      final room = scanner.current.single;
      expect(room.hostName, equals('Alice'));
      expect(room.port, equals(host.port));
      expect(room.timeControl, equals(TimeControl.blitz5));
      expect(room.yourColor, equals(PieceColor.white));
      await scanner.dispose();
    });

    test('end to end: discover a room, join it from the list, play a move', () async {
      final host = hostSession(tc: TimeControl.rapid10, color: LanColorChoice.black);
      await host.start();

      // What the join screen does: listen, show the room, join what it found.
      final scanner = LanRoomScanner(discoveryPort: host.discoveryPort);
      await scanner.start();
      await waitUntil(() => scanner.current.isNotEmpty, what: 'room listed');
      final room = scanner.current.single;
      expect(room.hostName, equals('Alice'));
      await scanner.dispose();

      final guest = LanGameSession.join(
        name: 'Bob',
        address: room.address,
        port: room.port,
        countdownSeconds: 0,
        timings: _fast,
      );
      _sessions.add(guest);
      await guest.start();
      await waitUntil(
        () => host.phase == LanPhase.playing && guest.phase == LanPhase.playing,
        what: 'both in the game',
      );
      expect(guest.myColor, equals(PieceColor.white)); // host chose Black
      expect(guest.timeControl, equals(TimeControl.rapid10));
      expect(guest.move(sq('e2'), sq('e4')), isTrue);
      await waitUntil(() => host.game.moves.length == 1, what: 'host saw the move');
      expect(host.canMove, isTrue);
    });

    test('joining starts the game with opposite colours and exchanged names', () async {
      final (host, guest) = await pair(color: LanColorChoice.white);
      expect(host.myColor, equals(PieceColor.white));
      expect(guest.myColor, equals(PieceColor.black));
      expect(host.opponentName, equals('Bob'));
      expect(guest.opponentName, equals('Alice'));
      expect(host.opponentConnected, isTrue);
      expect(guest.opponentConnected, isTrue);
    });

    test('a random colour choice still gives the two players opposite sides', () async {
      final (host, guest) = await pair(color: LanColorChoice.random);
      expect(host.myColor, isNotNull);
      expect(guest.myColor, equals(host.myColor!.opposite));
    });

    test('the room stops being announced once someone has joined', () async {
      final host = hostSession();
      await host.start();
      final scanner = LanRoomScanner(discoveryPort: host.discoveryPort, expiry: const Duration(milliseconds: 600));
      await scanner.start();
      await waitUntil(() => scanner.current.isNotEmpty, what: 'room announced');
      final guest = guestSession(host);
      await guest.start();
      await waitUntil(() => scanner.current.isEmpty,
          what: 'room gone from the list', timeout: const Duration(seconds: 4));
      await scanner.dispose();
    });

    test('the time control reaches the guest', () async {
      final (_, guest) = await pair(tc: TimeControl.rapid15);
      expect(guest.timeControl, equals(TimeControl.rapid15));
      expect(guest.clock, isNotNull);
      final untimed = await pair();
      expect(untimed.$2.timeControl, isNull);
      expect(untimed.$2.clock, isNull);
    });

    test('joining a host that is not there fails with a clear message', () async {
      final tmp = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = tmp.port;
      await tmp.close();
      final guest = LanGameSession.join(name: 'Bob', address: '127.0.0.1', port: port, timings: _fast);
      _sessions.add(guest);
      await guest.start();
      expect(guest.phase, equals(LanPhase.failed));
      expect(guest.errorText, contains('Could not reach'));
    });

    test('a third device is turned away while a game is running', () async {
      final (host, guest) = await pair();
      final inbox = <Map<String, dynamic>>[];
      final extra = await rawGuest(host, inbox);
      extra.send(LanMsg.hello(name: 'Carol'));
      await waitUntil(() => inbox.any((m) => m['t'] == LanType.reject), what: 'rejection');
      expect(inbox.firstWhere((m) => m['t'] == LanType.reject)['reason'], equals(LanReject.full));
      // The game itself is untouched.
      expect(host.phase, equals(LanPhase.playing));
      expect(guest.opponentConnected, isTrue);
    });

    test('an app on a different protocol version is refused', () async {
      final host = hostSession();
      await host.start();
      final inbox = <Map<String, dynamic>>[];
      final c = await rawGuest(host, inbox);
      c.send({'t': LanType.hello, 'v': 999, 'name': 'Old'});
      await waitUntil(() => inbox.any((m) => m['t'] == LanType.reject), what: 'rejection');
      expect(inbox.first['reason'], equals(LanReject.version));
      expect(host.phase, equals(LanPhase.waiting)); // still open for others
    });

    test('a socket that never says hello is dropped and the room stays open', () async {
      final host = hostSession(timings: const LanTimings(
        heartbeat: Duration(milliseconds: 100),
        peerTimeout: Duration(milliseconds: 700),
        handshakeTimeout: Duration(milliseconds: 300),
      ));
      await host.start();
      final closed = <String>[];
      await rawGuest(host, [], onClosed: closed.add);
      await waitUntil(() => closed.isNotEmpty, what: 'host dropped the silent socket');
      expect(host.phase, equals(LanPhase.waiting));
    });
  });

  group('moves stay in sync', () {
    test('moves made on either device appear on the other, turn by turn', () async {
      final (host, guest) = await pair();
      expect(host.canMove, isTrue);
      expect(guest.canMove, isFalse);

      await play(host, guest, ['e2e4']);
      expect(host.canMove, isFalse);
      expect(guest.canMove, isTrue);
      expect(guest.turn, equals(PieceColor.black));

      await play(host, guest, ['e7e5', 'g1f3', 'b8c6']);
      expect(fen(host), equals(fen(guest)));
      expect(host.game.moves.length, equals(4));
      expect(positionToAlgebraic(guest.game.lastTo!), equals('c6'));
    });

    test('you cannot move out of turn, move illegally, or move the other side', () async {
      final (host, guest) = await pair();
      expect(guest.move(sq('e7'), sq('e5')), isFalse); // not Black's turn yet
      expect(host.move(sq('e2'), sq('e5')), isFalse); // illegal
      expect(host.move(sq('e7'), sq('e5')), isFalse); // opponent's piece
      expect(host.game.moves, isEmpty);
      expect(guest.game.moves, isEmpty);
    });

    test('a full game to checkmate ends identically on both devices', () async {
      final (host, guest) = await pair();
      await play(host, guest, ['e2e4', 'e7e5', 'f1c4', 'b8c6', 'd1h5', 'g8f6', 'h5f7']);
      for (final s in [host, guest]) {
        expect(s.isOver, isTrue);
        expect(s.game.end, equals(GameEnd.checkmate));
        expect(s.winner, equals(PieceColor.white));
        expect(s.manualEnd, isNull);
        expect(s.canMove, isFalse);
      }
      expect(fen(host), equals(fen(guest)));
    });

    test('a promotion keeps the chosen piece on both devices', () async {
      final (host, guest) = await pair();
      await play(host, guest, [
        'a2a4', 'b7b5', 'a4b5', 'a7a6', 'b5a6', 'c8b7', 'a6a7', 'e7e6',
        'a7b8n', // capture and promote to a knight
      ]);
      for (final s in [host, guest]) {
        final p = s.game.board[0][1]!; // b8
        expect(p.type, equals(PieceType.knight));
        expect(p.color, equals(PieceColor.white));
        expect(s.game.moves.last.promotion, equals(PieceType.knight));
      }
      expect(fen(host), equals(fen(guest)));
    });

    test('the listener is told about every change', () async {
      final (host, guest) = await pair();
      var hostNotified = 0;
      var guestNotified = 0;
      host.addListener(() => hostNotified++);
      guest.addListener(() => guestNotified++);
      await play(host, guest, ['e2e4']);
      expect(hostNotified, greaterThanOrEqualTo(1));
      expect(guestNotified, greaterThanOrEqualTo(1));
    });
  });

  group('the host is the referee', () {
    /// A guest we control by hand, already welcomed into a game where it
    /// plays White (so it is entitled to the first move).
    Future<(LanGameSession, LanConnection, List<Map<String, dynamic>>)> fakeWhiteGuest() async {
      final host = hostSession(color: LanColorChoice.black);
      await host.start();
      final inbox = <Map<String, dynamic>>[];
      final c = await rawGuest(host, inbox);
      c.send(LanMsg.hello(name: 'Bob'));
      await waitUntil(() => inbox.any((m) => m['t'] == LanType.welcome), what: 'welcome');
      expect(inbox.first['you'], equals('white'));
      expect(inbox.first['resumed'], isFalse);
      inbox.clear();
      return (host, c, inbox);
    }

    test('a valid move is applied and acknowledged', () async {
      final (host, c, inbox) = await fakeWhiteGuest();
      c.send(LanMsg.move(0, LanMove(sq('e2'), sq('e4'))));
      await waitUntil(() => inbox.any((m) => m['t'] == LanType.ack), what: 'ack');
      expect(host.game.moves.length, equals(1));
      expect(host.canMove, isTrue); // Black (the host) to move
    });

    test('an illegal move is refused and the guest is sent the real game', () async {
      final (host, c, inbox) = await fakeWhiteGuest();
      c.send(LanMsg.move(0, LanMove(sq('e2'), sq('e5'))));
      await waitUntil(() => inbox.any((m) => m['t'] == LanType.state), what: 'state');
      expect((inbox.firstWhere((m) => m['t'] == LanType.state)['moves'] as List), isEmpty);
      expect(host.game.moves, isEmpty);
    });

    test('a move with the wrong move number is refused', () async {
      final (host, c, inbox) = await fakeWhiteGuest();
      c.send(LanMsg.move(5, LanMove(sq('e2'), sq('e4'))));
      await waitUntil(() => inbox.any((m) => m['t'] == LanType.state), what: 'state');
      expect(host.game.moves, isEmpty);
    });

    test('a guest moving on the host\'s turn is refused', () async {
      final (host, c, inbox) = await fakeWhiteGuest();
      c.send(LanMsg.move(0, LanMove(sq('e2'), sq('e4'))));
      await waitUntil(() => inbox.any((m) => m['t'] == LanType.ack), what: 'ack');
      inbox.clear();
      // Now it's Black's (the host's) turn; the guest tries again.
      c.send(LanMsg.move(1, LanMove(sq('d2'), sq('d4'))));
      await waitUntil(() => inbox.any((m) => m['t'] == LanType.state), what: 'state');
      expect(host.game.moves.length, equals(1));
      final moves = inbox.firstWhere((m) => m['t'] == LanType.state)['moves'] as List;
      expect(moves.length, equals(1));
    });

    test('garbage instead of a move is answered with the real game', () async {
      final (host, c, inbox) = await fakeWhiteGuest();
      c.send({'t': LanType.move, 'ply': 'x', 'from': 'zz', 'to': '??'});
      await waitUntil(() => inbox.any((m) => m['t'] == LanType.state), what: 'state');
      expect(host.game.moves, isEmpty);
    });

    test('a guest can ask for the whole game at any time', () async {
      final (host, c, inbox) = await fakeWhiteGuest();
      c.send(LanMsg.resync());
      await waitUntil(() => inbox.any((m) => m['t'] == LanType.state), what: 'state');
      expect(host.game.moves, isEmpty);
    });

    test('a guest that gets out of step adopts the host\'s game', () async {
      final (host, guest) = await pair();
      await play(host, guest, ['e2e4', 'e7e5']);
      // Corrupt the guest's copy, then make the host play: the move number no
      // longer lines up, so the guest asks for the whole game.
      guest.game.undoPly();
      expect(guest.game.moves.length, equals(1));
      host.move(sq('g1'), sq('f3'));
      await waitUntil(() => fen(host) == fen(guest) && guest.game.moves.length == 3,
          what: 'guest repaired itself');
    });
  });

  group('clocks', () {
    test('both devices show the same clocks, set by the host', () async {
      var hostTime = 0;
      var guestTime = 0;
      final (host, guest) = await pair(
        tc: TimeControl.blitz5,
        hostNow: () => hostTime,
        guestNow: () => guestTime,
      );
      expect(host.clock!.isRunning, isTrue);
      hostTime = 4000;
      guestTime = 4010; // the guest's clock source runs slightly differently
      expect(host.move(sq('e2'), sq('e4')), isTrue);
      await waitUntil(() => guest.game.moves.length == 1, what: 'move delivered');
      // The host's reading wins: White used exactly 4.000 s.
      expect(guest.clock!.remainingMs(PieceColor.white), equals(300000 - 4000));
      expect(guest.clock!.turn, equals(PieceColor.black));
      expect(guest.clock!.isRunning, isTrue);

      hostTime = 10000;
      guestTime = 10010;
      expect(guest.move(sq('e7'), sq('e5')), isTrue);
      await waitUntil(() => host.game.moves.length == 2, what: 'reply delivered');
      // Black used 10.000 - 4.000 = 6.000 s according to the host.
      await waitUntil(() => guest.clock!.remainingMs(PieceColor.black) == 300000 - 6000,
          what: 'host\'s clock reading reached the guest');
      expect(host.clock!.remainingMs(PieceColor.black), equals(300000 - 6000));
    });

    test('when time runs out the host ends the game for both players', () async {
      var t = 0;
      final (host, guest) = await pair(tc: TimeControl.blitz3, hostNow: () => t, guestNow: () => t);
      await play(host, guest, ['e2e4']);
      t = 1000000; // far beyond Black's three minutes
      expect(host.checkTimeout(), isTrue);
      await waitUntil(() => guest.isOver, what: 'guest told about the timeout');
      for (final s in [host, guest]) {
        expect(s.timedOut, equals(PieceColor.black));
        expect(s.winner, equals(PieceColor.white));
        expect(s.canMove, isFalse);
      }
      // Only the host rules on the clock.
      expect(guest.checkTimeout(), isFalse);
    });

    test('a guest move made as time ran out is taken back', () async {
      var hostT = 0;
      var guestT = 0;
      final (host, guest) = await pair(tc: TimeControl.blitz3, hostNow: () => hostT, guestNow: () => guestT);
      await play(host, guest, ['e2e4']);
      // By the host's clock Black is out of time; the guest's own clock lags.
      hostT = 1000000;
      guestT = 1000;
      expect(guest.move(sq('e7'), sq('e5')), isTrue); // optimistic, looks fine locally
      expect(guest.game.moves.length, equals(2));
      await waitUntil(() => guest.isOver, what: 'timeout reached the guest');
      expect(guest.timedOut, equals(PieceColor.black));
      expect(guest.game.moves.length, equals(1), reason: 'the unaccepted move must be undone');
      expect(host.game.moves.length, equals(1));
      expect(host.timedOut, equals(PieceColor.black));
    });

    test('the countdown holds the first move back on both devices', () async {
      var t = 0;
      final (host, guest) = await pair(
        tc: TimeControl.blitz5, countdown: 3, hostNow: () => t, guestNow: () => t);
      expect(host.isCountingDown, isTrue);
      expect(guest.isCountingDown, isTrue);
      expect(host.clock!.isRunning, isFalse);
      expect(host.move(sq('e2'), sq('e4')), isFalse);
      t = 3000;
      expect(host.tickCountdown(), isTrue);
      expect(host.clock!.isRunning, isTrue);
      // The host tells the guest the clocks are running.
      await waitUntil(() => !guest.isCountingDown, what: 'guest countdown over');
      expect(guest.clock!.isRunning, isTrue);
      expect(host.move(sq('e2'), sq('e4')), isTrue);
    });
  });

  group('ending a game', () {
    test('resigning gives the win to the other player', () async {
      final (host, guest) = await pair();
      await play(host, guest, ['e2e4', 'e7e5']);
      guest.resign();
      expect(guest.isOver, isTrue);
      await waitUntil(() => host.isOver, what: 'host told about the resignation');
      expect(host.manualEnd, equals(LanEnd.resigned));
      expect(host.resigner, equals(PieceColor.black));
      expect(host.winner, equals(PieceColor.white));
      expect(guest.winner, equals(PieceColor.white));
      expect(host.canMove, isFalse);
    });

    test('the host can resign too', () async {
      final (host, guest) = await pair();
      await play(host, guest, ['e2e4']);
      host.resign();
      await waitUntil(() => guest.isOver, what: 'guest told');
      expect(guest.winner, equals(PieceColor.black));
      expect(host.winner, equals(PieceColor.black));
    });

    test('leaving mid-game counts as a forfeit, immediately', () async {
      final (host, guest) = await pair();
      await play(host, guest, ['e2e4', 'e7e5']);
      await guest.leave();
      await waitUntil(() => host.isOver, what: 'host noticed the guest leaving');
      expect(host.manualEnd, equals(LanEnd.opponentLeft));
      expect(host.winner, equals(PieceColor.white));
      expect(host.phase, equals(LanPhase.playing)); // not "reconnecting": it was on purpose
      expect(host.opponentConnected, isFalse);
    });

    test('the host leaving mid-game ends it for the guest too', () async {
      final (host, guest) = await pair();
      await play(host, guest, ['e2e4']);
      await host.leave();
      await waitUntil(() => guest.isOver, what: 'guest noticed');
      expect(guest.manualEnd, equals(LanEnd.opponentLeft));
      expect(guest.winner, equals(PieceColor.black));
    });

    test('a guest leaving before any move simply reopens the room', () async {
      final host = hostSession();
      await host.start();
      final guest = guestSession(host);
      await guest.start();
      await waitUntil(() => host.phase == LanPhase.playing, what: 'guest joined');
      await guest.leave();
      await waitUntil(() => host.phase == LanPhase.waiting, what: 'room reopened');
      expect(host.opponentName, isNull);
      expect(host.isOver, isFalse);

      // ...and someone else can take the seat.
      final scanner = LanRoomScanner(discoveryPort: host.discoveryPort);
      await scanner.start();
      await waitUntil(() => scanner.current.isNotEmpty, what: 'room announced again');
      final next = guestSession(host);
      await next.start();
      await waitUntil(() => host.phase == LanPhase.playing && next.phase == LanPhase.playing,
          what: 'second guest joined');
      expect(host.opponentName, equals('Bob'));
      await scanner.dispose();
    });

    test('the host leaving before any move fails the guest with a message', () async {
      final host = hostSession();
      await host.start();
      final guest = guestSession(host);
      await guest.start();
      await waitUntil(() => guest.phase == LanPhase.playing, what: 'joined');
      await host.leave();
      await waitUntil(() => guest.phase == LanPhase.failed, what: 'guest told');
      expect(guest.errorText, contains('left'));
    });

    test('nothing can be played after the game is over', () async {
      final (host, guest) = await pair();
      await play(host, guest, ['e2e4', 'e7e5']);
      host.resign();
      await waitUntil(() => guest.isOver, what: 'guest told');
      expect(guest.move(sq('g8'), sq('f6')), isFalse);
      expect(host.move(sq('g1'), sq('f3')), isFalse);
    });
  });

  group('drop-outs and reconnecting', () {
    test('a dropped connection freezes the game, then play resumes when it returns', () async {
      var t = 0;
      final (host, guest) = await pair(tc: TimeControl.blitz5, hostNow: () => t, guestNow: () => t);
      await play(host, guest, ['e2e4', 'e7e5']);
      final before = fen(host);

      // The guest is back within milliseconds, so record what the host looked
      // like at the moment the drop was noticed instead of polling for it.
      final frozen = <({bool canMove, bool clockRunning, int secondsLeft, bool over})>[];
      host.addListener(() {
        if (host.phase == LanPhase.reconnecting) {
          frozen.add((
            canMove: host.canMove,
            clockRunning: host.clock!.isRunning,
            secondsLeft: host.reconnectSecondsLeft,
            over: host.isOver,
          ));
        }
      });

      await guest.debugDropConnection(); // the Wi-Fi hiccups
      await waitUntil(() => frozen.isNotEmpty, what: 'host noticed the drop');
      expect(frozen.first.canMove, isFalse);
      expect(frozen.first.clockRunning, isFalse, reason: 'the clocks stop while a player is away');
      expect(frozen.first.secondsLeft, greaterThan(0));
      expect(frozen.first.over, isFalse);

      // The guest finds its way back on its own.
      await waitUntil(
        () =>
            host.phase == LanPhase.playing &&
            guest.phase == LanPhase.playing &&
            host.opponentConnected &&
            guest.opponentConnected,
        what: 'both back in the game',
      );
      expect(fen(guest), equals(before));
      expect(host.clock!.isRunning, isTrue);
      expect(guest.clock!.isRunning, isTrue);
      expect(guest.myColor, equals(PieceColor.black));
      expect(host.reconnectSecondsLeft, equals(0));

      // And the game carries on.
      await play(host, guest, ['g1f3', 'b8c6']);
      expect(fen(host), equals(fen(guest)));
      expect(host.game.moves.length, equals(4));
    });

    test('the dropped side sees "reconnecting" too, and cannot move meanwhile', () async {
      final host = hostSession(color: LanColorChoice.black);
      await host.start();
      // This guest is White and can't reconnect: its host will vanish.
      final guest = guestSession(host);
      await guest.start();
      await waitUntil(() => guest.phase == LanPhase.playing, what: 'joined');
      expect(guest.move(sq('e2'), sq('e4')), isTrue);
      await waitUntil(() => host.game.moves.length == 1, what: 'move arrived');
      await guest.debugDropConnection();
      expect(guest.phase, equals(LanPhase.reconnecting));
      expect(guest.canMove, isFalse);
      expect(guest.move(sq('d2'), sq('d4')), isFalse);
      expect(guest.resign, returnsNormally);
      expect(guest.isOver, isFalse, reason: 'cannot resign into the void');
    });

    test('a guest that never returns forfeits after the grace period', () async {
      final host = hostSession(
        color: LanColorChoice.black,
        timings: const LanTimings(
          heartbeat: Duration(milliseconds: 100),
          peerTimeout: Duration(milliseconds: 700),
          reconnectWindow: Duration(milliseconds: 600),
        ),
      );
      await host.start();
      final inbox = <Map<String, dynamic>>[];
      final c = await rawGuest(host, inbox);
      c.send(LanMsg.hello(name: 'Bob'));
      await waitUntil(() => inbox.any((m) => m['t'] == LanType.welcome), what: 'welcome');
      c.send(LanMsg.move(0, LanMove(sq('e2'), sq('e4'))));
      await waitUntil(() => host.game.moves.length == 1, what: 'move applied');

      await c.close(); // gone, no goodbye, never comes back
      await waitUntil(() => host.phase == LanPhase.reconnecting, what: 'host waits for the guest');
      expect(host.isOver, isFalse);
      await waitUntil(() => host.isOver, what: 'grace period over', timeout: const Duration(seconds: 3));
      expect(host.manualEnd, equals(LanEnd.opponentLeft));
      expect(host.winner, equals(PieceColor.black));
      expect(host.phase, equals(LanPhase.playing));
    });

    test('a stranger cannot take over the seat of a player who dropped', () async {
      final host = hostSession(color: LanColorChoice.black);
      await host.start();
      final inbox = <Map<String, dynamic>>[];
      final c = await rawGuest(host, inbox);
      c.send(LanMsg.hello(name: 'Bob'));
      await waitUntil(() => inbox.any((m) => m['t'] == LanType.welcome), what: 'welcome');
      final token = inbox.first['token'] as String;
      c.send(LanMsg.move(0, LanMove(sq('e2'), sq('e4'))));
      await waitUntil(() => host.game.moves.length == 1, what: 'move applied');
      await c.close();
      await waitUntil(() => host.phase == LanPhase.reconnecting, what: 'host waiting');

      // No token, and a wrong token: both refused.
      for (final hello in [LanMsg.hello(name: 'Mallory'), LanMsg.hello(name: 'Mallory', token: 'wrong')]) {
        final box = <Map<String, dynamic>>[];
        final m = await rawGuest(host, box);
        m.send(hello);
        await waitUntil(() => box.any((x) => x['t'] == LanType.reject), what: 'stranger refused');
      }
      expect(host.opponentName, equals('Bob'));
      expect(host.phase, equals(LanPhase.reconnecting));

      // The real player, with the real token, is let back in.
      final box = <Map<String, dynamic>>[];
      final back = await rawGuest(host, box);
      back.send(LanMsg.hello(name: 'Bob', token: token));
      await waitUntil(() => box.any((x) => x['t'] == LanType.welcome), what: 'welcome back');
      final w = box.firstWhere((x) => x['t'] == LanType.welcome);
      expect(w['resumed'], isTrue);
      expect((w['moves'] as List).length, equals(1));
      expect(host.phase, equals(LanPhase.playing));
    });

    test('a guest whose host disappears gives up with "connection lost"', () async {
      // A pretend host: welcomes the guest, plays one move, then vanishes.
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      _servers.add(server);
      server.listen((socket) {
        final c = LanConnection(socket, heartbeat: const Duration(milliseconds: 100));
        _conns.add(c);
        c.onMessage = (m) {
          if (m['t'] != LanType.hello) return;
          c.send(LanMsg.welcome(
            hostName: 'Ghost',
            token: 'tok',
            guestColor: PieceColor.black,
            timeControl: null,
            resumed: false,
            moves: const [],
            clock: null,
          ));
          c.send(LanMsg.move(0, LanMove(sq('e2'), sq('e4'))));
          Timer(const Duration(milliseconds: 200), () async {
            await c.close();
            await server.close(); // and nobody answers any more
          });
        };
      });

      final guest = LanGameSession.join(
        name: 'Bob',
        address: '127.0.0.1',
        port: server.port,
        countdownSeconds: 0,
        timings: const LanTimings(
          heartbeat: Duration(milliseconds: 100),
          peerTimeout: Duration(milliseconds: 700),
          reconnectWindow: Duration(milliseconds: 800),
          retryInterval: Duration(milliseconds: 100),
          connectTimeout: Duration(milliseconds: 300),
        ),
      );
      _sessions.add(guest);
      await guest.start();
      await waitUntil(() => guest.phase == LanPhase.reconnecting, what: 'guest noticed the host vanish');
      expect(guest.opponentName, equals('Ghost'));
      expect(guest.game.moves.length, equals(1));
      await waitUntil(() => guest.isOver, what: 'guest gave up', timeout: const Duration(seconds: 4));
      expect(guest.manualEnd, equals(LanEnd.connectionLost));
      expect(guest.winner, isNull);
      expect(guest.errorText, contains('Ghost'));
    });

    test('a silent peer is noticed by the heartbeat even if the socket stays open', () async {
      final host = hostSession(timings: const LanTimings(
        heartbeat: Duration(milliseconds: 100),
        peerTimeout: Duration(milliseconds: 500),
      ));
      await host.start();
      final inbox = <Map<String, dynamic>>[];
      // A guest that says hello and then never sends another byte (no pings).
      final c = await rawGuest(host, inbox, heartbeat: const Duration(hours: 1));
      c.send(LanMsg.hello(name: 'Quiet'));
      await waitUntil(() => host.phase == LanPhase.playing, what: 'joined');
      // No moves yet, so losing it just reopens the room.
      await waitUntil(() => host.phase == LanPhase.waiting,
          what: 'silent guest dropped', timeout: const Duration(seconds: 4));
    });

    test('losing the connection after the game ended changes nothing', () async {
      final (host, guest) = await pair();
      await play(host, guest, ['e2e4', 'e7e5']);
      host.resign();
      await waitUntil(() => guest.isOver, what: 'guest told');
      await guest.debugDropConnection();
      await waitUntil(() => !host.opponentConnected, what: 'host sees it');
      expect(host.phase, equals(LanPhase.playing));
      expect(host.manualEnd, equals(LanEnd.resigned)); // result not overwritten
      expect(guest.manualEnd, equals(LanEnd.resigned));
    });
  });
}
