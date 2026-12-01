import 'dart:convert';

import '../chess/models.dart';
import '../chess/move_validation.dart' show kPromotionPieces;
import '../chess/notation.dart';
import '../chess/time_control.dart';

/// Wire format shared by every device that plays ChessArena over Wi-Fi or a
/// hotspot. Pure Dart: no Flutter, no Firebase, no internet.
///
/// * **Discovery** — the host broadcasts a small JSON "beacon" over UDP once
///   a second; devices that are looking for a game list the beacons they hear.
/// * **Game** — the two players then talk over one TCP connection. Every
///   message is a single line of JSON (`{"t": "...", ...}` + `\n`).

/// Identifies ChessArena beacons, so other software on the port is ignored.
const String kLanAppId = 'chessarena-lan';

/// Bumped whenever the messages change in a way old versions can't read.
const int kLanProtocolVersion = 1;

/// UDP port the host announces its room on (and joiners listen on).
const int kLanDiscoveryPort = 45871;

/// TCP port the host accepts the opponent on (falls back to a free port if it
/// is taken; the real port is always part of the beacon).
const int kLanGamePort = 45872;

/// How often a waiting host announces its room.
const Duration kLanBeaconInterval = Duration(seconds: 1);

/// A room disappears from the list after this long without a beacon.
const Duration kLanRoomExpiry = Duration(seconds: 4);

/// A connection sends a ping this often, and is considered dead when nothing
/// at all has arrived for [kLanPeerTimeout] (a switched-off Wi-Fi never
/// closes a TCP socket by itself).
const Duration kLanHeartbeatInterval = Duration(seconds: 2);
const Duration kLanPeerTimeout = Duration(seconds: 7);

/// After a connection drops mid-game both sides wait this long for the other
/// to come back before the game is given up.
const Duration kLanReconnectWindow = Duration(seconds: 30);

/// A single message may not be longer than this (a hostile or broken peer
/// can't make us buffer without limit).
const int kLanMaxLineBytes = 256 * 1024;

const int kLanMaxNameLength = 24;

/// Trims a player name and keeps it a sensible length.
String cleanLanName(String name, {String fallback = 'Player'}) {
  final t = name.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (t.isEmpty) return fallback;
  return t.length > kLanMaxNameLength ? t.substring(0, kLanMaxNameLength) : t;
}

// ------------------------------------------------------------ colour choice

/// Which side the host would like to play.
enum LanColorChoice {
  white('White'),
  black('Black'),
  random('Random');

  const LanColorChoice(this.label);
  final String label;

  static LanColorChoice parse(String? s) => LanColorChoice.values.firstWhere(
        (c) => c.name == s,
        orElse: () => LanColorChoice.random,
      );
}

// ---------------------------------------------------------------- messages

/// Message type names (the `t` field).
abstract final class LanType {
  static const hello = 'hello'; // guest → host: "let me in" (token = rejoin)
  static const welcome = 'welcome'; // host → guest: you're in, here's the game
  static const reject = 'reject'; // host → guest: you can't join
  static const move = 'move'; // a move (either direction)
  static const ack = 'ack'; // host → guest: your move was accepted + clocks
  static const clock = 'clock'; // host → guest: clocks changed
  static const state = 'state'; // host → guest: the whole game, replace yours
  static const resync = 'resync'; // guest → host: send me the whole game
  static const timeout = 'timeout'; // host → guest: someone ran out of time
  static const resign = 'resign'; // either: I give up
  static const bye = 'bye'; // either: I'm leaving on purpose
  static const ping = 'ping'; // either: still here
}

/// Why the host refused a guest.
abstract final class LanReject {
  static const full = 'full'; // a game is already running
  static const version = 'version'; // incompatible app versions
}

/// Builders for every message, so the shapes live in exactly one place.
abstract final class LanMsg {
  static Map<String, dynamic> hello({required String name, String? token}) => {
        'v': kLanProtocolVersion,
        't': LanType.hello,
        'name': name,
        if (token != null) 'token': token,
      };

  static Map<String, dynamic> welcome({
    required String hostName,
    required String token,
    required PieceColor guestColor,
    required TimeControl? timeControl,
    required bool resumed,
    required List<LanMove> moves,
    required LanClock? clock,
    Board? board,
    String? boardName,
  }) =>
      {
        'v': kLanProtocolVersion,
        't': LanType.welcome,
        'host': hostName,
        'token': token,
        'you': guestColor.name,
        if (timeControl != null) 'tc': timeControl.toMap(),
        'resumed': resumed,
        'moves': [for (final m in moves) m.toJson()],
        if (clock != null) 'clock': clock.toJson(),
        // Custom Board Mode: the starting position the moves are played from.
        if (board != null) 'board': boardToJson(board),
        if (board != null && boardName != null) 'cname': boardName,
      };

