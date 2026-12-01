/// Time controls for timed chess ("5+3" = 5 minutes each, 3 s added per move).
///
/// An untimed (classical) game is represented by a `null` [TimeControl]
/// everywhere in the app, so existing untimed code paths stay untouched.
enum TimeCategory {
  bullet('Bullet'),
  blitz('Blitz'),
  rapid('Rapid'),
  classical('Classical');

  const TimeCategory(this.label);
  final String label;
}

class TimeControl {
  const TimeControl({required this.initialMs, this.incrementMs = 0});

  /// Convenience for the usual "minutes + seconds increment" notation.
  const TimeControl.minutes(int minutes, [int incrementSeconds = 0])
      : initialMs = minutes * 60000,
        incrementMs = incrementSeconds * 1000;

  /// Time each side starts with.
  final int initialMs;

  /// Time added to a player's clock after each move they complete (Fischer).
  final int incrementMs;

  // Limits shared by the UI, Firestore rules and validation.
  static const int minInitialMs = 10 * 1000;
  static const int maxInitialMs = 3 * 60 * 60 * 1000;
  static const int maxIncrementMs = 3 * 60 * 1000;
  static const int customMaxMinutes = 180;
  static const int customMaxIncrementSeconds = 60;

  // ------------------------------------------------------------- presets

  static const bullet1 = TimeControl.minutes(1, 0);
  static const bullet2 = TimeControl.minutes(2, 1);
  static const blitz3 = TimeControl.minutes(3, 0);
  static const blitz5 = TimeControl.minutes(5, 0);
  static const rapid10 = TimeControl.minutes(10, 0);
  static const rapid15 = TimeControl.minutes(15, 10);

  static const presets = <TimeCategory, List<TimeControl>>{
    TimeCategory.bullet: [bullet1, bullet2],
    TimeCategory.blitz: [blitz3, blitz5],
    TimeCategory.rapid: [rapid10, rapid15],
  };

  static List<TimeControl> get allPresets =>
      [for (final l in presets.values) ...l];

  bool get isPreset => allPresets.contains(this);

  // ------------------------------------------------------------ derived

  bool get isValid =>
      initialMs >= minInitialMs &&
      initialMs <= maxInitialMs &&
      incrementMs >= 0 &&
      incrementMs <= maxIncrementMs;

  /// Same estimate lichess uses: base time + 40 moves of increment.
  TimeCategory get category {
    final estimatedSeconds = initialMs ~/ 1000 + 40 * (incrementMs ~/ 1000);
    if (estimatedSeconds < 180) return TimeCategory.bullet;
    if (estimatedSeconds < 480) return TimeCategory.blitz;
    if (estimatedSeconds < 1500) return TimeCategory.rapid;
    return TimeCategory.classical;
  }

  /// "5+0", "15+10"; sub-minute starts read "30s+0".
  String get label {
    final inc = incrementMs ~/ 1000;
    return initialMs % 60000 == 0
        ? '${initialMs ~/ 60000}+$inc'
        : '${initialMs ~/ 1000}s+$inc';
  }

  /// "Blitz · 5+0"
  String get fullLabel => '${category.label} · $label';

  // ------------------------------------------------------- serialization

  Map<String, dynamic> toMap() => {
        'time_initial_ms': initialMs,
        'time_increment_ms': incrementMs,
      };

  /// Null when [map] describes an untimed game (or holds invalid data).
  static TimeControl? fromMap(Map<String, dynamic> map) {
    final initial = (map['time_initial_ms'] as num?)?.toInt();
    if (initial == null) return null;
    final tc = TimeControl(
      initialMs: initial,
      incrementMs: (map['time_increment_ms'] as num?)?.toInt() ?? 0,
    );
    return tc.isValid ? tc : null;
  }

  /// Compact string for preferences: "300000:0".
  String encode() => '$initialMs:$incrementMs';

  static TimeControl? decode(String? s) {
    if (s == null) return null;
    final parts = s.split(':');
    if (parts.length != 2) return null;
    final a = int.tryParse(parts[0]);
    final b = int.tryParse(parts[1]);
    if (a == null || b == null) return null;
    final tc = TimeControl(initialMs: a, incrementMs: b);
    return tc.isValid ? tc : null;
  }

  @override
  bool operator ==(Object other) =>
      other is TimeControl &&
      other.initialMs == initialMs &&
      other.incrementMs == incrementMs;

  @override
  int get hashCode => Object.hash(initialMs, incrementMs);

  @override
  String toString() => 'TimeControl($label)';
}

/// Formats a clock reading: "5:00", "0:42", "1:02:03"; below ten seconds it
/// shows tenths ("9.4"). Rounds up so a live clock never shows 0 early.
String formatClockTime(int ms) {
  final v = ms < 0 ? 0 : ms;
  if (v < 10000) {
    final tenths = (v + 99) ~/ 100;
    return '${tenths ~/ 10}.${tenths % 10}';
  }
  final total = (v + 999) ~/ 1000;
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  final ss = s.toString().padLeft(2, '0');
  if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:$ss';
  return '$m:$ss';
}
