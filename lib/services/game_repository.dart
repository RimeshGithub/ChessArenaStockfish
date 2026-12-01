import 'dart:math' show Random;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart' show FirebaseException;

import '../chess/initial_board.dart';
import '../chess/models.dart';
import '../chess/time_control.dart';
import '../chess/timeout_rules.dart';
import '../lan/lan_protocol.dart' show LanColorChoice;
import 'matchmaking.dart';
import 'models.dart';

/// How often each player's client reports "still here" during a live game.
const int kPresenceIntervalSeconds = 15;

/// A player with no sign of life for this long loses; the opponent wins.
/// Generous enough to survive a brief app switch or a patch of bad signal.
const int kDisconnectGraceSeconds = 90;

/// Outcome of trying to join a private room.
enum JoinResult { joined, notFound, unavailable, sameName }

/// Outcome of leaving a waiting room.
enum CancelResult { cancelled, started, gone }

/// All Firestore access lives here.
///
/// Data model:
///   games/{gameId}                 -> white_player_name, black_player_name,
///                                     current_turn, board_state (64 strings),
///                                     game_status, winner, quit_by,
///                                     created_at, updated_at,
///                                     white_seen_at, black_seen_at (server
///                                     time of each player's last presence
///                                     ping during a live game),
///                                     time_initial_ms, time_increment_ms
///                                     (both null for untimed games),
///                                     white_time_ms, black_time_ms (time
///                                     left as of the last move), ply,
///                                     turn_started_at, end_reason,
///                                     is_private (true = Game-ID room,
///                                     doc id is the ID), queue_key and
///                                     heartbeat_at (quick-queue rooms only),
///                                     is_custom, custom_name, initial_board
///                                     (custom-board private rooms only),
///                                     host_color ('white' | 'black' |
///                                     'random', private rooms only: the
///                                     side the creator asked to play; the
///                                     seats are assigned when the guest
///                                     joins)
///   games/{gameId}/moves/{moveId}  -> player_name, from_square, to_square,
///                                     piece, captured_piece, is_check,
///                                     is_checkmate, created_at
class GameRepository {
  GameRepository([FirebaseFirestore? db])
      : _db = db ?? FirebaseFirestore.instance;

  final FirebaseFirestore _db;

  CollectionReference<Map<String, dynamic>> get _games =>
      _db.collection('games');

  // ------------------------------------------------------------- creation

  /// Fields shared by every new room; [extra] adds mode-specific ones.
  Map<String, dynamic> _newGame(String playerName, TimeControl? timeControl,
          Map<String, dynamic> extra, {Board? board}) =>
      {
        'white_player_name': playerName,
        'black_player_name': null,
        'board_state': boardToJson(board ?? createInitialBoard()),
        'current_turn': 'white',
        'game_status': 'waiting',
        'winner': null,
        'quit_by': null,
        'time_initial_ms': timeControl?.initialMs,
        'time_increment_ms': timeControl?.incrementMs,
        'white_time_ms': timeControl?.initialMs,
        'black_time_ms': timeControl?.initialMs,
        'ply': 0,
        'turn_started_at': null,
        'end_reason': null,
        'created_at': FieldValue.serverTimestamp(),
        'updated_at': FieldValue.serverTimestamp(),
        ...extra,
      };

  /// Fields written when the second player takes the Black seat. Clocks only
  /// start now that both players are here.
  Map<String, dynamic> _activation(String playerName) => {
        'black_player_name': playerName,
        'game_status': 'active',
        'turn_started_at': FieldValue.serverTimestamp(),
        'updated_at': FieldValue.serverTimestamp(),
      };

  // ----------------------------------------------------------- quick start

  /// Quick Start only pairs players who chose the same time control.
  static String queueKey(TimeControl? tc) =>
      tc == null ? 'untimed' : '${tc.initialMs}+${tc.incrementMs}';

  /// Opens a room in the matchmaking queue for [timeControl].
  Future<String> createQueueGame(String playerName,
      {TimeControl? timeControl}) async {
    final ref = _games.doc();
    await ref.set(_newGame(playerName, timeControl, {
      'is_private': false,
      'queue_key': queueKey(timeControl),
      'heartbeat_at': FieldValue.serverTimestamp(),
    }));
    return ref.id;
  }

