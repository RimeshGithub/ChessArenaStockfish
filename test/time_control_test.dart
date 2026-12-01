import 'package:chess_arena/chess/time_control.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TimeControl', () {
    test('presets cover bullet, blitz and rapid with the right values', () {
      expect(TimeControl.bullet1.label, equals('1+0'));
      expect(TimeControl.bullet2.label, equals('2+1'));
      expect(TimeControl.blitz3.label, equals('3+0'));
      expect(TimeControl.blitz5.label, equals('5+0'));
      expect(TimeControl.rapid10.label, equals('10+0'));
      expect(TimeControl.rapid15.label, equals('15+10'));
      expect(TimeControl.rapid15.initialMs, equals(15 * 60 * 1000));
      expect(TimeControl.rapid15.incrementMs, equals(10 * 1000));
      expect(TimeControl.allPresets.length, equals(6));
    });

    test('categories', () {
      expect(TimeControl.bullet1.category, equals(TimeCategory.bullet));
      expect(TimeControl.bullet2.category, equals(TimeCategory.bullet));
      expect(TimeControl.blitz3.category, equals(TimeCategory.blitz));
      expect(TimeControl.blitz5.category, equals(TimeCategory.blitz));
      expect(TimeControl.rapid10.category, equals(TimeCategory.rapid));
      expect(TimeControl.rapid15.category, equals(TimeCategory.rapid));
      expect(const TimeControl.minutes(60).category,
          equals(TimeCategory.classical));
      expect(TimeControl.blitz5.fullLabel, equals('Blitz · 5+0'));
    });

    test('equality is by value and presets are recognised', () {
      expect(const TimeControl.minutes(5), equals(TimeControl.blitz5));
      expect(TimeControl.blitz5.isPreset, isTrue);
      expect(const TimeControl.minutes(7, 2).isPreset, isFalse);
    });

    test('validity limits', () {
      expect(const TimeControl.minutes(7, 2).isValid, isTrue);
      expect(const TimeControl(initialMs: 5000).isValid, isFalse);
      expect(const TimeControl.minutes(181).isValid, isFalse);
      expect(const TimeControl(initialMs: 60000, incrementMs: -1).isValid,
          isFalse);
      expect(const TimeControl.minutes(5, 181).isValid, isFalse);
    });

    test('map round trip; untimed and invalid data give null', () {
      final map = TimeControl.rapid15.toMap();
      expect(TimeControl.fromMap(map), equals(TimeControl.rapid15));
      expect(TimeControl.fromMap({'time_initial_ms': null}), isNull);
      expect(TimeControl.fromMap(<String, dynamic>{}), isNull);
      expect(TimeControl.fromMap({'time_initial_ms': 5}), isNull);
    });

    test('preference encoding round trip', () {
      expect(TimeControl.decode(TimeControl.bullet2.encode()),
          equals(TimeControl.bullet2));
      expect(TimeControl.decode('none'), isNull);
      expect(TimeControl.decode(null), isNull);
      expect(TimeControl.decode('abc:def'), isNull);
    });
  });

  group('formatClockTime', () {
    test('minutes and seconds', () {
      expect(formatClockTime(300000), equals('5:00'));
      expect(formatClockTime(599000), equals('9:59'));
      expect(formatClockTime(42000), equals('0:42'));
      expect(formatClockTime(10000), equals('0:10'));
    });

    test('rounds up so a live clock never shows zero early', () {
      expect(formatClockTime(59001), equals('1:00'));
      expect(formatClockTime(10001), equals('0:11'));
    });

    test('tenths below ten seconds', () {
      expect(formatClockTime(9400), equals('9.4'));
      expect(formatClockTime(950), equals('1.0'));
      expect(formatClockTime(1), equals('0.1'));
      expect(formatClockTime(0), equals('0.0'));
      expect(formatClockTime(-50), equals('0.0'));
    });

    test('hours', () {
      expect(formatClockTime(3600000), equals('1:00:00'));
      expect(formatClockTime(3723000), equals('1:02:03'));
    });
  });
}
