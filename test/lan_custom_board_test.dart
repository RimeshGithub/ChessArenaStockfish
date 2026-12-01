import 'dart:io';

import 'package:chess_arena/chess/dartchess_bridge.dart' show boardToFen;
import 'package:chess_arena/chess/models.dart';
import 'package:chess_arena/chess/notation.dart';
import 'package:chess_arena/lan/lan_game_session.dart';
import 'package:chess_arena/lan/lan_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

import 'lan_test_utils.dart';

/// White: Ke1 Ra1 — Black: Ke8 Rh8. Row 0 is rank 8.
Board _rookEndgame() {
  final cells = List<String>.filled(64, '');
  cells[0 * 8 + 4] = 'bK';
  cells[0 * 8 + 7] = 'bR';
  cells[7 * 8 + 4] = 'wK';
  cells[7 * 8 + 0] = 'wR';
  return boardFromJson(cells);
}

Position sq(String s) => algebraicToPosition(s);

void main() {
  final sessions = <LanGameSession>[];
  tearDown(() {
    for (final s in sessions) {
      s.dispose();
    }
    sessions.clear();
  });

  group('custom board over the wire', () {
    test('beacon carries the custom board name', () {
      final text = encodeLanBeacon(
        roomId: 'r1',
        hostName: 'Alice',
        port: 45872,
        hostColor: LanColorChoice.white,
        timeControl: null,
        boardName: '  Rook   Endgame ',
      );
      final room = decodeLanBeacon(text, fromAddress: '10.0.0.2', nowMs: 0)!;
      expect(room.boardName, equals('Rook Endgame'));

      final plain = decodeLanBeacon(
        encodeLanBeacon(
            roomId: 'r2',
            hostName: 'B',
            port: 1000,
            hostColor: LanColorChoice.random,
            timeControl: null),
        fromAddress: '10.0.0.3',
        nowMs: 0,
      )!;
      expect(plain.boardName, isNull);
    });

    test('welcome carries the board and parses back', () {
      final board = _rookEndgame();
      final msg = LanMsg.welcome(
        hostName: 'Alice',
        token: 't',
        guestColor: PieceColor.black,
        timeControl: null,
        resumed: false,
        moves: const [],
        clock: null,
        board: board,
        boardName: 'Rook Endgame',
      );
      expect(msg['cname'], equals('Rook Endgame'));
      final back = tryParseLanBoard(msg['board'])!;
      expect(boardToFen(back, PieceColor.white),
          equals(boardToFen(board, PieceColor.white)));

      // A normal game has no board field at all.
      final normal = LanMsg.welcome(
        hostName: 'A',
        token: 't',
        guestColor: PieceColor.black,
        timeControl: null,
        resumed: false,
        moves: const [],
        clock: null,
      );
      expect(normal.containsKey('board'), isFalse);
    });

    test('malformed boards are rejected, never thrown', () {
      expect(tryParseLanBoard(null), isNull);
      expect(tryParseLanBoard(['wK']), isNull);
      expect(tryParseLanBoard(List<Object>.filled(64, 5)), isNull);
      expect(tryParseLanBoard(List<String>.filled(64, 'zz')), isNull);
    });
  });

  group('custom board session', () {
    test('both devices start from the host\'s board and stay in sync', () async {
      final board = _rookEndgame();
      final host = LanGameSession.host(
        name: 'Alice',
        colorChoice: LanColorChoice.white,
        customBoard: board,
        customBoardName: 'Rook Endgame',
        countdownSeconds: 0,
        gamePort: 0,
        discoveryPort: testUdpPort(90),
        beaconTargets: [InternetAddress.loopbackIPv4],
      );
      sessions.add(host);
      await host.start();

      final guest = LanGameSession.join(
        name: 'Bob',
        address: '127.0.0.1',
        port: host.port!,
        countdownSeconds: 0,
      );
      sessions.add(guest);
      await guest.start();
      await waitUntil(
        () =>
            host.phase == LanPhase.playing && guest.phase == LanPhase.playing,
        what: 'both players in the game',
      );

      expect(guest.customBoard, isNotNull);
      expect(guest.customBoardName, equals('Rook Endgame'));
      expect(boardToFen(guest.game.board, guest.game.turn),
          equals(boardToFen(board, PieceColor.white)));

      // Ra1-a8+ is only legal on the custom board's layout.
      expect(host.move(sq('a1'), sq('a7')), isTrue);
      await waitUntil(() => guest.game.moves.length == 1,
          what: 'guest received the move');
      expect(boardToFen(guest.game.board, guest.game.turn),
          equals(boardToFen(host.game.board, host.game.turn)));
    });
  });
}
