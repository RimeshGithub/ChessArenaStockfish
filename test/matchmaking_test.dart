import 'package:chess_arena/services/game_repository.dart';
import 'package:chess_arena/services/matchmaking.dart';
import 'package:flutter_test/flutter_test.dart';

QueueEntry entry(String id, String name, int createdSec, [int? beatSec]) =>
    QueueEntry(
      id: id,
      hostName: name,
      createdAt: DateTime.utc(2026, 1, 1, 0, 0, createdSec),
      heartbeatAt: DateTime.utc(2026, 1, 1, 0, 0, beatSec ?? createdSec),
    );

void main() {
  group('pickOpponent', () {
    test('newer room joins the older one', () {
      final a = entry('a', 'Ann', 1);
      final b = entry('b', 'Bob', 2);
      expect(pickOpponent(me: b, myName: 'Bob', queue: [a, b])?.id, 'a');
    });

    test('older room keeps waiting for the newer one to come to it', () {
      final a = entry('a', 'Ann', 1);
      final b = entry('b', 'Bob', 2);
      expect(pickOpponent(me: a, myName: 'Ann', queue: [a, b]), isNull);
    });

    test('exactly one of two simultaneous searchers acts (tie on time)', () {
      final a = entry('a', 'Ann', 5);
      final b = entry('b', 'Bob', 5);
      final q = [a, b];
      expect(pickOpponent(me: a, myName: 'Ann', queue: q), isNull);
      expect(pickOpponent(me: b, myName: 'Bob', queue: q)?.id, 'a');
    });

    test('picks the oldest of several', () {
      final a = entry('a', 'Ann', 1);
      final b = entry('b', 'Bob', 2);
      final c = entry('c', 'Cy', 3);
      expect(pickOpponent(me: c, myName: 'Cy', queue: [b, c, a])?.id, 'a');
    });

    test('ignores players with the same display name', () {
      final a = entry('a', 'Sam', 1);
      final b = entry('b', 'Sam', 2);
      expect(pickOpponent(me: b, myName: 'Sam', queue: [a, b]), isNull);
    });

    test('ignores abandoned rooms (stale heartbeat)', () {
      final stale = entry('a', 'Ann', 1, 1);
      final me = entry('b', 'Bob', 50, 50);
      expect(pickOpponent(me: me, myName: 'Bob', queue: [stale, me]), isNull);
    });

    test('waits until our own room is confirmed by the server', () {
      const pending = QueueEntry(
          id: 'b', hostName: 'Bob', createdAt: null, heartbeatAt: null);
      final a = entry('a', 'Ann', 1);
      expect(pickOpponent(me: pending, myName: 'Bob', queue: [a, pending]),
          isNull);
    });
  });

  group('Game ID', () {
    test('normalises case and separators', () {
      expect(GameRepository.normalizeGameId('abc-234'), 'ABC234');
      expect(GameRepository.normalizeGameId(' ab c2 34 '), 'ABC234');
    });

    test('validates length and alphabet', () {
      expect(GameRepository.isValidGameId('ABC234'), isTrue);
      expect(GameRepository.isValidGameId('ABC23'), isFalse);
      expect(GameRepository.isValidGameId('ABC230'), isFalse); // no zero
      expect(GameRepository.isValidGameId('ABCI34'), isFalse); // no I
    });
  });
}
