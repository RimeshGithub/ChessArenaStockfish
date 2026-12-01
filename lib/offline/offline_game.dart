import '../chess/dartchess_bridge.dart' show boardToFen;
import '../chess/initial_board.dart';
import '../chess/models.dart';
import '../chess/move_validation.dart';

/// Why a game ended.
enum GameEnd {
  checkmate,
  stalemate,
  insufficientMaterial,
  threefoldRepetition,
  fiftyMoveRule;

  bool get isDraw => this != checkmate;
}

/// One played move (kept free of Firebase types so this file is pure Dart).
class OfflineMove {
  const OfflineMove({
    required this.color,
    required this.from,
    required this.to,
    required this.piece,
    required this.captured,
    required this.isCheck,
    required this.isCheckmate,
    this.promotion,
  });

  final PieceColor color;
  final Position from;
  final Position to;
  final PieceType piece;
  final PieceType? captured;
  final bool isCheck;
  final bool isCheckmate;

  /// What the pawn was promoted to, or null if this wasn't a promotion.
  final PieceType? promotion;

  /// True for castling (the king moved two files).
  bool get isCastling =>
      piece == PieceType.king && (to.col - from.col).abs() == 2;

  /// True for kingside castling (O-O); false for queenside (O-O-O) or when
  /// this wasn't a castling move.
  bool get isKingsideCastling => isCastling && to.col > from.col;
}

class _Snapshot {
  _Snapshot(this.board, this.turn, this.halfmoveClock, this.lastFrom, this.lastTo);
  final Board board;
  final PieceColor turn;
  final int halfmoveClock;
  final Position? lastFrom;
  final Position? lastTo;
}

/// A complete local game: legal-move enforcement, check / checkmate /
/// stalemate, the automatic draw rules, and unlimited undo.
///
/// It reuses ChessArena's own rules (`move_validation.dart`) — the same ones
/// multiplayer uses — and adds the draw rules multiplayer doesn't track:
/// insufficient material, threefold repetition and the fifty-move rule.
class OfflineGame {
  OfflineGame() {
    _board = createInitialBoard();
    _startBoard = copyBoard(_board);
    _turn = PieceColor.white;
    _recordPosition();
  }

  /// Starts from an arbitrary position (tests, future "set up position").
  OfflineGame.fromPosition(
    Board board,
    PieceColor turn, {
    int halfmoveClock = 0,
  }) {
    _board = copyBoard(board);
    _startBoard = copyBoard(board);
    _startTurn = turn;
    _turn = turn;
    _halfmoveClock = halfmoveClock;
    _recordPosition();
    _evaluate(lastMoveGaveCheck: false);
  }

  late Board _board;
  late Board _startBoard;
  PieceColor _startTurn = PieceColor.white;
  late PieceColor _turn;
  int _halfmoveClock = 0; // plies since the last capture or pawn move
  Position? _lastFrom;
  Position? _lastTo;
  GameEnd? _end;
  PieceColor? _winner;

  final List<OfflineMove> _moves = [];
  final List<_Snapshot> _history = [];
  final Map<String, int> _counts = {};

  // --------------------------------------------------------------- state

  Board get board => _board;
  PieceColor get turn => _turn;

  /// The position the game began from (for replaying / analysing it).
  Board get startBoard => _startBoard;
  PieceColor get startTurn => _startTurn;
  List<OfflineMove> get moves => List.unmodifiable(_moves);
  Position? get lastFrom => _lastFrom;
  Position? get lastTo => _lastTo;
  GameEnd? get end => _end;
  bool get isOver => _end != null;

  /// The winning colour, or null for a draw / game in progress.
  PieceColor? get winner => _winner;

  bool get isCheck => isKingInCheck(_board, _turn);

  /// King to highlight (in check or checkmated), if any.
  Position? get checkedKing =>
      (isCheck || _end == GameEnd.checkmate) ? findKing(_board, _turn) : null;

  /// How often each position has occurred so far (for repetition handling).
  Map<String, int> get positionCounts => Map.unmodifiable(_counts);

  int get halfmoveClock => _halfmoveClock;

  // --------------------------------------------------------------- moves

