import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import '../chess/dartchess_bridge.dart' show boardToFen;
import '../chess/models.dart';
import '../chess/move_validation.dart' show hasCastlingRight;
import 'ai_engine.dart';
import 'position_analysis.dart';

/// ChessArena's built-in computer opponent: a pure-Dart alpha-beta searcher.
///
/// * One implementation for every platform (Android, Windows, …): no native
///   code, no network, no assets.
/// * It plays by ChessArena's own rules — castling, no en passant, and the
///   computer always promotes its pawns to a queen (humans can choose) — so it can never suggest something the board would
///   refuse. Castling rights are read from the `hasMoved` flags on the king
///   and rooks of the position it is given. (`AiService` still re-validates every move it returns.)
/// * The search runs in a background isolate so the UI stays at 60 fps while
///   it "thinks".
/// * It uses iterative deepening with a time cap ([AiDifficulty.maxThinkMs]),
///   a transposition table and null-move pruning. The same code is quick on a
///   desktop (reaches the full depth) and still answers on time on a slow
///   phone (it plays the best move of the deepest ply it managed to finish).
class MinimaxEngine implements ChessAiEngine {
  const MinimaxEngine();

  @override
  String get name => 'ChessArena Minimax';

  @override
  Future<AiMove?> chooseMove(AiRequest request) =>
      Isolate.run(() => searchSync(request));

  /// The same search, synchronously on the calling isolate (used by tests).
  static AiMove? searchSync(AiRequest request) =>
      _Search().run(request);

  /// Analyses one position for the post-game review: the best move, the
  /// runner-up, and the score of the move that was actually played, all
  /// searched to the same depth. Deterministic (bounded by depth and node
  /// count, never by the clock), so it gives the same answer on every device.
  static RootAnalysis analyzePosition(AnalysisRequest request) =>
      _Search().analyze(request);

  /// The material lead and the played move's material swing for a position,
  /// without searching (see [RootAnalysis.materialLead] / `materialSwing`).
  static ({int lead, int swing}) materialFacts(AnalysisRequest request) =>
      _Search().materialFacts(request);

  /// Legal moves under ChessArena's rules, as computed by this engine's own
  /// fast generator. Exposed so tests can prove it agrees with the app's
  /// reference implementation in `move_validation.dart`.
  static List<(Position, Position)> legalMoves(Board board, PieceColor side) =>
      (_Search()..load(board, side)).legalMovePairs();
}

// ---------------------------------------------------------------- constants

const int _inf = 32000;
const int _mate = kMateScore;
const int _maxPly = 128;

// Piece codes: 1 pawn, 2 knight, 3 bishop, 4 rook, 5 queen, 6 king.
// White is positive, Black negative.
const List<int> _value = [0, 100, 320, 330, 500, 900, 0];

/// Bonus (centipawns) for a passed pawn that has advanced 0..5 ranks from its
/// start square (index 5 = on the 7th rank, one step from queening).
const List<int> _passedBonus = [0, 10, 18, 40, 75, 130];

/// Chebyshev (king-move) distance between two squares.
int _kingDist(int a, int b) {
  final dr = ((a >> 3) - (b >> 3)).abs();
  final dc = ((a & 7) - (b & 7)).abs();
  return dr > dc ? dr : dc;
}

const List<int> _pawnPst = [
  0, 0, 0, 0, 0, 0, 0, 0, //
  50, 50, 50, 50, 50, 50, 50, 50,
  10, 10, 20, 30, 30, 20, 10, 10,
  5, 5, 10, 25, 25, 10, 5, 5,
  0, 0, 0, 20, 20, 0, 0, 0,
  5, -5, -10, 0, 0, -10, -5, 5,
  5, 10, 10, -20, -20, 10, 10, 5,
  0, 0, 0, 0, 0, 0, 0, 0,
];
const List<int> _knightPst = [
  -50, -40, -30, -30, -30, -30, -40, -50, //
  -40, -20, 0, 0, 0, 0, -20, -40,
  -30, 0, 10, 15, 15, 10, 0, -30,
  -30, 5, 15, 20, 20, 15, 5, -30,
  -30, 0, 15, 20, 20, 15, 0, -30,
  -30, 5, 10, 15, 15, 10, 5, -30,
  -40, -20, 0, 5, 5, 0, -20, -40,
  -50, -40, -30, -30, -30, -30, -40, -50,
];
const List<int> _bishopPst = [
  -20, -10, -10, -10, -10, -10, -10, -20, //
  -10, 0, 0, 0, 0, 0, 0, -10,
  -10, 0, 5, 10, 10, 5, 0, -10,
  -10, 5, 5, 10, 10, 5, 5, -10,
  -10, 0, 10, 10, 10, 10, 0, -10,
  -10, 10, 10, 10, 10, 10, 10, -10,
  -10, 5, 0, 0, 0, 0, 5, -10,
  -20, -10, -10, -10, -10, -10, -10, -20,
];
const List<int> _rookPst = [
  0, 0, 0, 0, 0, 0, 0, 0, //
  5, 10, 10, 10, 10, 10, 10, 5,
  -5, 0, 0, 0, 0, 0, 0, -5,
  -5, 0, 0, 0, 0, 0, 0, -5,
  -5, 0, 0, 0, 0, 0, 0, -5,
  -5, 0, 0, 0, 0, 0, 0, -5,
  -5, 0, 0, 0, 0, 0, 0, -5,
  0, 0, 0, 5, 5, 0, 0, 0,
];
const List<int> _queenPst = [
  -20, -10, -10, -5, -5, -10, -10, -20, //
  -10, 0, 0, 0, 0, 0, 0, -10,
  -10, 0, 5, 5, 5, 5, 0, -10,
  -5, 0, 5, 5, 5, 5, 0, -5,
  0, 0, 5, 5, 5, 5, 0, -5,
  -10, 5, 5, 5, 5, 5, 0, -10,
  -10, 0, 5, 0, 0, 0, 0, -10,
  -20, -10, -10, -5, -5, -10, -10, -20,
];
const List<int> _kingMidPst = [
  -30, -40, -40, -50, -50, -40, -40, -30, //
  -30, -40, -40, -50, -50, -40, -40, -30,
  -30, -40, -40, -50, -50, -40, -40, -30,
  -30, -40, -40, -50, -50, -40, -40, -30,
  -20, -30, -30, -40, -40, -30, -30, -20,
  -10, -20, -20, -20, -20, -20, -20, -10,
  20, 20, 0, 0, 0, 0, 20, 20,
  20, 30, 10, 0, 0, 10, 30, 20,
];
const List<int> _kingEndPst = [
  -50, -40, -30, -20, -20, -30, -40, -50, //
  -30, -20, -10, 0, 0, -10, -20, -30,
  -30, -10, 20, 30, 30, 20, -10, -30,
  -30, -10, 30, 40, 40, 30, -10, -30,
  -30, -10, 30, 40, 40, 30, -10, -30,
  -30, -10, 20, 30, 30, 20, -10, -30,
  -30, -30, 0, 0, 0, 0, -30, -30,
  -50, -30, -30, -30, -30, -30, -30, -50,
];

