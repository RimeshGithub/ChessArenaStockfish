import 'package:flutter_test/flutter_test.dart';

import 'package:chess_arena/ai/ai_engine.dart';

void main() {
  group('AiDifficulty (levels 1-10)', () {
    test('there are exactly ten levels, numbered 1 to 10', () {
      expect(AiDifficulty.values.length, equals(10));
      expect(AiDifficulty.values.map((d) => d.number).toList(),
          equals([1, 2, 3, 4, 5, 6, 7, 8, 9, 10]));
      expect(AiDifficulty.level1.label, equals('Level 1'));
      expect(AiDifficulty.level10.label, equals('Level 10'));
    });

    test('built-in engine settings never get weaker as the level rises', () {
      final v = AiDifficulty.values;
      for (var i = 1; i < v.length; i++) {
        expect(v[i].maxDepth >= v[i - 1].maxDepth, isTrue);
        expect(v[i].maxThinkMs >= v[i - 1].maxThinkMs, isTrue);
        expect(v[i].mistakeMarginCp <= v[i - 1].mistakeMarginCp, isTrue);
        expect(v[i].randomMoveChance <= v[i - 1].randomMoveChance, isTrue);
      }
    });

    test('old saved names map onto the new levels', () {
      expect(AiDifficulty.fromSaved('level7'), equals(AiDifficulty.level7));
      expect(AiDifficulty.fromSaved('beginner'), equals(AiDifficulty.level1));
      expect(AiDifficulty.fromSaved('easy'), equals(AiDifficulty.level3));
      expect(AiDifficulty.fromSaved('medium'), equals(AiDifficulty.level5));
      expect(AiDifficulty.fromSaved('hard'), equals(AiDifficulty.level8));
      expect(AiDifficulty.fromSaved('expert'), equals(AiDifficulty.level10));
      expect(AiDifficulty.fromSaved('nonsense'), isNull);
      expect(AiDifficulty.fromSaved(null), isNull);
    });
  });
}