  static Map<String, dynamic> reject(String reason) => {
        'v': kLanProtocolVersion,
        't': LanType.reject,
        'reason': reason,
      };

  static Map<String, dynamic> move(int ply, LanMove m, {LanClock? clock}) => {
        't': LanType.move,
        'ply': ply,
        ...m.toJson(),
        if (clock != null) 'clock': clock.toJson(),
      };

  static Map<String, dynamic> ack(int ply, {LanClock? clock}) => {
        't': LanType.ack,
        'ply': ply,
        if (clock != null) 'clock': clock.toJson(),
      };

  static Map<String, dynamic> clockMsg(LanClock clock) =>
      {'t': LanType.clock, 'clock': clock.toJson()};

  static Map<String, dynamic> state(List<LanMove> moves, {LanClock? clock}) => {
        't': LanType.state,
        'moves': [for (final m in moves) m.toJson()],
        if (clock != null) 'clock': clock.toJson(),
      };

  static Map<String, dynamic> resync() => {'t': LanType.resync};

  static Map<String, dynamic> timeout({
    required PieceColor flagged,
    required bool draw,
    required int ply,
  }) =>
      {
        't': LanType.timeout,
        'flagged': flagged.name,
        'draw': draw,
        'ply': ply,
      };

  static Map<String, dynamic> resign() => {'t': LanType.resign};
  static Map<String, dynamic> bye() => {'t': LanType.bye};
  static Map<String, dynamic> ping() => {'t': LanType.ping};
}

/// One line on the wire.
String encodeLanMessage(Map<String, dynamic> message) =>
    '${jsonEncode(message)}\n';

/// Parses one line; null if it isn't a JSON object with a string `t`.
Map<String, dynamic>? decodeLanMessage(String line) {
  try {
    final j = jsonDecode(line);
    if (j is Map<String, dynamic> && j['t'] is String) return j;
  } catch (_) {}
  return null;
}

// ------------------------------------------------------------------- moves

final RegExp _squarePattern = RegExp(r'^[a-h][1-8]$');

/// A move as it travels between devices: from-square, to-square and, for a
/// pawn reaching the last rank, what it became.
class LanMove {
  const LanMove(this.from, this.to, [this.promotion]);

  final Position from;
  final Position to;
  final PieceType? promotion;

  Map<String, dynamic> toJson() => {
        'from': positionToAlgebraic(from),
        'to': positionToAlgebraic(to),
        if (promotion != null) 'promo': promotion!.name,
      };

  /// Null for anything that isn't a well-formed move (never throws).
  static LanMove? tryParse(Object? json) {
    if (json is! Map) return null;
    final from = json['from'];
    final to = json['to'];
    if (from is! String || to is! String) return null;
    if (!_squarePattern.hasMatch(from) || !_squarePattern.hasMatch(to)) {
      return null;
    }
    PieceType? promo;
    final p = json['promo'];
    if (p != null) {
      promo = kPromotionPieces.where((t) => t.name == p).firstOrNull;
      if (promo == null) return null;
    }
    return LanMove(algebraicToPosition(from), algebraicToPosition(to), promo);
  }

  /// Parses a list of moves; null if any entry is malformed.
  static List<LanMove>? tryParseList(Object? json) {
    if (json is! List) return null;
    final out = <LanMove>[];
    for (final e in json) {
      final m = tryParse(e);
      if (m == null) return null;
      out.add(m);
    }
    return out;
  }

  @override
  bool operator ==(Object other) =>
      other is LanMove &&
      other.from == from &&
      other.to == to &&
      other.promotion == promotion;

  @override
  int get hashCode => Object.hash(from, to, promotion);

  @override
  String toString() =>
      'LanMove(${positionToAlgebraic(from)}→${positionToAlgebraic(to)}'
      '${promotion == null ? '' : '=${promotion!.name}'})';
}

// ------------------------------------------------------------------ clocks

/// The host's clock reading, sent so the guest's display stays in step.
class LanClock {
  const LanClock({
    required this.whiteMs,
    required this.blackMs,
    required this.turn,
    required this.running,
  });

  final int whiteMs;
  final int blackMs;
  final PieceColor turn;
  final bool running;

  Map<String, dynamic> toJson() => {
        'w': whiteMs,
        'b': blackMs,
        'turn': turn.name,
        'run': running,
      };