  /// Live view of everyone currently searching with [timeControl].
  Stream<List<QueueEntry>> watchQueue(TimeControl? timeControl) => _games
      .where('game_status', isEqualTo: 'waiting')
      .where('queue_key', isEqualTo: queueKey(timeControl))
      .snapshots()
      .map((snap) => [
            for (final d in snap.docs)
              QueueEntry(
                id: d.id,
                hostName: (d.data()['white_player_name'] as String?) ?? '',
                createdAt: _time(d.data()['created_at']),
                heartbeatAt: _time(d.data()['heartbeat_at']),
              ),
          ]);

  static DateTime? _time(Object? v) => v is Timestamp ? v.toDate() : null;

  /// "Still searching" ping so other clients can tell abandoned rooms apart.
  Future<void> heartbeat(String gameId) async {
    try {
      await _games.doc(gameId).update({
        'heartbeat_at': FieldValue.serverTimestamp(),
      });
    } catch (_) {
      // Missed beats are harmless; the next one catches up.
    }
  }

  /// Folds our own waiting room into an older one: deletes [myGameId] and
  /// seats us as Black in [targetId], in one transaction. Returns false when
  /// either room changed first (someone joined us, or the target was taken).
  Future<bool> mergeIntoQueueGame({
    required String myGameId,
    required String targetId,
    required String playerName,
  }) {
    final mine = _games.doc(myGameId);
    final target = _games.doc(targetId);
    return _db.runTransaction<bool>((tx) async {
      final mySnap = await tx.get(mine);
      final targetSnap = await tx.get(target);
      final myData = mySnap.data();
      final targetData = targetSnap.data();
      if (!mySnap.exists ||
          myData == null ||
          myData['game_status'] != 'waiting' ||
          !targetSnap.exists ||
          targetData == null ||
          targetData['game_status'] != 'waiting' ||
          targetData['is_private'] == true ||
          targetData['white_player_name'] == playerName) {
        return false;
      }
      tx.delete(mine);
      tx.update(target, _activation(playerName));
      return true;
    });
  }

  // ---------------------------------------------------------- private game

  /// No 0/O/1/I so an ID read aloud or typed from a screenshot can't be
  /// mistaken. 32^6 is about a billion codes.
  static const _codeAlphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  static const int gameIdLength = 6;

  /// Uppercases and strips spaces/dashes, so "abc-123" and "ABC123" match.
  static String normalizeGameId(String input) =>
      input.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  static bool isValidGameId(String id) =>
      id.length == gameIdLength &&
      id.split('').every(_codeAlphabet.contains);

  static String _randomGameId() {
    final rnd = Random.secure();
    return String.fromCharCodes([
      for (var i = 0; i < gameIdLength; i++)
        _codeAlphabet.codeUnitAt(rnd.nextInt(_codeAlphabet.length)),
    ]);
  }

  /// Creates a private room whose document id *is* the shareable Game ID.
  /// The id is claimed in a transaction, so two rooms can never share one.
  ///
  /// Pass [customBoard] to play from a custom starting position; its layout
  /// is also stored as `initial_board` so both clients can tell which pieces
  /// have been captured.
  Future<String> createPrivateGame(String playerName,
      {TimeControl? timeControl,
      Board? customBoard,
      String? customBoardName,
      LanColorChoice hostColor = LanColorChoice.white}) async {
    for (var attempt = 0; attempt < 8; attempt++) {
      final id = _randomGameId();
      final ref = _games.doc(id);
      final claimed = await _db.runTransaction<bool>((tx) async {
        if ((await tx.get(ref)).exists) return false;
        tx.set(
            ref,
            _newGame(
              playerName,
              timeControl,
              {
                'is_private': true,
                'host_color': hostColor.name,
                if (customBoard != null) ...{
                  'is_custom': true,
                  'custom_name': customBoardName,
                  'initial_board': boardToJson(customBoard),
                },
              },
              board: customBoard,
            ));
        return true;
      });
      if (claimed) return id;
    }
    throw StateError('Could not allocate a unique Game ID');
  }