  /// Plays [from] → [to] for the side to move if (and only if) it is legal.
  /// A pawn reaching the last rank becomes [promotion] (queen by default; it
  /// must be a queen, rook, bishop or knight) — ignored for other moves.
  /// Castling is played as the king moving two squares towards the rook.
  bool tryMove(
    Position from,
    Position to, {
    PieceType promotion = PieceType.queen,
  }) {
    if (isOver) return false;
    final piece = _board[from.row][from.col];
    if (piece == null || piece.color != _turn) return false;
    if (!getLegalMoves(_board, from, _turn).contains(to)) return false;
    if (!kPromotionPieces.contains(promotion)) return false;
    final promoted = isPromotionMove(_board, from, to);

    _history.add(_Snapshot(_board, _turn, _halfmoveClock, _lastFrom, _lastTo));

    final captured = _board[to.row][to.col];
    final next = applyMove(_board, from, to, promotion: promotion);

    final mover = _turn;
    _board = next;
    _turn = mover.opposite;
    _lastFrom = from;
    _lastTo = to;
    _halfmoveClock =
        (piece.type == PieceType.pawn || captured != null) ? 0 : _halfmoveClock + 1;
    _recordPosition();

    final gaveCheck = isKingInCheck(_board, _turn);
    _evaluate(lastMoveGaveCheck: gaveCheck);

    _moves.add(OfflineMove(
      color: mover,
      from: from,
      to: to,
      piece: piece.type,
      captured: captured?.type,
      isCheck: gaveCheck,
      isCheckmate: _end == GameEnd.checkmate,
      promotion: promoted ? promotion : null,
    ));
    return true;
  }

  /// Takes back the last move. Returns false if there is nothing to undo.
  bool undoPly() {
    if (_history.isEmpty) return false;
    _unrecordPosition();
    final s = _history.removeLast();
    _moves.removeLast();
    _board = s.board;
    _turn = s.turn;
    _halfmoveClock = s.halfmoveClock;
    _lastFrom = s.lastFrom;
    _lastTo = s.lastTo;
    _end = null;
    _winner = null;
    return true;
  }

  // ------------------------------------------------------------- internals

  String get _key => boardToFen(_board, _turn);

  void _recordPosition() => _counts[_key] = (_counts[_key] ?? 0) + 1;

  void _unrecordPosition() {
    final k = _key;
    final n = (_counts[k] ?? 1) - 1;
    if (n <= 0) {
      _counts.remove(k);
    } else {
      _counts[k] = n;
    }
  }

  void _evaluate({required bool lastMoveGaveCheck}) {
    _end = null;
    _winner = null;
    if (isCheckmate(_board, _turn)) {
      _end = GameEnd.checkmate;
      _winner = _turn.opposite;
    } else if (isStalemate(_board, _turn)) {
      _end = GameEnd.stalemate;
    } else if (isInsufficientMaterial(_board)) {
      _end = GameEnd.insufficientMaterial;
    } else if ((_counts[_key] ?? 0) >= 3) {
      _end = GameEnd.threefoldRepetition;
    } else if (_halfmoveClock >= 100) {
      _end = GameEnd.fiftyMoveRule;
    }
  }
}

/// True when neither side can possibly deliver checkmate: bare kings, a king
/// and a single minor piece against a bare king, or kings with one bishop
/// each on squares of the same colour.
bool isInsufficientMaterial(Board board) {
  final minors = <(PieceType, PieceColor, int)>[]; // type, colour, square colour
  for (var r = 0; r < 8; r++) {
    for (var c = 0; c < 8; c++) {
      final p = board[r][c];
      if (p == null || p.type == PieceType.king) continue;
      if (p.type == PieceType.knight || p.type == PieceType.bishop) {
        minors.add((p.type, p.color, (r + c) % 2));
      } else {
        return false; // a pawn, rook or queen can still mate
      }
    }
  }
  if (minors.length <= 1) return true;
  if (minors.length == 2 &&
      minors.every((m) => m.$1 == PieceType.bishop) &&
      minors[0].$2 != minors[1].$2 &&
      minors[0].$3 == minors[1].$3) {
    return true;
  }
  return false;
}