  static LanClock? tryParse(Object? json) {
    if (json is! Map) return null;
    final w = json['w'];
    final b = json['b'];
    if (w is! num || b is! num) return null;
    return LanClock(
      whiteMs: w.toInt(),
      blackMs: b.toInt(),
      turn: PieceColor.parse('${json['turn']}'),
      running: json['run'] == true,
    );
  }
}

// ------------------------------------------------------------- room beacon

/// A game that is waiting for an opponent, as heard on the network.
class LanRoom {
  const LanRoom({
    required this.id,
    required this.hostName,
    required this.address,
    required this.port,
    required this.hostColor,
    required this.timeControl,
    required this.lastSeenMs,
    this.boardName,
  });

  /// Random per hosted game; the key the room list is built on.
  final String id;
  final String hostName;

  /// Where the beacon came from (the host's IP address).
  final String address;

  /// TCP port to connect to.
  final int port;
  final LanColorChoice hostColor;
  final TimeControl? timeControl;
  final int lastSeenMs;

  /// Name of the custom board this room is played on; null for a normal game.
  final String? boardName;

  /// What the *joiner* will play, or null if the host picks at random.
  PieceColor? get yourColor => switch (hostColor) {
        LanColorChoice.white => PieceColor.black,
        LanColorChoice.black => PieceColor.white,
        LanColorChoice.random => null,
      };

  LanRoom seenAt(int ms) => LanRoom(
        id: id,
        hostName: hostName,
        address: address,
        port: port,
        hostColor: hostColor,
        timeControl: timeControl,
        lastSeenMs: ms,
        boardName: boardName,
      );
}

/// The bytes a host broadcasts.
String encodeLanBeacon({
  required String roomId,
  required String hostName,
  required int port,
  required LanColorChoice hostColor,
  required TimeControl? timeControl,
  String? boardName,
}) =>
    jsonEncode({
      'app': kLanAppId,
      'v': kLanProtocolVersion,
      'id': roomId,
      'name': hostName,
      'port': port,
      'color': hostColor.name,
      if (timeControl != null) 'tc': timeControl.toMap(),
      if (boardName != null) 'cname': boardName,
    });

/// Turns a received datagram into a room; null if it isn't a valid
/// ChessArena beacon of this protocol version.
LanRoom? decodeLanBeacon(String text, {required String fromAddress, required int nowMs}) {
  try {
    final j = jsonDecode(text);
    if (j is! Map<String, dynamic>) return null;
    if (j['app'] != kLanAppId || j['v'] != kLanProtocolVersion) return null;
    final id = j['id'];
    final name = j['name'];
    final port = j['port'];
    if (id is! String || id.isEmpty || id.length > 64) return null;
    if (name is! String) return null;
    if (port is! int || port < 1 || port > 65535) return null;
    final tc = j['tc'];
    return LanRoom(
      id: id,
      hostName: cleanLanName(name, fallback: 'Player'),
      address: fromAddress,
      port: port,
      hostColor: LanColorChoice.parse(j['color'] as String?),
      timeControl: tc is Map<String, dynamic> ? TimeControl.fromMap(tc) : null,
      lastSeenMs: nowMs,
      boardName: j['cname'] is String
          ? cleanLanName(j['cname'] as String, fallback: 'Custom board')
          : null,
    );
  } catch (_) {
    return null;
  }
}

/// Splits "192.168.1.20" or "192.168.1.20:45872" into host and port.
/// Null when it isn't a plausible IPv4 address (with an optional port).
({String host, int port})? parseLanAddress(String input) {
  final s = input.trim();
  if (s.isEmpty) return null;
  final parts = s.split(':');
  if (parts.length > 2) return null;
  final host = parts[0].trim();
  final octets = host.split('.');
  if (octets.length != 4) return null;
  for (final o in octets) {
    final n = int.tryParse(o);
    if (n == null || n < 0 || n > 255 || o.length > 3) return null;
  }
  var port = kLanGamePort;
  if (parts.length == 2) {
    final p = int.tryParse(parts[1].trim());
    if (p == null || p < 1 || p > 65535) return null;
    port = p;
  }
  return (host: host, port: port);
}

/// Reads the custom starting board out of a `welcome` message. Returns null
/// when the message has none (a normal game) or when it is malformed — the
/// caller tells those apart with `m.containsKey('board')`.
Board? tryParseLanBoard(Object? json) {
  if (json is! List || json.length != 64) return null;
  if (json.any((e) => e is! String)) return null;
  try {
    return boardFromJson(json);
  } catch (_) {
    return null;
  }
}