  /// Joins a private room by Game ID. Only the exact ID gets in; quick-queue
  /// rooms can't be joined this way.
  Future<JoinResult> joinPrivateGame(String gameId, String playerName) {
    final ref = _games.doc(gameId);
    return _db.runTransaction<JoinResult>((tx) async {
      final snap = await tx.get(ref);
      final data = snap.data();
      if (!snap.exists || data == null || data['is_private'] != true) {
        return JoinResult.notFound;
      }
      if (data['game_status'] != 'waiting' ||
          data['black_player_name'] != null) {
        return JoinResult.unavailable;
      }
      final host = data['white_player_name'] as String;
      if (host == playerName) return JoinResult.sameName;
      // The creator waits in the White seat. If they asked to play Black (or
      // Random came up Black) the two players trade seats as the guest joins.
      final hostPlaysBlack = switch (
          LanColorChoice.parse(data['host_color'] as String?)) {
        LanColorChoice.white => false,
        LanColorChoice.black => true,
        LanColorChoice.random => Random().nextBool(),
      };
      if (hostPlaysBlack) {
        tx.update(ref, {
          ..._activation(host),
          'white_player_name': playerName,
        });
      } else {
        tx.update(ref, _activation(playerName));
      }
      return JoinResult.joined;
    });
  }

