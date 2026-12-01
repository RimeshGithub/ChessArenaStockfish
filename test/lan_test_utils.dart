import 'dart:async';

/// Polls [condition] every few milliseconds until it holds; fails the test
/// with [what] if it doesn't within [timeout]. Real time, for socket tests.
Future<void> waitUntil(
  bool Function() condition, {
  String what = 'condition',
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      throw StateError('Timed out after $timeout waiting for: $what');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// A UDP port unlikely to clash between test runs.
int testUdpPort(int offset) => 47000 + (DateTime.now().millisecondsSinceEpoch % 1000) + offset * 7;
