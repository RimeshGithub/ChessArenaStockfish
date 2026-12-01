import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chess_arena/chess/models.dart';
import 'package:chess_arena/chess/notation.dart';
import 'package:chess_arena/chess/time_control.dart';
import 'package:chess_arena/lan/lan_connection.dart';
import 'package:chess_arena/lan/lan_discovery.dart';
import 'package:chess_arena/lan/lan_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

import 'lan_test_utils.dart';

Position sq(String s) => algebraicToPosition(s);

void main() {
  group('LAN protocol', () {
    test('a move survives the wire, including its promotion piece', () {
      const m = LanMove(Position(1, 0), Position(0, 0), PieceType.knight);
      final back = LanMove.tryParse(jsonDecode(jsonEncode(m.toJson())));
      expect(back, equals(m));
      expect(back!.promotion, equals(PieceType.knight));

      final plain = LanMove.tryParse(LanMove(sq('e2'), sq('e4')).toJson());
      expect(plain, equals(LanMove(sq('e2'), sq('e4'))));
      expect(plain!.promotion, isNull);
    });

    test('malformed moves are rejected instead of throwing', () {
      expect(LanMove.tryParse(null), isNull);
      expect(LanMove.tryParse('e2e4'), isNull);
      expect(LanMove.tryParse({'from': 'e2'}), isNull);
      expect(LanMove.tryParse({'from': 'e9', 'to': 'e4'}), isNull);
      expect(LanMove.tryParse({'from': 'i2', 'to': 'e4'}), isNull);
      expect(LanMove.tryParse({'from': 'e2', 'to': 'e4x'}), isNull);
      // A pawn can't promote to a king or stay a pawn.
      expect(LanMove.tryParse({'from': 'a7', 'to': 'a8', 'promo': 'king'}), isNull);
      expect(LanMove.tryParse({'from': 'a7', 'to': 'a8', 'promo': 'pawn'}), isNull);
      expect(LanMove.tryParseList([{'from': 'e2', 'to': 'e4'}, {'x': 1}]), isNull);
      expect(LanMove.tryParseList('nope'), isNull);
    });

    test('messages are one JSON line and bad lines decode to null', () {
      final line = encodeLanMessage(LanMsg.resign());
      expect(line.endsWith('\n'), isTrue);
      expect(line.trim().contains('\n'), isFalse);
      expect(decodeLanMessage(line.trim())!['t'], equals(LanType.resign));
      expect(decodeLanMessage('not json'), isNull);
      expect(decodeLanMessage('[1,2]'), isNull);
      expect(decodeLanMessage('{"x":1}'), isNull);
    });

    test('clock readings round-trip', () {
      const c = LanClock(whiteMs: 1234, blackMs: 5678, turn: PieceColor.black, running: true);
      final back = LanClock.tryParse(jsonDecode(jsonEncode(c.toJson())));
      expect(back!.whiteMs, equals(1234));
      expect(back.blackMs, equals(5678));
      expect(back.turn, equals(PieceColor.black));
      expect(back.running, isTrue);
      expect(LanClock.tryParse({'w': 'x'}), isNull);
    });

    test('a beacon decodes into a room, using the sender address', () {
      final text = encodeLanBeacon(
        roomId: 'abc123',
        hostName: '  Alice  ',
        port: 45872,
        hostColor: LanColorChoice.white,
        timeControl: TimeControl.blitz5,
      );
      final room = decodeLanBeacon(text, fromAddress: '192.168.1.7', nowMs: 99)!;
      expect(room.id, equals('abc123'));
      expect(room.hostName, equals('Alice'));
      expect(room.address, equals('192.168.1.7'));
      expect(room.port, equals(45872));
      expect(room.timeControl, equals(TimeControl.blitz5));
      expect(room.hostColor, equals(LanColorChoice.white));
      expect(room.yourColor, equals(PieceColor.black));
      expect(room.lastSeenMs, equals(99));

      final untimed = decodeLanBeacon(
        encodeLanBeacon(
            roomId: 'x', hostName: 'B', port: 1000, hostColor: LanColorChoice.random, timeControl: null),
        fromAddress: '10.0.0.2',
        nowMs: 0,
      )!;
      expect(untimed.timeControl, isNull);
      expect(untimed.yourColor, isNull);
    });

    test('foreign or incompatible beacons are ignored', () {
      expect(decodeLanBeacon('garbage', fromAddress: 'x', nowMs: 0), isNull);
      expect(decodeLanBeacon('{"app":"other","v":1,"id":"a","name":"n","port":5}', fromAddress: 'x', nowMs: 0), isNull);
      expect(decodeLanBeacon('{"app":"$kLanAppId","v":999,"id":"a","name":"n","port":5}', fromAddress: 'x', nowMs: 0), isNull);
      expect(decodeLanBeacon('{"app":"$kLanAppId","v":1,"id":"a","name":"n","port":0}', fromAddress: 'x', nowMs: 0), isNull);
      expect(decodeLanBeacon('{"app":"$kLanAppId","v":1,"id":"","name":"n","port":5}', fromAddress: 'x', nowMs: 0), isNull);
    });

    test('names are trimmed, squeezed and limited', () {
      expect(cleanLanName('   '), equals('Player'));
      expect(cleanLanName('  a   b  '), equals('a b'));
      expect(cleanLanName('x' * 100).length, equals(kLanMaxNameLength));
    });

    test('manual addresses parse with an optional port', () {
      expect(parseLanAddress('192.168.1.20')!.host, equals('192.168.1.20'));
      expect(parseLanAddress('192.168.1.20')!.port, equals(kLanGamePort));
      expect(parseLanAddress(' 10.0.0.5:50000 ')!.port, equals(50000));
      expect(parseLanAddress(''), isNull);
      expect(parseLanAddress('hello'), isNull);
      expect(parseLanAddress('300.1.1.1'), isNull);
      expect(parseLanAddress('1.2.3'), isNull);
      expect(parseLanAddress('1.2.3.4:0'), isNull);
      expect(parseLanAddress('1.2.3.4:99999'), isNull);
      expect(parseLanAddress('1.2.3.4:5:6'), isNull);
    });
  });

  group('LanConnection (real TCP on loopback)', () {
    late ServerSocket server;
    final opened = <LanConnection>[];
    final serverSide = <LanConnection>[];
    final serverMsgs = <Map<String, dynamic>>[];
    final serverClosed = <String>[];

    setUp(() async {
      opened.clear();
      serverSide.clear();
      serverMsgs.clear();
      serverClosed.clear();
      server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((s) {
        serverSide.add(LanConnection(
          s,
          onMessage: serverMsgs.add,
          onClosed: serverClosed.add,
          heartbeat: const Duration(milliseconds: 100),
          timeout: const Duration(milliseconds: 600),
        ));
      });
    });

    tearDown(() async {
      for (final c in [...opened, ...serverSide]) {
        await c.close();
      }
      await server.close();
    });

    test('messages travel both ways, in order, one per line', () async {
      final clientMsgs = <Map<String, dynamic>>[];
      final c = await LanConnection.connect('127.0.0.1', server.port, onMessage: clientMsgs.add);
      opened.add(c);
      await waitUntil(() => serverSide.isNotEmpty, what: 'server accepted');

      c.send(LanMsg.hello(name: 'Bob'));
      c.send(LanMsg.move(0, LanMove(sq('e2'), sq('e4'))));
      await waitUntil(() => serverMsgs.length == 2, what: 'two messages at server');
      expect(serverMsgs[0]['t'], equals(LanType.hello));
      expect(serverMsgs[0]['name'], equals('Bob'));
      expect(serverMsgs[1]['t'], equals(LanType.move));
      expect(serverMsgs[1]['from'], equals('e2'));

      serverSide.single.send(LanMsg.ack(0));
      await waitUntil(() => clientMsgs.length == 1, what: 'ack at client');
      expect(clientMsgs.single['t'], equals(LanType.ack));
    });

    test('pings are swallowed and keep a quiet connection alive', () async {
      final c = await LanConnection.connect('127.0.0.1', server.port,
          heartbeat: const Duration(milliseconds: 100), peerTimeout: const Duration(milliseconds: 600));
      opened.add(c);
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(c.isClosed, isFalse);
      expect(serverSide.single.isClosed, isFalse);
      expect(serverMsgs, isEmpty); // pings never reach the app
    });

    test('a message split across packets and garbage lines are handled', () async {
      final raw = await Socket.connect('127.0.0.1', server.port);
      await waitUntil(() => serverSide.isNotEmpty, what: 'server accepted');
      raw.write('this is not json\n{"t":"res');
      await raw.flush();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      raw.write('ign"}\n\n{"t":"bye"}\n');
      await raw.flush();
      await waitUntil(() => serverMsgs.length == 2, what: 'both valid messages');
      expect(serverMsgs.map((m) => m['t']).toList(), equals([LanType.resign, LanType.bye]));
      raw.destroy();
    });

    test('closing one end tells the other', () async {
      final closed = <String>[];
      final c = await LanConnection.connect('127.0.0.1', server.port, onClosed: closed.add);
      await waitUntil(() => serverSide.isNotEmpty, what: 'server accepted');
      await c.close();
      expect(closed, equals(['closed locally']));
      await waitUntil(() => serverClosed.isNotEmpty, what: 'server noticed');
      expect(serverSide.single.isClosed, isTrue);
      // send() on a closed connection is a harmless no-op.
      expect(c.send(LanMsg.resign()), isFalse);
    });

    test('a silent peer is dropped after the timeout', () async {
      // A socket that connects and then says nothing at all (no pings).
      final silent = await Socket.connect('127.0.0.1', server.port);
      await waitUntil(() => serverSide.isNotEmpty, what: 'server accepted');
      await waitUntil(() => serverClosed.isNotEmpty,
          what: 'server timing the silent peer out', timeout: const Duration(seconds: 4));
      expect(serverClosed.single, equals('timed out'));
      silent.destroy();
    });

    test('an oversized line closes the connection', () async {
      final raw = await Socket.connect('127.0.0.1', server.port);
      await waitUntil(() => serverSide.isNotEmpty, what: 'server accepted');
      raw.write('x' * (kLanMaxLineBytes + 10));
      await raw.flush();
      await waitUntil(() => serverClosed.isNotEmpty, what: 'server closed the connection');
      expect(serverClosed.single, equals('message too large'));
      raw.destroy();
    });

    test('connecting to a closed port fails', () async {
      final port = server.port;
      await server.close();
      Object? error;
      try {
        await LanConnection.connect('127.0.0.1', port, timeout: const Duration(seconds: 2));
      } catch (e) {
        error = e;
      }
      expect(error, isNotNull);
      // tearDown closes `server` again; rebind so it has something to close.
      server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    });
  });

  group('room discovery (real UDP on loopback)', () {
    late int port;
    LanBeacon? beacon;
    late LanRoomScanner scanner;

    setUp(() {
      port = testUdpPort(1);
      scanner = LanRoomScanner(discoveryPort: port, expiry: const Duration(milliseconds: 700));
    });

    tearDown(() async {
      beacon?.stop();
      beacon = null;
      await scanner.dispose();
    });

    LanBeacon makeBeacon(String id, String name, {int tcpPort = 45872}) => LanBeacon(
          roomId: id,
          hostName: name,
          port: tcpPort,
          hostColor: LanColorChoice.black,
          timeControl: TimeControl.rapid10,
          discoveryPort: port,
          interval: const Duration(milliseconds: 100),
          targets: [InternetAddress.loopbackIPv4],
        );

    test('a hosted room shows up with its host name and settings', () async {
      expect(await scanner.start(), isTrue);
      beacon = makeBeacon('room-1', 'Alice', tcpPort: 51234);
      expect(await beacon!.start(), isTrue);

      await waitUntil(() => scanner.current.isNotEmpty, what: 'room heard');
      final room = scanner.current.single;
      expect(room.hostName, equals('Alice'));
      expect(room.port, equals(51234));
      expect(room.address, equals('127.0.0.1'));
      expect(room.timeControl, equals(TimeControl.rapid10));
      expect(room.yourColor, equals(PieceColor.white));
    });

    test('several rooms are listed, and one that stops announcing disappears', () async {
      expect(await scanner.start(), isTrue);
      final b1 = makeBeacon('r1', 'Zed');
      final b2 = makeBeacon('r2', 'amy');
      beacon = b1;
      await b1.start();
      await b2.start();
      await waitUntil(() => scanner.current.length == 2, what: 'both rooms');
      expect(scanner.current.map((r) => r.hostName).toList(), equals(['amy', 'Zed']));

      b2.stop(); // game started or host left
      await waitUntil(() => scanner.current.length == 1,
          what: 'stale room expired', timeout: const Duration(seconds: 4));
      expect(scanner.current.single.hostName, equals('Zed'));
    });

    test('the stream reports changes, not every repeated beacon', () async {
      expect(await scanner.start(), isTrue);
      var emissions = 0;
      final sub = scanner.rooms.listen((_) => emissions++);
      beacon = makeBeacon('r1', 'Solo');
      await beacon!.start();
      await waitUntil(() => emissions >= 1, what: 'first emission');
      await Future<void>.delayed(const Duration(milliseconds: 450)); // ~4 more beacons
      expect(emissions, equals(1));
      await sub.cancel();
    });

    test('non-ChessArena packets on the port are ignored', () async {
      expect(await scanner.start(), isTrue);
      final s = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      s.send(utf8.encode('hello world'), InternetAddress.loopbackIPv4, port);
      s.send(utf8.encode('{"app":"someone-else","v":1}'), InternetAddress.loopbackIPv4, port);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(scanner.current, isEmpty);
      s.close();
    });

    test('the port can be shared, so a lingering socket never blocks a scan', () async {
      // e.g. the previous screen's scanner hasn't been closed yet, or a second
      // copy of the app is running on the same PC.
      final other = LanRoomScanner(discoveryPort: port);
      expect(await scanner.start(), isTrue);
      expect(await other.start(), isTrue);
      expect(other.error, isNull);
      await other.dispose();
    });
  });
}
