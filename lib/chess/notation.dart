import 'models.dart';

const _files = ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h'];

String positionToAlgebraic(Position p) => '${_files[p.col]}${8 - p.row}';

Position algebraicToPosition(String s) =>
    Position(8 - int.parse(s[1]), _files.indexOf(s[0]));