  /// Removes a room nobody has joined. If an opponent got in first the room
  /// is left alone and [CancelResult.started] tells the caller to play it.
  Future<CancelResult> cancelWaitingGame(String gameId) {
    final ref = _games.doc(gameId);
    return _db.runTransaction<CancelResult>((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) return CancelResult.gone;
      if (snap.data()?['game_status'] != 'waiting') {
        return CancelResult.started;
      }
      tx.delete(ref);
      return CancelResult.cancelled;
    });
  }

  // ----------------------------------------------------------------- game

  /// Emits null when the game document does not exist (any more).
  Stream<GameData?> watchGame(String gameId) =>
      _games.doc(gameId).snapshots().map((s) {
        final data = s.data();
        return (!s.exists || data == null)
            ? null
            : GameData.fromMap(s.id, data);
      });

  Stream<List<MoveRecord>> watchMoves(String gameId) => _games
      .doc(gameId)
      .collection('moves')
      .orderBy('created_at')
      .snapshots()
      .map((s) => [for (final d in s.docs) MoveRecord.fromJson(d.data())]);

  /// Writes a move and its history entry atomically. Returns false if the
  /// server rejected it because the game had already moved on (a stale
  /// client, or the game ended first).
  ///
  /// This is a single batched write rather than a read-then-write
  /// transaction: one network round trip instead of two, and Firestore shows
  /// the move to this device's own listeners immediately (so a presence ping
  /// arriving mid-flight can't snap the piece back). The "is this still the
  /// position I moved from" guard lives in `firestore.rules`: a move must
  /// raise `ply` by exactly one on an active game.
  Future<bool> submitMove({
    required GameData game,
    required Board newBoard,
    required PieceColor nextTurn,
    required GameStatus nextStatus,
    required String? winner,
    required String playerName,
    required String from,
    required String to,
    required PieceType piece,
    required PieceType? captured,
    required bool isCheck,
    required bool isCheckmate,
    PieceType? promotion,
    int? whiteTimeMs,
    int? blackTimeMs,
  }) async {
    final ref = _games.doc(game.id);
    final batch = _db.batch();
    batch.update(ref, {
      'board_state': boardToJson(newBoard),
      'current_turn': nextTurn.name,
      'game_status': nextStatus.name,
      'winner': winner,
      // Clock state after this move (mover's time already includes the
      // increment); the opponent's clock starts from these values.
      if (whiteTimeMs != null) 'white_time_ms': whiteTimeMs,
      if (blackTimeMs != null) 'black_time_ms': blackTimeMs,
      'ply': game.ply + 1,
      'turn_started_at': FieldValue.serverTimestamp(),
      'updated_at': FieldValue.serverTimestamp(),
    });
    batch.set(ref.collection('moves').doc(), {
      'player_name': playerName,
      'move_notation': '$from-$to',
      'from_square': from,
      'to_square': to,
      'piece': piece.name,
      'captured_piece': captured?.name,
      'is_check': isCheck,
      'is_checkmate': isCheckmate,
      if (promotion != null) 'promotion': promotion.name,
      'created_at': FieldValue.serverTimestamp(),
    });
    try {
      await batch.commit();
      return true;
    } on FirebaseException catch (e) {
      // Rejected by the rules: the game moved on without us.
      if (e.code == 'permission-denied') return false;
      rethrow;
    }
  }

  /// Ends a timed game because [flagged] ran out of time. Either player's
  /// client may call this; the transaction makes sure only one claim wins and
  /// that it still refers to the same position (no move slipped in first).
  /// Returns false if the claim was stale or the game was already over.
  Future<bool> flagTimeout({
    required String gameId,
    required PieceColor flagged,
    required int expectedPly,
  }) {
    final ref = _games.doc(gameId);
    return _db.runTransaction<bool>((tx) async {
      final snap = await tx.get(ref);
      final data = snap.data();
      if (!snap.exists ||
          data == null ||
          data['game_status'] != 'active' ||
          data['time_initial_ms'] == null ||
          data['current_turn'] != flagged.name ||
          ((data['ply'] as num?)?.toInt() ?? 0) != expectedPly) {
        return false;
      }
      final winner = timeoutWinner(boardFromJson(data['board_state']), flagged);
      tx.update(ref, {
        // Out of time but the opponent can never mate: a draw, not a loss.
        'game_status': winner == null ? 'draw' : 'timeout',
        'winner': winner?.name ?? 'draw',
        'end_reason':
            winner == null ? 'timeout_insufficient_material' : 'timeout',
        '${flagged.name}_time_ms': 0,
        'updated_at': FieldValue.serverTimestamp(),
      });
      return true;
    });
  }

  /// "I'm still here": stamps this player's presence with the server clock.
  Future<void> pingPresence(String gameId, PieceColor me) => _games
      .doc(gameId)
      .update({'${me.name}_seen_at': FieldValue.serverTimestamp()});

  /// Awards the game to [me] because the opponent has shown no sign of life
  /// for [graceSeconds]. Only ever called by a participant who is online.
  ///
  /// The decision is made on server timestamps only, so clock differences
  /// between the two phones can't cause a false win: we first stamp our own
  /// presence, then — in one transaction — require that it is at least
  /// [graceSeconds] newer than the opponent's last sign of life (their last
  /// ping or move, whichever is later). If the opponent pinged in the
  /// meantime, or the game already ended, nothing changes and this returns
  /// false.
  Future<bool> claimDisconnectWin({
    required String gameId,
    required PieceColor me,
    required String opponentName,
    int graceSeconds = kDisconnectGraceSeconds,
  }) async {
    await pingPresence(gameId, me);
    final ref = _games.doc(gameId);
    return _db.runTransaction<bool>((tx) async {
      final snap = await tx.get(ref);
      final data = snap.data();
      if (!snap.exists || data == null || data['game_status'] != 'active') {
        return false;
      }
      DateTime? at(String key) {
        final v = data[key];
        return v is Timestamp ? v.toDate() : null;
      }

      final mine = at('${me.name}_seen_at');
      final theirPing = at('${me.opposite.name}_seen_at');
      final lastMove = at('turn_started_at');
      if (mine == null) return false;
      final theirs = (theirPing != null &&
              (lastMove == null || theirPing.isAfter(lastMove)))
          ? theirPing
          : lastMove;
      if (theirs == null) return false;
      if (mine.difference(theirs) < Duration(seconds: graceSeconds)) {
        return false;
      }
      tx.update(ref, {
        'game_status': 'resigned',
        'winner': me.name,
        'quit_by': opponentName,
        'end_reason': 'disconnect',
        'updated_at': FieldValue.serverTimestamp(),
      });
      return true;
    });
  }

  Future<void> resign({
    required String gameId,
    required String playerName,
    required PieceColor opponent,
  }) =>
      _games.doc(gameId).update({
        'game_status': 'resigned',
        'winner': opponent.name,
        'quit_by': playerName,
        'updated_at': FieldValue.serverTimestamp(),
      });

  /// Deletes the move history and the game in one batch.
  Future<void> deleteGameData(String gameId) async {
    final ref = _games.doc(gameId);
    final moves = await ref.collection('moves').get();
    final batch = _db.batch();
    for (final d in moves.docs) {
      batch.delete(d.reference);
    }
    batch.delete(ref);
    await batch.commit();
  }
}
