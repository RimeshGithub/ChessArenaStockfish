import 'models.dart';

const _initialCounts = {
  PieceType.pawn: 8,
  PieceType.rook: 2,
  PieceType.knight: 2,
  PieceType.bishop: 2,
  PieceType.queen: 1,
  PieceType.king: 1,
};

const _order = [
  PieceType.queen,
  PieceType.rook,
  PieceType.bishop,
  PieceType.knight,
  PieceType.pawn,
];

/// Pieces of [color] that are no longer on the board (i.e. captured),
/// derived from the position alone. Promotions are accounted for so a
/// promoted pawn isn't shown as captured.
///
/// [startBoard] is the position the game began from; leave it null for the
/// standard start. Custom boards can hold any number of pieces, so counts are
/// measured against what that board actually began with.
List<PieceType> capturedPiecesOf(Board board, PieceColor color,
    {Board? startBoard}) {
  final initialCounts = startBoard == null
      ? _initialCounts
      : _countsOf(startBoard, color);
  final current = {for (final t in PieceType.values) t: 0};
  for (final row in board) {
    for (final p in row) {
      if (p != null && p.color == color) current[p.type] = current[p.type]! + 1;
    }
  }

  var promotions = 0;
  for (final t in const [
    PieceType.rook,
    PieceType.knight,
    PieceType.bishop,
    PieceType.queen,
  ]) {
    final extra = current[t]! - initialCounts[t]!;
    if (extra > 0) promotions += extra;
  }

  final result = <PieceType>[];
  for (final t in _order) {
    var missing = initialCounts[t]! - current[t]!;
    if (t == PieceType.pawn) missing -= promotions;
    for (var i = 0; i < missing; i++) {
      result.add(t);
    }
  }
  return result;
}

Map<PieceType, int> _countsOf(Board board, PieceColor color) {
  final counts = {for (final t in PieceType.values) t: 0};
  for (final row in board) {
    for (final p in row) {
      if (p != null && p.color == color) counts[p.type] = counts[p.type]! + 1;
    }
  }
  return counts;
}

/// One row of the captured-pieces tray: [count] pieces of the same [type].
class CapturedGroup {
  const CapturedGroup(this.type, this.count);
  final PieceType type;
  final int count;

  @override
  bool operator ==(Object other) =>
      other is CapturedGroup && other.type == type && other.count == count;

  @override
  int get hashCode => Object.hash(type, count);

  @override
  String toString() => 'CapturedGroup($type x$count)';
}

/// [capturedPiecesOf] grouped by piece type, most valuable first (queens,
/// rooks, bishops, knights, pawns). Counts can exceed the usual start-of-game
/// numbers once pawns have promoted, e.g. a side that lost three queens shows
/// `queen x3`. Types with nothing captured are left out.
List<CapturedGroup> capturedGroupsOf(Board board, PieceColor color,
    {Board? startBoard}) {
  final counts = <PieceType, int>{};
  for (final t in capturedPiecesOf(board, color, startBoard: startBoard)) {
    counts[t] = (counts[t] ?? 0) + 1;
  }
  return [
    for (final t in _order)
      if ((counts[t] ?? 0) > 0) CapturedGroup(t, counts[t]!),
  ];
}

/// Pieces [capturer] has taken, read from the move list instead of the
/// position. [capturedPerPly] holds, for every move in order, the type of the
/// piece it captured (null for a quiet move); White always moves first, so
/// even indexes are White's moves.
///
/// This is the exact record: a pawn that promoted to a queen and was then
/// captured counts as a *queen*, which the position alone cannot tell apart
/// from a captured pawn.
List<CapturedGroup> capturedGroupsFromMoves(
    List<PieceType?> capturedPerPly, PieceColor capturer) {
  final counts = <PieceType, int>{};
  final first = capturer == PieceColor.white ? 0 : 1;
  for (var i = first; i < capturedPerPly.length; i += 2) {
    final t = capturedPerPly[i];
    if (t == null || t == PieceType.king) continue;
    counts[t] = (counts[t] ?? 0) + 1;
  }
  return [
    for (final t in _order)
      if ((counts[t] ?? 0) > 0) CapturedGroup(t, counts[t]!),
  ];
}
