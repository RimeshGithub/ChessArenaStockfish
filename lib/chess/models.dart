/// Core chess data types.
enum PieceType { pawn, rook, knight, bishop, queen, king }

enum PieceColor {
  white,
  black;

  PieceColor get opposite =>
      this == PieceColor.white ? PieceColor.black : PieceColor.white;

  String get label => this == PieceColor.white ? 'White' : 'Black';

  static PieceColor parse(String value) =>
      value == 'black' ? PieceColor.black : PieceColor.white;
}

class ChessPiece {
  final PieceType type;
  final PieceColor color;

  /// Only tracked for kings and rooks, where it decides castling rights.
  /// `true` means the piece has moved; `null` / `false` mean it has not.
  final bool? hasMoved;

  const ChessPiece(this.type, this.color, {this.hasMoved});

  ChessPiece copyWith({PieceType? type, bool? hasMoved}) => ChessPiece(
        type ?? this.type,
        color,
        hasMoved: hasMoved ?? this.hasMoved,
      );

  factory ChessPiece.fromJson(Map<String, dynamic> json) => ChessPiece(
        PieceType.values.firstWhere((t) => t.name == json['type']),
        PieceColor.parse(json['color'] as String),
        hasMoved: json['hasMoved'] as bool?,
      );

  Map<String, dynamic> toJson() => {
        'type': type.name,
        'color': color.name,
        if (hasMoved != null) 'hasMoved': hasMoved,
      };
}

class Position {
  final int row;
  final int col;

  const Position(this.row, this.col);

  @override
  bool operator ==(Object other) =>
      other is Position && other.row == row && other.col == col;

  @override
  int get hashCode => row * 8 + col;

  @override
  String toString() => 'Position($row, $col)';
}

typedef Board = List<List<ChessPiece?>>;

Board copyBoard(Board board) => [for (final r in board) List<ChessPiece?>.of(r)];

const _typeCodes = {
  PieceType.pawn: 'P',
  PieceType.rook: 'R',
  PieceType.knight: 'N',
  PieceType.bishop: 'B',
  PieceType.queen: 'Q',
  PieceType.king: 'K',
};

/// Firestore does not allow arrays nested inside arrays, so the board is
/// stored as a flat list of 64 strings (row-major, a8 first): '' for an empty
/// square, otherwise colour + piece code, e.g. 'wP', 'bK'. A king or rook that
/// has already moved gets a trailing 'm' ('wKm'), which is how castling rights
/// survive the round trip through Firestore. Readers that only look at the
/// first two characters still understand the string.
List<String> boardToJson(Board board) => [
      for (final r in board)
        for (final p in r)
          p == null
              ? ''
              : '${p.color == PieceColor.white ? 'w' : 'b'}${_typeCodes[p.type]}'
                  '${p.hasMoved == true ? 'm' : ''}',
    ];

Board boardFromJson(dynamic json) {
  final flat = (json as List<dynamic>).cast<String>();
  PieceType typeOf(String c) =>
      _typeCodes.entries.firstWhere((e) => e.value == c).key;
  return [
    for (var r = 0; r < 8; r++)
      [
        for (var c = 0; c < 8; c++)
          flat[r * 8 + c].isEmpty
              ? null
              : ChessPiece(
                  typeOf(flat[r * 8 + c][1]),
                  flat[r * 8 + c][0] == 'w'
                      ? PieceColor.white
                      : PieceColor.black,
                  hasMoved: flat[r * 8 + c].length > 2 &&
                          flat[r * 8 + c][2] == 'm'
                      ? true
                      : null,
                ),
      ],
  ];
}