const List<List<int>> _pst = [
  [], _pawnPst, _knightPst, _bishopPst, _rookPst, _queenPst, //
];

// Ray directions as (dRow, dCol): 0-3 are rook lines, 4-7 bishop lines.
const List<int> _dRow = [0, 0, 1, -1, 1, 1, -1, -1];
const List<int> _dCol = [1, -1, 0, 0, 1, -1, 1, -1];
const List<int> _kRow = [-2, -2, -1, -1, 1, 1, 2, 2];
const List<int> _kCol = [-1, 1, -2, 2, -2, 2, -1, 1];

// Castling rights bitmask: 1 = White O-O, 2 = White O-O-O, 4 = Black O-O,
// 8 = Black O-O-O. A move touching one of these squares (king or rook moving
// away, or a rook being captured on its corner) clears the matching bits.
final Int8List _rightsMask = () {
  final m = Int8List(64)..fillRange(0, 64, 15);
  m[60] = 15 & ~3; // e1
  m[63] = 15 & ~1; // h1
  m[56] = 15 & ~2; // a1
  m[4] = 15 & ~12; // e8
  m[7] = 15 & ~4; // h8
  m[0] = 15 & ~8; // a8
  return m;
}();

/// Precomputed geometry, shared by every search.
final List<List<Int8List>> _rays = _buildRays();
final List<Int8List> _knightTo = _buildStepTable(_kRow, _kCol);
final List<Int8List> _kingTo = _buildStepTable(
  const [-1, -1, -1, 0, 0, 1, 1, 1],
  const [-1, 0, 1, -1, 1, -1, 0, 1],
);

List<List<Int8List>> _buildRays() {
  return [
    for (var sq = 0; sq < 64; sq++)
      [
        for (var d = 0; d < 8; d++)
          () {
            final out = <int>[];
            var r = (sq >> 3) + _dRow[d];
            var c = (sq & 7) + _dCol[d];
            while (r >= 0 && r < 8 && c >= 0 && c < 8) {
              out.add(r * 8 + c);
              r += _dRow[d];
              c += _dCol[d];
            }
            return Int8List.fromList(out);
          }(),
      ],
  ];
}

List<Int8List> _buildStepTable(List<int> dr, List<int> dc) {
  return [
    for (var sq = 0; sq < 64; sq++)
      Int8List.fromList([
        for (var i = 0; i < dr.length; i++)
          if ((sq >> 3) + dr[i] >= 0 &&
              (sq >> 3) + dr[i] < 8 &&
              (sq & 7) + dc[i] >= 0 &&
              (sq & 7) + dc[i] < 8)
            ((sq >> 3) + dr[i]) * 8 + (sq & 7) + dc[i],
      ]),
  ];
}

// ------------------------------------------------- hashing / transposition

// Zobrist keys: 12 piece kinds x 64 squares, 16 castling-rights masks and one
// "Black to move" key, all in one table. Fixed seed, so a position always
// hashes the same way.
const int _zCastleOff = 12 * 64;
const int _zSideKey = _zCastleOff + 16;

final Int64List _zKeys = () {
  final k = Int64List(_zSideKey + 1);
  var s = 0x2545F4914F6CDD1D;
  for (var i = 0; i < k.length; i++) {
    s ^= s << 13;
    s ^= s >>> 7;
    s ^= s << 17;
    k[i] = s;
  }
  return k;
}();

/// Index 0-11 of a signed piece code (1..6 White, -1..-6 Black).
int _pIdx(int code) => code > 0 ? code - 1 : 5 - code;

// Transposition-table entry kinds.
const int _ttExact = 0; // score is exact
const int _ttLower = 1; // real score is >= stored (search failed high)
const int _ttUpper = 2; // real score is <= stored (search failed low)

// ------------------------------------------------------------------- search

class _Cand {
  _Cand(this.move, this.score);
  final int move;
  final int score;
}

class _Search {
  /// Square index = row * 8 + col, row 0 = rank 8 (same as ChessArena).
  final Int8List b = Int8List(64);
  final Int8List _kingSq = Int8List(2); // [white, black]

  // Per-ply scratch space, so the search never allocates.
  final List<Int32List> _moves = [
    for (var i = 0; i < _maxPly; i++) Int32List(256),
  ];
  final List<Int32List> _mScore = [
    for (var i = 0; i < _maxPly; i++) Int32List(256),
  ];
  final Int8List _captured = Int8List(_maxPly);
  final Int8List _rightsStack = Int8List(_maxPly); // rights before each move
  int _rights = 0;
  final Int32List _killer0 = Int32List(_maxPly);
  final Int32List _killer1 = Int32List(_maxPly);
  final Int32List _history = Int32List(2 * 64 * 64);

  // Scratch space for pawn evaluation (reused, so _eval never allocates).
  final Int8List _pawnSq = Int8List(16);
  int _pawnCount = 0;
  final Int8List _wMax = Int8List(8); // rearmost white pawn row per file
  final Int8List _bMin = Int8List(8); // rearmost black pawn row per file

  // True in sparse endings (set once per search): a pawn reaching the 7th
  // rank is then searched one ply deeper so a promotion is never missed.
  bool _extendPushes = false;

