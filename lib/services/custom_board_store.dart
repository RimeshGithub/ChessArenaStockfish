import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../chess/models.dart';

/// A named, saved custom starting position.
class CustomBoard {
  CustomBoard({
    required this.id,
    required this.name,
    required this.cells,
    required this.updatedAt,
  });

  /// New board with a fresh id.
  factory CustomBoard.create(String name, Board board) => CustomBoard(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        name: name.trim(),
        cells: boardToJson(board),
        updatedAt: DateTime.now(),
      );

  final String id;
  final String name;

  /// 64 strings, row-major from a8 ('' empty, 'wK', 'bP', ...): see
  /// [boardToJson].
  final List<String> cells;
  final DateTime updatedAt;

  Board get board => boardFromJson(cells);

  int get pieceCount => cells.where((c) => c.isNotEmpty).length;

  CustomBoard copyWith({String? name, Board? board}) => CustomBoard(
        id: id,
        name: (name ?? this.name).trim(),
        cells: board == null ? cells : boardToJson(board),
        updatedAt: DateTime.now(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'cells': cells,
        'updated_at': updatedAt.millisecondsSinceEpoch,
      };

  /// Null when the stored entry is malformed (it is skipped, not fatal).
  static CustomBoard? tryFromJson(Object? json) {
    try {
      final m = json as Map<String, dynamic>;
      final cells = (m['cells'] as List<dynamic>).cast<String>();
      if (cells.length != 64) return null;
      boardFromJson(cells); // throws if a code is unknown
      return CustomBoard(
        id: m['id'] as String,
        name: m['name'] as String,
        cells: cells,
        updatedAt:
            DateTime.fromMillisecondsSinceEpoch((m['updated_at'] as num).toInt()),
      );
    } catch (_) {
      return null;
    }
  }
}

/// Saved custom boards, kept on this device in SharedPreferences.
class CustomBoardStore {
  static const _key = 'custom_boards_v1';

  static Future<List<CustomBoard>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null) return [];
      final list = (jsonDecode(raw) as List<dynamic>)
          .map(CustomBoard.tryFromJson)
          .whereType<CustomBoard>()
          .toList();
      list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return list;
    } catch (_) {
      return [];
    }
  }

  static Future<void> _write(List<CustomBoard> boards) async {
    final prefs = await SharedPreferences.getInstance();
    final ok = await prefs.setString(
        _key, jsonEncode([for (final b in boards) b.toJson()]));
    if (!ok) throw StateError('Could not write custom boards');
  }

  /// Adds [board], or replaces the saved board with the same id.
  static Future<void> save(CustomBoard board) async {
    final all = await load();
    final i = all.indexWhere((b) => b.id == board.id);
    if (i >= 0) {
      all[i] = board;
    } else {
      all.add(board);
    }
    await _write(all);
  }

  static Future<void> delete(String id) async {
    final all = await load();
    all.removeWhere((b) => b.id == id);
    await _write(all);
  }
}
