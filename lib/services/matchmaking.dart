/// One waiting game in the Quick Start queue.
class QueueEntry {
  const QueueEntry({
    required this.id,
    required this.hostName,
    required this.createdAt,
    required this.heartbeatAt,
  });

  final String id;
  final String hostName;

  /// Server time the room was created; null while the write is still pending.
  final DateTime? createdAt;

  /// Server time of the host's last "still searching" ping; null while pending.
  final DateTime? heartbeatAt;
}

/// How often a searching client refreshes its heartbeat.
const Duration queueHeartbeatEvery = Duration(seconds: 8);

/// A queue entry whose heartbeat is older than this (relative to ours) is
/// treated as abandoned, e.g. the app was killed while searching.
const Duration queueStaleAfter = Duration(seconds: 30);

/// Picks the opponent [me] should join, or null when [me] should keep waiting.
///
/// Two players who search at the same moment both create a room. To make sure
/// they end up together instead of each waiting forever, the *newer* room
/// always joins the *older* one, so exactly one side acts. Rooms are ordered
/// by creation time with the room id as tie-breaker.
///
/// Freshness is judged against [me]'s own server-side heartbeat, so a skewed
/// device clock cannot make live rooms look stale.
QueueEntry? pickOpponent({
  required QueueEntry me,
  required String myName,
  required List<QueueEntry> queue,
}) {
  final myCreated = me.createdAt;
  final myBeat = me.heartbeatAt;
  if (myCreated == null || myBeat == null) return null; // not confirmed yet

  QueueEntry? best;
  for (final e in queue) {
    if (e.id == me.id) continue;
    // Same display name would make both players look like "White" in-game.
    if (e.hostName == myName) continue;
    final created = e.createdAt;
    final beat = e.heartbeatAt;
    if (created == null || beat == null) continue;
    if (myBeat.difference(beat) > queueStaleAfter) continue;

    final older = created.isBefore(myCreated) ||
        (created.isAtSameMomentAs(myCreated) && e.id.compareTo(me.id) < 0);
    if (!older) continue;

    if (best == null ||
        created.isBefore(best.createdAt!) ||
        (created.isAtSameMomentAs(best.createdAt!) &&
            e.id.compareTo(best.id) < 0)) {
      best = e;
    }
  }
  return best;
}