  // Zobrist hash of the current position, kept up to date by _make/_unmake.
  int _hash = 0;
  final Int64List _hashStack = Int64List(_maxPly); // hash before each move

  // Transposition table (allocated per search in run()).
  int _ttMask = 0;
  Int64List _ttKey = Int64List(0);
  Int16List _ttMove = Int16List(0);
  Int16List _ttScore = Int16List(0);
  Int8List _ttDepth = Int8List(0);
  Int8List _ttFlag = Int8List(0);

  void _initTable(int maxDepth) {
    // Small tables for the shallow levels (gentle on phone memory), 1M entries
    // (~14 MB) only for the deepest ones.
    final size = maxDepth <= 2
        ? 1 << 14
        : (maxDepth <= 4 ? 1 << 17 : (maxDepth <= 6 ? 1 << 19 : 1 << 20));
    _ttMask = size - 1;
    _ttKey = Int64List(size);
    _ttMove = Int16List(size);
    _ttScore = Int16List(size);
    _ttDepth = Int8List(size);
    _ttFlag = Int8List(size);
  }

  int _side = 1; // 1 = White to move, -1 = Black
  int _nodes = 0;

  // Node budget used by [analyze]; inactive (and ignored) for normal play.
  int _nodeLimit = 1 << 40;
  bool _nodeLimitActive = false;
  bool _stopped = false;
  final Stopwatch _clock = Stopwatch();
  int _limitMs = 1000;

  // ---------------------------------------------------------------- setup

  void load(Board board, PieceColor side) {
    for (var r = 0; r < 8; r++) {
      for (var c = 0; c < 8; c++) {
        final p = board[r][c];
        var code = 0;
        if (p != null) {
          code = switch (p.type) {
            PieceType.pawn => 1,
            PieceType.knight => 2,
            PieceType.bishop => 3,
            PieceType.rook => 4,
            PieceType.queen => 5,
            PieceType.king => 6,
          };
          if (p.color == PieceColor.black) code = -code;
          if (code == 6) _kingSq[0] = r * 8 + c;
          if (code == -6) _kingSq[1] = r * 8 + c;
        }
        b[r * 8 + c] = code;
      }
    }
    _side = side == PieceColor.white ? 1 : -1;
    _rights = (hasCastlingRight(board, PieceColor.white, kingside: true) ? 1 : 0) |
        (hasCastlingRight(board, PieceColor.white, kingside: false) ? 2 : 0) |
        (hasCastlingRight(board, PieceColor.black, kingside: true) ? 4 : 0) |
        (hasCastlingRight(board, PieceColor.black, kingside: false) ? 8 : 0);
    _hash = _computeHash();
  }

  int _computeHash() {
    var h = _zKeys[_zCastleOff + _rights];
    for (var sq = 0; sq < 64; sq++) {
      final p = b[sq];
      if (p != 0) h ^= _zKeys[_pIdx(p) * 64 + sq];
    }
    if (_side < 0) h ^= _zKeys[_zSideKey];
    return h;
  }

  Board _toBoard() {
    const types = [
      PieceType.pawn,
      PieceType.pawn,
      PieceType.knight,
      PieceType.bishop,
      PieceType.rook,
      PieceType.queen,
      PieceType.king,
    ];
    return [
      for (var r = 0; r < 8; r++)
        [
          for (var c = 0; c < 8; c++)
            b[r * 8 + c] == 0
                ? null
                : ChessPiece(
                    types[b[r * 8 + c].abs()],
                    b[r * 8 + c] > 0 ? PieceColor.white : PieceColor.black,
                    hasMoved: _movedFlag(r * 8 + c, b[r * 8 + c]),
                  ),
        ],
    ];
  }

  /// `hasMoved` for a king or rook on [sq], derived from the castling rights
  /// bitmask, so [_toBoard] yields the same FEN castling field as the app.
  bool? _movedFlag(int sq, int code) {
    final t = code.abs();
    if (t == 6) return (_rights & (code > 0 ? 3 : 12)) == 0 ? true : null;
    if (t == 4) {
      final bit = switch (sq) { 63 => 1, 56 => 2, 7 => 4, 0 => 8, _ => 0 };
      return bit != 0 && (_rights & bit) == 0 ? true : null;
    }
    return null;
  }

  // ------------------------------------------------------------ attacks

  bool _attacked(int sq, int by) {
    final r = sq >> 3;
    final c = sq & 7;

    // Pawns: a White pawn attacks "up" the board (towards row 0), so the
    // attacker sits one row *below* the target (row + 1); Black the opposite.
    final pr = r + by;
    if (pr >= 0 && pr < 8) {
      if (c > 0 && b[pr * 8 + c - 1] == by) return true;
      if (c < 7 && b[pr * 8 + c + 1] == by) return true;
    }
    for (final t in _knightTo[sq]) {
      if (b[t] == 2 * by) return true;
    }
    for (final t in _kingTo[sq]) {
      if (b[t] == 6 * by) return true;
    }
    final rays = _rays[sq];
    for (var d = 0; d < 8; d++) {
      final line = rays[d];
      for (var i = 0; i < line.length; i++) {
        final p = b[line[i]];
        if (p == 0) continue;
        if (p * by > 0) {
          final t = p.abs();
          if (t == 5 || (d < 4 ? t == 4 : t == 3)) return true;
        }
        break;
      }
    }
    return false;
  }

  bool _inCheck(int side) => _attacked(_kingSq[side > 0 ? 0 : 1], -side);

  // ----------------------------------------------------- move generation

