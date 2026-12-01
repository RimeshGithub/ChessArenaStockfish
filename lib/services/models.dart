import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;

import '../chess/models.dart';
import '../chess/time_control.dart';

enum GameStatus {
  waiting,
  active,
  checkmate,
  stalemate,
  draw,
  resigned,
  timeout;

  static GameStatus parse(String? v) => GameStatus.values.firstWhere(
        (s) => s.name == v,
        orElse: () => GameStatus.waiting,
      );

  bool get isOver => this != waiting && this != active;
}

/// A document in the `games` collection.
class GameData {
  final String id;
  final String whitePlayerName;
  final String? blackPlayerName;
  final PieceColor currentTurn;
  final Board board;
  final GameStatus status;
  final String? winner; // 'white' | 'black' | 'draw'
  final String? quitBy;
  final DateTime createdAt;

  /// Null for an untimed (classical) game.
  final TimeControl? timeControl;

  /// Time left on each clock *as of the last move* (not live). The live value
  /// is derived on each client by [ChessClock]. Null when untimed.
  final int? whiteTimeMs;
  final int? blackTimeMs;

  /// Number of moves played; lets a timeout claim target one exact position.
  final int ply;

  /// Extra detail on how the game ended, e.g. 'timeout'.
  final String? endReason;

  /// Starting position and name when the game was created from a custom
  /// board; null for a standard game.
  final Board? initialBoard;
  final String? customName;

  /// Server time of each player's last "I'm still here" ping (null until the
  /// first one). Used to detect a player who disconnected or went offline.
  final DateTime? whiteSeenAt;
  final DateTime? blackSeenAt;

  DateTime? seenAt(PieceColor c) =>
      c == PieceColor.white ? whiteSeenAt : blackSeenAt;

  bool get isTimed => timeControl != null;

  const GameData({
    required this.id,
    required this.whitePlayerName,
    required this.blackPlayerName,
    required this.currentTurn,
    required this.board,
    required this.status,
    required this.winner,
    required this.quitBy,
    required this.createdAt,
    this.timeControl,
    this.whiteTimeMs,
    this.blackTimeMs,
    this.ply = 0,
    this.endReason,
    this.initialBoard,
    this.customName,
    this.whiteSeenAt,
    this.blackSeenAt,
  });

  GameData copyWith({
    Board? board,
    PieceColor? currentTurn,
    GameStatus? status,
    String? winner,
    int? whiteTimeMs,
    int? blackTimeMs,
    int? ply,
  }) =>
      GameData(
        id: id,
        whitePlayerName: whitePlayerName,
        blackPlayerName: blackPlayerName,
        currentTurn: currentTurn ?? this.currentTurn,
        board: board ?? this.board,
        status: status ?? this.status,
        winner: winner ?? this.winner,
        quitBy: quitBy,
        createdAt: createdAt,
        timeControl: timeControl,
        whiteTimeMs: whiteTimeMs ?? this.whiteTimeMs,
        blackTimeMs: blackTimeMs ?? this.blackTimeMs,
        ply: ply ?? this.ply,
        endReason: endReason,
        initialBoard: initialBoard,
        customName: customName,
        whiteSeenAt: whiteSeenAt,
        blackSeenAt: blackSeenAt,
      );

  static DateTime? _ts(Object? v) => v is Timestamp ? v.toDate() : null;

  factory GameData.fromMap(String id, Map<String, dynamic> j) {
    final created = j['created_at'];
    final tc = TimeControl.fromMap(j);
    return GameData(
      id: id,
      whitePlayerName: (j['white_player_name'] as String?) ?? 'Unknown',
      blackPlayerName: j['black_player_name'] as String?,
      currentTurn: PieceColor.parse((j['current_turn'] as String?) ?? 'white'),
      board: boardFromJson(j['board_state']),
      status: GameStatus.parse(j['game_status'] as String?),
      winner: j['winner'] as String?,
      quitBy: j['quit_by'] as String?,
      // Null while the server timestamp is still pending locally.
      createdAt: created is Timestamp ? created.toDate() : DateTime.now(),
      timeControl: tc,
      whiteTimeMs:
          tc == null ? null : (j['white_time_ms'] as num?)?.toInt() ?? tc.initialMs,
      blackTimeMs:
          tc == null ? null : (j['black_time_ms'] as num?)?.toInt() ?? tc.initialMs,
      ply: (j['ply'] as num?)?.toInt() ?? 0,
      endReason: j['end_reason'] as String?,
      initialBoard: j['initial_board'] == null
          ? null
          : boardFromJson(j['initial_board']),
      customName: j['custom_name'] as String?,
      whiteSeenAt: _ts(j['white_seen_at']),
      blackSeenAt: _ts(j['black_seen_at']),
    );
  }
}

/// A document in the `games/{id}/moves` subcollection.
class MoveRecord {
  final String playerName;
  final String from;
  final String to;
  final PieceType piece;
  final PieceType? captured;
  final bool isCheck;
  final bool isCheckmate;

  /// What a pawn became on this move, or null if it wasn't a promotion.
  final PieceType? promotion;

  const MoveRecord({
    required this.playerName,
    required this.from,
    required this.to,
    required this.piece,
    required this.captured,
    required this.isCheck,
    required this.isCheckmate,
    this.promotion,
  });

  static PieceType? _type(String? n) {
    if (n == null) return null;
    for (final t in PieceType.values) {
      if (t.name == n) return t;
    }
    return null;
  }

  factory MoveRecord.fromJson(Map<String, dynamic> j) => MoveRecord(
        playerName: (j['player_name'] as String?) ?? '',
        from: j['from_square'] as String,
        to: j['to_square'] as String,
        piece: _type(j['piece'] as String?) ?? PieceType.pawn,
        captured: _type(j['captured_piece'] as String?),
        isCheck: (j['is_check'] as bool?) ?? false,
        isCheckmate: (j['is_checkmate'] as bool?) ?? false,
        promotion: _type(j['promotion'] as String?),
      );
}
