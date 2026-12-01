import 'dart:async';

import 'package:chess_arena/ai/position_analysis.dart';
import 'package:chess_arena/ai/uci/uci_session.dart';
import 'package:chess_arena/ai/uci/uci_transport.dart';
import 'package:flutter_test/flutter_test.dart';

import 'uci_test_utils.dart';

const startFen = 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1';

void main() {
  group('parseUciInfo', () {
    test('reads a centipawn line', () {
      final i = parseUciInfo(infoLine(1, 'e2e4 e7e5', cp: 31))!;
      expect(i.multiPv, equals(1));
      expect(i.depth, equals(12));
      expect(i.cp, equals(31));
      expect(i.mate, isNull);
      expect(i.pv, equals(['e2e4', 'e7e5']));
      expect(i.isBound, isFalse);
      expect(i.score, equals(31));
    });

    test('reads a mate line and MultiPV index', () {
      final i = parseUciInfo(infoLine(2, 'h5f7', mate: 1))!;
      expect(i.multiPv, equals(2));
      expect(i.mate, equals(1));
      expect(i.cp, isNull);
    });

    test('flags lowerbound / upperbound scores', () {
      expect(parseUciInfo(infoLine(1, 'e2e4', cp: 7, bound: 'upperbound'))!.isBound,
          isTrue);
      expect(parseUciInfo(infoLine(1, 'e2e4', cp: 7, bound: 'lowerbound'))!.isBound,
          isTrue);
    });

    test('ignores lines without a score and move', () {
      expect(parseUciInfo('info string NNUE evaluation using nn.nnue'), isNull);
      expect(parseUciInfo('info depth 5 currmove e2e4 currmovenumber 1'), isNull);
      expect(parseUciInfo('bestmove e2e4'), isNull);
      expect(parseUciInfo('readyok'), isNull);
    });

    test('survives a truncated line', () {
      expect(parseUciInfo('info depth 5 score cp'), isNull);
      expect(parseUciInfo('info depth'), isNull);
    });
  });

  group('uciScoreToApp', () {
    test('centipawns pass through', () {
      expect(uciScoreToApp(cp: -123), equals(-123));
    });

    test('mate in N moves is 2N-1 plies away, and round-trips', () {
      for (final n in [1, 2, 5, 17]) {
        final s = uciScoreToApp(mate: n);
        expect(s, equals(kMateScore - (2 * n - 1)));
        expect(isMateScore(s), isTrue);
        expect(mateMoves(s), equals(n));
      }
    });

    test('being mated in N moves is 2N plies away, and round-trips', () {
      for (final n in [1, 3, 9]) {
        final s = uciScoreToApp(mate: -n);
        expect(s, equals(-(kMateScore - 2 * n)));
        expect(mateMoves(s), equals(-n));
      }
    });

    test('mate 0 means the side to move is checkmated', () {
      expect(uciScoreToApp(mate: 0), equals(-kMateScore));
    });
  });

  group('UciSession', () {
    late FakeUci fake;
    late UciSession session;

    List<String> answer(String go, String fen) => [
          infoLine(1, 'e2e4 e7e5', cp: 30),
          'bestmove e2e4 ponder e7e5',
        ];

    setUp(() {
      fake = FakeUci(responder: answer);
      session = UciSession(fake);
    });

    test('handshake: uci, then isready; engine name is recorded', () async {
      await session.start();
      expect(fake.sent.take(2).toList(), equals(['uci', 'isready']));
      expect(session.engineName, equals('FakeFish 1'));
    });

    test('a search sends position then go, and reports the result', () async {
      final r = await session.search(fen: startFen, go: 'movetime 100');
      expect(r.bestMove, equals('e2e4'));
      expect(r.best!.cp, equals(30));
      expect(r.best!.pv.first, equals('e2e4'));
      final posAt = fake.sent.indexOf('position fen $startFen');
      expect(posAt >= 0, isTrue);
      expect(fake.sent[posAt + 1], equals('go movetime 100'));
    });

    test('options are sent once, and again only when they change', () async {
      const opts = {'Hash': '32', 'Threads': '1'};
      await session.search(fen: startFen, go: 'nodes 100', options: opts);
      await session.search(fen: startFen, go: 'nodes 100', options: opts);
      int count(String name) =>
          fake.sent.where((c) => c.startsWith('setoption name $name ')).length;
      expect(count('Hash'), equals(1));
      expect(count('Threads'), equals(1));
      expect(count('MultiPV'), equals(1));

      await session.search(
          fen: startFen, go: 'nodes 100', options: opts, multiPv: 2);
      expect(count('MultiPV'), equals(2));
      expect(count('Hash'), equals(1));
      expect(fake.sent.contains('setoption name MultiPV value 2'), isTrue);
    });

    test('searchmoves is the last thing on the go line', () async {
      await session.search(
          fen: startFen, go: 'nodes 100', searchMoves: ['e2e4', 'd2d4']);
      expect(fake.goCommands.last, equals('go nodes 100 searchmoves e2e4 d2d4'));
    });

    test('newGame clears the engine before the position is set', () async {
      await session.search(fen: startFen, go: 'nodes 100', newGame: true);
      final ng = fake.sent.indexOf('ucinewgame');
      final pos = fake.sent.indexOf('position fen $startFen');
      expect(ng >= 0 && ng < pos, isTrue);
    });

    test('MultiPV lines are collected per index; exact beats a bound', () async {
      fake = FakeUci(responder: (go, fen) => [
            infoLine(1, 'e2e4', cp: 20),
            infoLine(2, 'd2d4', cp: 10),
            infoLine(1, 'e2e4', cp: 99, bound: 'upperbound'), // unfinished
            infoLine(2, 'g1f3', cp: 5),
            'bestmove e2e4',
          ]);
      session = UciSession(fake);
      final r = await session.search(fen: startFen, go: 'nodes 100', multiPv: 2);
      expect(r.lines[1]!.cp, equals(20)); // the bound did not replace it
      expect(r.lines[2]!.pv.first, equals('g1f3')); // later exact line won
    });

    test('a bound is used when no exact score ever arrived', () async {
      fake = FakeUci(responder: (go, fen) => [
            infoLine(1, 'e2e4', cp: 40, bound: 'lowerbound'),
            'bestmove e2e4',
          ]);
      session = UciSession(fake);
      final r = await session.search(fen: startFen, go: 'nodes 100');
      expect(r.best!.cp, equals(40));
      expect(r.best!.isBound, isTrue);
    });

    test('"bestmove (none)" gives a null move', () async {
      fake = FakeUci(responder: (go, fen) => ['bestmove (none)']);
      session = UciSession(fake);
      final r = await session.search(fen: startFen, go: 'nodes 1');
      expect(r.bestMove, isNull);
    });

    test('concurrent searches run one after the other', () async {
      final a = session.search(fen: startFen, go: 'nodes 1');
      final b = session.search(fen: startFen, go: 'nodes 2');
      await Future.wait([a, b]);
      expect(fake.goCommands.toList(), equals(['go nodes 1', 'go nodes 2']));
      // The second search's setup happens after the first one's go.
      final firstGo = fake.sent.indexOf('go nodes 1');
      final secondPos = fake.sent.lastIndexOf('position fen $startFen');
      expect(secondPos > firstGo, isTrue);
    });

    test('stopSearch only does something while a search is running', () async {
      session.stopSearch();
      expect(fake.sent.contains('stop'), isFalse);

      await session.start();
      fake.hold = true;
      final running = session.search(fen: startFen, go: 'infinite');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(session.isSearching, isTrue);
      session.stopSearch();
      final r = await running;
      expect(fake.sent.contains('stop'), isTrue);
      expect(r.bestMove, equals('e2e4'));
      expect(session.isSearching, isFalse);
    });

    test('a timeout stops the engine and the session stays usable', () async {
      await session.start();
      fake.hold = true;
      await expectLater(
        session.search(
            fen: startFen,
            go: 'infinite',
            timeout: const Duration(milliseconds: 60)),
        throwsA(isA<TimeoutException>()),
      );
      expect(fake.sent.contains('stop'), isTrue);
      expect(session.isDead, isFalse);
      // The late bestmove from the stopped search did not leak into this one.
      final r = await session.search(fen: startFen, go: 'nodes 100');
      expect(r.best!.cp, equals(30));
    });

    test('engine exit fails the pending search and kills the session', () async {
      await session.start();
      fake.hold = true;
      final running = session.search(fen: startFen, go: 'infinite');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await fake.crash();
      await expectLater(running, throwsA(isA<UciException>()));
      expect(session.isDead, isTrue);
      await expectLater(
          session.search(fen: startFen, go: 'nodes 1'), throwsA(isA<UciException>()));
    });
  });
}