  /// Pseudo-legal moves for [side] into `_moves[ply]`; returns the count.
  /// Move = from | to << 6 | promotesToQueen << 12.
  int _gen(int ply, int side, bool capturesOnly) {
    final mv = _moves[ply];
    final sc = _mScore[ply];
    var n = 0;

    void add(int from, int to, int promo) {
      mv[n] = from | (to << 6) | (promo << 12);
      final victim = b[to].abs();
      final mover = b[from].abs();
      int s;
      if (victim != 0) {
        s = 1000000 + _value[victim] * 10 - mover;
      } else if (promo != 0) {
        s = 900000;
      } else if (mv[n] == _killer0[ply]) {
        s = 800000;
      } else if (mv[n] == _killer1[ply]) {
        s = 790000;
      } else {
        s = _history[((side > 0 ? 0 : 1) * 64 + from) * 64 + to];
      }
      sc[n] = s;
      n++;
    }

    for (var sq = 0; sq < 64; sq++) {
      final p = b[sq];
      if (p == 0 || (p > 0) != (side > 0)) continue;
      final r = sq >> 3;
      final c = sq & 7;

      switch (p.abs()) {
        case 1: // pawn
          final fwd = r - side; // White (side 1) moves towards row 0
          if (fwd < 0 || fwd > 7) break;
          final promo = (fwd == 0 || fwd == 7) ? 1 : 0;
          for (final dc in const [-1, 1]) {
            final nc = c + dc;
            if (nc < 0 || nc > 7) continue;
            final t = b[fwd * 8 + nc];
            if (t != 0 && (t > 0) != (side > 0)) add(sq, fwd * 8 + nc, promo);
          }
          if (b[fwd * 8 + c] == 0) {
            if (!capturesOnly || promo != 0) add(sq, fwd * 8 + c, promo);
            final startRow = side > 0 ? 6 : 1;
            if (!capturesOnly && r == startRow && b[(r - 2 * side) * 8 + c] == 0) {
              add(sq, (r - 2 * side) * 8 + c, 0);
            }
          }
          break;
        case 2: // knight
          for (final t in _knightTo[sq]) {
            final o = b[t];
            if (o == 0 ? !capturesOnly : (o > 0) != (side > 0)) add(sq, t, 0);
          }
          break;
        case 6: // king
          for (final t in _kingTo[sq]) {
            final o = b[t];
            if (o == 0 ? !capturesOnly : (o > 0) != (side > 0)) add(sq, t, 0);
          }
          // Castling: encoded as the king moving two squares. The landing
          // square is checked by the caller's usual "king left in check" test.
          final home = side > 0 ? 60 : 4;
          if (!capturesOnly && sq == home && _rights != 0) {
            final kBit = side > 0 ? 1 : 4;
            final qBit = side > 0 ? 2 : 8;
            if ((_rights & (kBit | qBit)) != 0 && !_attacked(sq, -side)) {
              if ((_rights & kBit) != 0 &&
                  b[home + 1] == 0 &&
                  b[home + 2] == 0 &&
                  b[home + 3] == 4 * side &&
                  !_attacked(home + 1, -side)) {
                add(sq, home + 2, 0);
              }
              if ((_rights & qBit) != 0 &&
                  b[home - 1] == 0 &&
                  b[home - 2] == 0 &&
                  b[home - 3] == 0 &&
                  b[home - 4] == 4 * side &&
                  !_attacked(home - 1, -side)) {
                add(sq, home - 2, 0);
              }
            }
          }
          break;
        default: // bishop, rook, queen
          final t = p.abs();
          final from = t == 4 ? 0 : (t == 3 ? 4 : 0);
          final to = t == 4 ? 4 : 8;
          for (var d = from; d < to; d++) {
            final line = _rays[sq][d];
            for (var i = 0; i < line.length; i++) {
              final target = line[i];
              final o = b[target];
              if (o == 0) {
                if (!capturesOnly) add(sq, target, 0);
              } else {
                if ((o > 0) != (side > 0)) add(sq, target, 0);
                break;
              }
            }
          }
      }
    }
    return n;
  }

  void _make(int m, int ply, int side) {
    final from = m & 63;
    final to = (m >> 6) & 63;
    final piece = b[from];
    final cap = b[to];
    final placed = (m >> 12) & 1 != 0 ? side * 5 : piece;
    _rightsStack[ply] = _rights;
    _hashStack[ply] = _hash;
    _captured[ply] = cap;

    var h = _hash ^
        _zKeys[_pIdx(piece) * 64 + from] ^
        _zKeys[_pIdx(placed) * 64 + to] ^
        _zKeys[_zSideKey];
    if (cap != 0) h ^= _zKeys[_pIdx(cap) * 64 + to];

    b[to] = placed;
    b[from] = 0;
    if (piece.abs() == 6) {
      _kingSq[side > 0 ? 0 : 1] = to;
      // A king never moves two squares sideways except when castling: bring
      // the rook across to the square the king passed over.
      if (to - from == 2) {
        final rook = b[from + 3];
        b[from + 1] = rook;
        b[from + 3] = 0;
        h ^= _zKeys[_pIdx(rook) * 64 + from + 3] ^
            _zKeys[_pIdx(rook) * 64 + from + 1];
      } else if (from - to == 2) {
        final rook = b[from - 4];
        b[from - 1] = rook;
        b[from - 4] = 0;
        h ^= _zKeys[_pIdx(rook) * 64 + from - 4] ^
            _zKeys[_pIdx(rook) * 64 + from - 1];
      }
    }
    if (_rights != 0) {
      final nr = _rights & _rightsMask[from] & _rightsMask[to];
      h ^= _zKeys[_zCastleOff + _rights] ^ _zKeys[_zCastleOff + nr];
      _rights = nr;
    }
    _hash = h;
  }

  void _unmake(int m, int ply, int side) {
    final from = m & 63;
    final to = (m >> 6) & 63;
    final piece = (m >> 12) & 1 != 0 ? side : b[to];
    b[from] = piece;
    b[to] = _captured[ply];
    if (piece.abs() == 6) {
      _kingSq[side > 0 ? 0 : 1] = from;
      if (to - from == 2) {
        b[from + 3] = b[from + 1];
        b[from + 1] = 0;
      } else if (from - to == 2) {
        b[from - 4] = b[from - 1];
        b[from - 1] = 0;
      }
    }
    _rights = _rightsStack[ply];
    _hash = _hashStack[ply];
  }

  /// Moves the side to move can legally play (king not left in check).
  List<int> _legalRootMoves(int side) {
    final n = _gen(0, side, false);
    final out = <int>[];
    for (var i = 0; i < n; i++) {
      final m = _moves[0][i];
      _make(m, 0, side);
      if (!_inCheck(side)) out.add(m);
      _unmake(m, 0, side);
    }
    return out;
  }

  List<(Position, Position)> legalMovePairs() => [
        for (final m in _legalRootMoves(_side))
          (Position((m & 63) >> 3, m & 7), Position(((m >> 6) & 63) >> 3, (m >> 6) & 7)),
      ];

  // ---------------------------------------------------------- evaluation

  /// Static score in centipawns from the point of view of [side].
  int _eval(int side) {
    var score = 0;
    var wKing = 0, bKing = 0;
    var nonPawnMaterial = 0, wNP = 0, bNP = 0;
    var pawns = 0, majors = 0, minors = 0;
    var wBishops = 0, bBishops = 0;

    for (var sq = 0; sq < 64; sq++) {
      final p = b[sq];
      if (p == 0) continue;
      final t = p.abs();
      if (t == 6) {
        if (p > 0) {
          wKing = sq;
        } else {
          bKing = sq;
        }
        continue;
      }
      final v = _value[t];
      if (t == 1) {
        _pawnSq[pawns++] = sq;
      } else {
        nonPawnMaterial += v;
        if (p > 0) {
          wNP += v;
        } else {
          bNP += v;
        }
        if (t >= 4) {
          majors++;
        } else {
          minors++;
        }
        if (t == 3) {
          if (p > 0) {
            wBishops++;
          } else {
            bBishops++;
          }
        }
      }
      if (p > 0) {
        score += v + _pst[t][sq];
      } else {
        // Black: mirror the table vertically.
        score -= v + _pst[t][((7 - (sq >> 3)) << 3) | (sq & 7)];
      }
    }

    // Dead draw: bare kings, or a king and a single minor piece.
    if (pawns == 0 && majors == 0 && minors <= 1) return 0;

    final endgame = nonPawnMaterial <= 2600;
    final kt = endgame ? _kingEndPst : _kingMidPst;
    score += kt[wKing];
    score -= kt[((7 - (bKing >> 3)) << 3) | (bKing & 7)];

    if (wBishops >= 2) score += 30;
    if (bBishops >= 2) score -= 30;

    // Passed-pawn knowledge only matters (and is only worth its cost) in the
    // endgame, so the middlegame search keeps its original speed.
    if (pawns > 0 && endgame) {
      _pawnCount = pawns;
      score += _pawnTerms(wKing, bKing, wNP, bNP, side, endgame);
    }

    return score * side;
  }

  /// Pawn-structure score (White minus Black): passed pawns, king escort and
  /// "cannot be caught" pawns. Without this the engine has no idea that a
  /// far-advanced pawn is worth far more than its 100 centipawns, and drifts
  /// aimlessly in king-and-pawn endings.
  int _pawnTerms(
      int wKing, int bKing, int wNP, int bNP, int side, bool endgame) {
    for (var f = 0; f < 8; f++) {
      _wMax[f] = -1;
      _bMin[f] = 8;
    }
    for (var i = 0; i < _pawnCount; i++) {
      final sq = _pawnSq[i];
      final f = sq & 7, r = sq >> 3;
      if (b[sq] > 0) {
        if (r > _wMax[f]) _wMax[f] = r;
      } else {
        if (r < _bMin[f]) _bMin[f] = r;
      }
    }

    var total = 0;
    for (var i = 0; i < _pawnCount; i++) {
      final sq = _pawnSq[i];
      final f = sq & 7, r = sq >> 3;
      final white = b[sq] > 0;
      final adv = white ? 6 - r : r - 1; // ranks advanced, 0..5
      final lo = f > 0 ? f - 1 : 0;
      final hi = f < 7 ? f + 1 : 7;

      // Passed: no enemy pawn in front of it on its own or a neighbouring file.
      var passed = true;
      for (var ff = lo; ff <= hi; ff++) {
        if (white ? _bMin[ff] < r : _wMax[ff] > r) {
          passed = false;
          break;
        }
      }

      var bonus = 0;
      if (endgame) bonus += adv * 6; // every pawn: keep pushing
      if (passed) {
        var pb = _passedBonus[adv];
        if (endgame) pb += pb >> 1; // passed pawns decide endings
        bonus += pb;

        final ownK = white ? wKing : bKing;
        final oppK = white ? bKing : wKing;

        // The opponent has only a king: can it still catch the pawn?
        if ((white ? bNP : wNP) == 0) {
          final promoRow = white ? 0 : 7;
          var steps = (r - promoRow).abs();
          if (adv == 0) steps--; // a pawn on its start square may jump two
          final kingDist = _kingDist(oppK, promoRow * 8 + f);
          final pawnToMove = (side > 0) == white;
          final ownKRow = ownK >> 3;
          final blockedByOwnKing =
              (ownK & 7) == f && (white ? ownKRow < r : ownKRow > r);
          if (!blockedByOwnKing &&
              (pawnToMove ? steps < kingDist : steps + 1 < kingDist)) {
            // The closer to queening the better, so pushing it beats shuffling
            // the king. Capped so that a pawn on the 7th rank (100 + table +
            // passed bonus + this, about 600 at most) is worth clearly LESS
            // than the queen it is about to become (900+): the engine must
            // never prefer keeping a pawn over actually promoting it.
            bonus += 100 + (7 - steps) * 20;
          }
        }
      }
      total += white ? bonus : -bonus;
    }
    return total;
  }

  // -------------------------------------------------------------- search

  void _checkTime() {
    if (_clock.elapsedMilliseconds >= _limitMs) _stopped = true;
    // Analysis only: a deterministic node budget (see [analyze]).
    if (_nodeLimitActive && _nodes >= _nodeLimit) _stopped = true;
  }

  int _pick(int ply, int from, int n) {
    final sc = _mScore[ply];
    final mv = _moves[ply];
    var best = from;
    for (var j = from + 1; j < n; j++) {
      if (sc[j] > sc[best]) best = j;
    }
    if (best != from) {
      final tm = mv[from];
      mv[from] = mv[best];
      mv[best] = tm;
      final ts = sc[from];
      sc[from] = sc[best];
      sc[best] = ts;
    }
    return mv[from];
  }

  int _quiesce(int alpha, int beta, int ply, int side) {
    if (_stopped) return 0;
    if ((++_nodes & 1023) == 0) _checkTime();

    final stand = _eval(side);
    if (ply >= _maxPly - 2) return stand;
    if (stand >= beta) return stand;
    if (stand > alpha) alpha = stand;

    final n = _gen(ply, side, true);
    for (var i = 0; i < n; i++) {
      final m = _pick(ply, i, n);
      _make(m, ply, side);
      if (_inCheck(side)) {
        _unmake(m, ply, side);
        continue;
      }
      final score = -_quiesce(-beta, -alpha, ply + 1, -side);
      _unmake(m, ply, side);
      if (_stopped) return 0;
      if (score >= beta) return score;
      if (score > alpha) alpha = score;
    }
    return alpha;
  }

  /// True when [side] still has a knight, bishop, rook or queen. Null-move
  /// pruning is skipped otherwise (pawn endings are full of zugzwang).
  bool _hasPieces(int side) {
    for (var sq = 0; sq < 64; sq++) {
      final p = b[sq];
      if (p * side > 0) {
        final t = p.abs();
        if (t >= 2 && t <= 5) return true;
      }
    }
    return false;
  }

  int _negamax(int depth, int alpha, int beta, int ply, int side,
      [bool nullOk = true]) {
    if (_stopped) return 0;
    if ((++_nodes & 1023) == 0) _checkTime();

    final inCheck = _inCheck(side);
    if (inCheck && ply < 60) depth++; // never stop a search while in check
    if (depth <= 0) return _quiesce(alpha, beta, ply, side);
    if (ply >= _maxPly - 2) return _eval(side);

    // ---- transposition table probe
    final origAlpha = alpha;
    final key = _hash;
    final slot = key & _ttMask;
    var ttMove = 0;
    if (_ttKey[slot] == key) {
      ttMove = _ttMove[slot];
      if (_ttDepth[slot] >= depth) {
        var s = _ttScore[slot];
        // Mate scores are stored relative to this node, not the root.
        if (s > _mate - 200) {
          s -= ply;
        } else if (s < -_mate + 200) {
          s += ply;
        }
        final f = _ttFlag[slot];
        if (f == _ttExact) return s;
        if (f == _ttLower && s >= beta) return s;
        if (f == _ttUpper && s <= alpha) return s;
      }
    }

    // ---- null-move pruning: if even passing the turn leaves us at or above
    // beta, a real move would too, so cut this branch off cheaply.
    if (nullOk &&
        !inCheck &&
        depth >= 3 &&
        _hasPieces(side) &&
        _eval(side) >= beta) {
      final saved = _hash;
      _hash ^= _zKeys[_zSideKey];
      final r = depth > 6 ? 3 : 2;
      final score =
          -_negamax(depth - 1 - r, -beta, -beta + 1, ply + 1, -side, false);
      _hash = saved;
      if (_stopped) return 0;
      if (score >= beta) return score >= _mate - 200 ? beta : score;
    }

    final n = _gen(ply, side, false);
    if (ttMove != 0) {
      // Try the table's best move first.
      final mv = _moves[ply];
      final sc = _mScore[ply];
      for (var i = 0; i < n; i++) {
        if (mv[i] == ttMove) {
          sc[i] = 2000000;
          break;
        }
      }
    }

    var legal = 0;
    var best = -_inf;
    var bestMove = 0;
    final sideIdx = side > 0 ? 0 : 1;

    for (var i = 0; i < n; i++) {
      final m = _pick(ply, i, n);
      _make(m, ply, side);
      if (_inCheck(side)) {
        _unmake(m, ply, side);
        continue;
      }
      legal++;
      // A pawn reaching the 7th rank is about to queen: search that line one
      // ply deeper so promotions are never hidden beyond the horizon.
      final pushed = _extendPushes &&
          b[(m >> 6) & 63].abs() == 1 &&
          ((m >> 6) & 63) >> 3 == (side > 0 ? 1 : 6);
      final score = -_negamax(
          pushed ? depth : depth - 1, -beta, -alpha, ply + 1, -side);
      final wasCapture = _captured[ply] != 0;
      _unmake(m, ply, side);
      if (_stopped) return 0;

      if (score > best) {
        best = score;
        bestMove = m;
        if (score > alpha) {
          alpha = score;
          if (alpha >= beta) {
            if (!wasCapture && (m >> 12) & 1 == 0) {
              _killer1[ply] = _killer0[ply];
              _killer0[ply] = m;
              final h = (sideIdx * 64 + (m & 63)) * 64 + ((m >> 6) & 63);
              _history[h] += depth * depth;
              if (_history[h] > 600000) _history[h] = 600000;
            }
            break;
          }
        }
      }
    }

    int flag;
    if (legal == 0) {
      best = inCheck ? -_mate + ply : 0;
      bestMove = 0;
      flag = _ttExact;
    } else if (best <= origAlpha) {
      flag = _ttUpper;
    } else if (best >= beta) {
      flag = _ttLower;
    } else {
      flag = _ttExact;
    }

    // ---- transposition table store (deeper results replace shallower ones)
    if (_ttKey[slot] != key || depth >= _ttDepth[slot]) {
      var s = best;
      if (s > _mate - 200) {
        s += ply;
      } else if (s < -_mate + 200) {
        s -= ply;
      }
      _ttKey[slot] = key;
      _ttMove[slot] = bestMove;
      _ttScore[slot] = s;
      _ttDepth[slot] = depth;
      _ttFlag[slot] = flag;
    }
    return best;
  }

  // ---------------------------------------------------------------- root

  AiMove? run(AiRequest req) {
    load(req.board, req.sideToMove);
    final side = _side;
    final roots = _legalRootMoves(side);
    if (roots.isEmpty) return null;

    AiMove toMove(int m, int score, int depth) => AiMove(
          Position((m & 63) >> 3, m & 7),
          Position(((m >> 6) & 63) >> 3, (m >> 6) & 7),
          score: score,
          depth: depth,
        );

    if (roots.length == 1) return toMove(roots.first, 0, 0);

    final level = req.difficulty;
    final rng = Random(req.seed);
    _initTable(level.maxDepth);
    var pieces = 0;
    for (var sq = 0; sq < 64; sq++) {
      final t = b[sq].abs();
      if (t >= 2 && t <= 5) pieces++;
    }
    _extendPushes = pieces <= 4;

    if (level.randomMoveChance > 0 && rng.nextDouble() < level.randomMoveChance) {
      return toMove(roots[rng.nextInt(roots.length)], 0, 0);
    }

    // Moves that would make this the third occurrence of a position are
    // draws: score them 0 so the engine dodges them when ahead and happily
    // takes them when behind.
    final repeats = <int>{};
    if (req.positionCounts.isNotEmpty) {
      for (final m in roots) {
        _make(m, 0, side);
        final key = boardToFen(_toBoard(), side > 0 ? PieceColor.black : PieceColor.white);
        _unmake(m, 0, side);
        if ((req.positionCounts[key] ?? 0) >= 2) repeats.add(m);
      }
    }

    // Initial ordering: captures / promotions first.
    _gen(0, side, false);
    final order = List<int>.of(roots)
      ..sort((a, c) => _staticOrder(c).compareTo(_staticOrder(a)));

    // Hard time cap. A level with maxThinkMs <= 0 has no limit (depth decides).
    _limitMs = level.maxThinkMs > 0 ? level.maxThinkMs : 1 << 30;
    _clock
      ..reset()
      ..start();
    _stopped = false;
    _nodes = 0;
    _killer0.fillRange(0, _maxPly, 0);
    _killer1.fillRange(0, _maxPly, 0);
    _history.fillRange(0, _history.length, 0);

    final margin = level.mistakeMarginCp;
    List<_Cand>? last;
    var lastDepth = 0;

    for (var depth = 1; depth <= level.maxDepth; depth++) {
      var best = -_inf;
      final cands = <_Cand>[];
      var aborted = false;

      for (final m in order) {
        int score;
        if (repeats.contains(m)) {
          score = 0;
        } else {
          final low = best == -_inf ? -_inf : best - margin - (margin > 0 ? 1 : 0);
          _make(m, 0, side);
          score = -_negamax(depth - 1, -_inf, best == -_inf ? _inf : -low, 1, -side);
          _unmake(m, 0, side);
          if (_stopped) {
            aborted = true;
            break;
          }
          if (best != -_inf && score <= low) continue; // clearly worse
        }
        cands.add(_Cand(m, score));
        if (score > best) best = score;
      }

      if (aborted) {
        // Out of time mid-iteration: trust the last *finished* depth.
        if (last == null && cands.isNotEmpty) {
          last = cands;
        }
        break;
      }

      last = cands.where((c) => c.score >= best - margin).toList();
      lastDepth = depth;

      // Search the best move first next time (better pruning).
      final bestMove = cands.firstWhere((c) => c.score == best).move;
      order
        ..remove(bestMove)
        ..insert(0, bestMove);

      if (best >= _mate - 100) break; // found a forced mate

      // Each extra ply costs roughly 2-4x the previous one. If we have already
      // used ~30% of the budget, the next ply would almost surely run out of
      // time half-way and be thrown away, so stop here and answer now. This is
      // what keeps slow devices responsive; a fast device never gets near it.
      if (_clock.elapsedMilliseconds > _limitMs * 0.3) break;
    }

    if (last == null || last.isEmpty) {
      return toMove(order.first, 0, 0);
    }

    // Several moves can score (almost) the same - e.g. queening now versus
    // queening next move, which the search sees in both lines. Picking at
    // random would let the engine dawdle forever, so break such ties in favour
    // of progress: promote at once, and in a pure king-and-pawns ending push
    // a pawn (the weakest levels keep their random, aimless play).
    var pool = last;
    final promos = pool.where((c) => (c.move >> 12) & 1 != 0).toList();
    if (promos.isNotEmpty) {
      pool = promos;
    } else if (margin <= 25 && _onlyKingsAndPawns()) {
      final pushes = pool.where((c) => b[c.move & 63].abs() == 1).toList();
      if (pushes.isNotEmpty) pool = pushes;
    }
    final choice = pool[rng.nextInt(pool.length)];
    return toMove(choice.move, choice.score, lastDepth);
  }

  // ------------------------------------------------------------- analysis

  /// Material balance in centipawns from [side]'s point of view (no
  /// positional terms).
  int _material(int side) {
    var s = 0;
    for (var sq = 0; sq < 64; sq++) {
      final p = b[sq];
      if (p == 0) continue;
      s += p > 0 ? _value[p] : -_value[-p];
    }
    return s * side;
  }

  /// Captures-only search on material alone: the balance once the obvious
  /// exchanges have been played out. Used to tell a real sacrifice from a
  /// trade. (No stand-pat subtleties while in check: this is a heuristic for
  /// the post-game review, not part of the playing search.)
  int _qMat(int alpha, int beta, int ply, int side) {
    final stand = _material(side);
    if (ply >= _maxPly - 2 || stand >= beta) return stand;
    if (stand > alpha) alpha = stand;
    final n = _gen(ply, side, true);
    for (var i = 0; i < n; i++) {
      final m = _pick(ply, i, n);
      if (b[(m >> 6) & 63].abs() == 6) continue; // never "capture" a king
      _make(m, ply, side);
      if (_inCheck(side)) {
        _unmake(m, ply, side);
        continue;
      }
      final score = -_qMat(-beta, -alpha, ply + 1, -side);
      _unmake(m, ply, side);
      if (score >= beta) return score;
      if (score > alpha) alpha = score;
    }
    return alpha;
  }

  /// The root move that was actually played (0 = none / unknown).
  int _playedRootMove(List<int> roots, AnalysisRequest req) {
    final pf = req.playedFrom;
    final pt = req.playedTo;
    if (pf == null || pt == null) return 0;
    final f = pf.row * 8 + pf.col;
    final t = pt.row * 8 + pt.col;
    for (final m in roots) {
      if ((m & 63) == f && ((m >> 6) & 63) == t) return m;
    }
    return 0;
  }

  /// How the move [played] changed the material balance, after the captures
  /// that obviously follow it, compared with passing (centipawns from the
  /// mover's point of view). 0 when [played] is 0.
  int _materialSwing(int side, int lead, int played) {
    if (played == 0) return 0;
    final baseline = _inCheck(side) ? lead : -_qMat(-_inf, _inf, 0, -side);
    _make(played, 0, side);
    final after = -_qMat(-_inf, _inf, 1, -side);
    _unmake(played, 0, side);
    return after - baseline;
  }

  /// The material facts of a position (no search): the mover's material lead
  /// and the swing of the played move. Used by other engines' reviews, which
  /// still want this app's "did it sacrifice something?" signal.
  ({int lead, int swing}) materialFacts(AnalysisRequest req) {
    load(req.board, req.sideToMove);
    final side = _side;
    final roots = _legalRootMoves(side);
    final lead = _material(side);
    if (roots.isEmpty) return (lead: lead, swing: 0);
    final played = _playedRootMove(roots, req);
    return (lead: lead, swing: _materialSwing(side, lead, played));
  }

  /// Iterative-deepening search of every root move, built for the post-game
  /// review rather than for playing:
  ///
  ///  * it reports the best score, the runner-up's score, and the score of the
  ///    move that was actually played, **all from the same completed depth**;
  ///  * it is bounded by depth and a node budget (never by the clock), so the
  ///    result is identical on a phone and on a PC;
  ///  * every root move is searched with the window (runner-up, +inf), so the
  ///    top two scores are exact while weaker moves are still cut off cheaply.
  RootAnalysis analyze(AnalysisRequest req) {
    load(req.board, req.sideToMove);
    final side = _side;
    final roots = _legalRootMoves(side);
    final lead = _material(side);
    if (roots.isEmpty) {
      return RootAnalysis(
        legalMoves: 0,
        bestScore: _inCheck(side) ? -_mate : 0,
        depth: 0,
        nodes: 0,
        materialLead: lead,
      );
    }

    // Which root move is the one that was played (0 = none / unknown)?
    final played = _playedRootMove(roots, req);

    _initTable(req.maxDepth);
    var pieces = 0;
    for (var sq = 0; sq < 64; sq++) {
      final t = b[sq].abs();
      if (t >= 2 && t <= 5) pieces++;
    }
    _extendPushes = pieces <= 4;

    // Did the played move give up (or win) material, compared with passing?
    final swing = _materialSwing(side, lead, played);

    final order = List<int>.of(roots)
      ..sort((a, c) => _staticOrder(c).compareTo(_staticOrder(a)));

    _limitMs = 1 << 30;
    _nodeLimit = req.maxNodes;
    _clock
      ..reset()
      ..start();
    _stopped = false;
    _nodes = 0;
    _killer0.fillRange(0, _maxPly, 0);
    _killer1.fillRange(0, _maxPly, 0);
    _history.fillRange(0, _history.length, 0);

    RootAnalysis? last;

    for (var depth = 1; depth <= req.maxDepth; depth++) {
      // Depths 1 and 2 are always completed so there is always a result.
      _nodeLimitActive = depth > 2;

      var best = -_inf;
      var second = -_inf;
      var bestMove = 0;
      var secondMove = 0;
      var playedScore = 0;
      var playedExact = false;
      var aborted = false;

      for (final m in order) {
        final alpha = second; // only a score above the runner-up matters
        _make(m, 0, side);
        final score = -_negamax(depth - 1, -_inf, -alpha, 1, -side);
        _unmake(m, 0, side);
        if (_stopped) {
          aborted = true;
          break;
        }
        // A score above [alpha] is exact; otherwise it is just an upper bound.
        if (m == played) {
          playedScore = score;
          playedExact = score > alpha;
        }
        if (score > best) {
          second = best;
          secondMove = bestMove;
          best = score;
          bestMove = m;
        } else if (score > second) {
          second = score;
          secondMove = m;
        }
      }

      // The played move ranked below the top two: its score is only a bound,
      // so search it again with a full window for an exact value.
      if (!aborted && played != 0 && !playedExact) {
        _make(played, 0, side);
        final s = -_negamax(depth - 1, -_inf, _inf, 1, -side);
        _unmake(played, 0, side);
        if (_stopped) {
          aborted = true;
        } else {
          playedScore = s;
          playedExact = true;
        }
      }

      // Out of budget part-way through this depth: keep the previous one.
      if (aborted) break;

      last = RootAnalysis(
        legalMoves: roots.length,
        bestScore: best,
        bestFrom: Position((bestMove & 63) >> 3, bestMove & 7),
        bestTo: Position(((bestMove >> 6) & 63) >> 3, (bestMove >> 6) & 7),
        secondScore: second > -_inf ? second : null,
        playedScore: played == 0 ? null : playedScore,
        materialSwing: swing,
        materialLead: lead,
        depth: depth,
        nodes: _nodes,
      );

      // Best move first (then the runner-up) makes the next depth prune better.
      order.remove(bestMove);
      order.insert(0, bestMove);
      if (secondMove != 0) {
        order.remove(secondMove);
        order.insert(1, secondMove);
      }

      // A forced mate (either way) cannot be improved by searching deeper.
      if (best.abs() >= _mate - 100) break;
    }
    _nodeLimitActive = false;

    if (last != null) return last;

    // Cannot happen (depths 1-2 always finish), but never return nothing.
    final first = order.first;
    return RootAnalysis(
      legalMoves: roots.length,
      bestScore: _eval(side),
      bestFrom: Position((first & 63) >> 3, first & 7),
      bestTo: Position(((first >> 6) & 63) >> 3, (first >> 6) & 7),
      materialSwing: swing,
      materialLead: lead,
      depth: 0,
      nodes: _nodes,
    );
  }

  /// True when only kings and pawns are left on the board.
  bool _onlyKingsAndPawns() {
    for (var sq = 0; sq < 64; sq++) {
      final t = b[sq].abs();
      if (t >= 2 && t <= 5) return false;
    }
    return true;
  }

  int _staticOrder(int m) {
    final to = (m >> 6) & 63;
    final victim = b[to].abs();
    final mover = b[m & 63].abs();
    var s = 0;
    if (victim != 0) s += 1000 + _value[victim] * 10 - mover;
    if ((m >> 12) & 1 != 0) s += 900;
    return s;
  }
}