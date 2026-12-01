import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../chess/time_control.dart';
import 'lan_protocol.dart';

/// This device's IPv4 addresses on real networks (Wi-Fi, hotspot, Ethernet),
/// loopback excluded. What the host shows so a joiner can type it in when
/// automatic discovery is blocked.
Future<List<String>> localIPv4Addresses() async {
  try {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
      includeLinkLocal: false,
    );
    return [
      for (final i in interfaces)
        for (final a in i.addresses)
          if (!a.isLoopback) a.address,
    ];
  } catch (_) {
    return const [];
  }
}

/// Where a beacon is sent: the limited broadcast address, the /24 broadcast
/// address of every network this device is on (hotspots are /24), and
/// loopback (two copies of the app on one PC find each other).
Future<List<InternetAddress>> lanBroadcastTargets() async {
  final out = <String>{'255.255.255.255', '127.0.0.1'};
  for (final ip in await localIPv4Addresses()) {
    final p = ip.split('.');
    if (p.length == 4) out.add('${p[0]}.${p[1]}.${p[2]}.255');
  }
  return [for (final a in out) InternetAddress(a)];
}

/// Announces a waiting game on the local network once a second.
///
/// No server involved: each beacon is one small UDP datagram broadcast to
/// the whole Wi-Fi / hotspot network.
class LanBeacon {
  LanBeacon({
    required this.roomId,
    required this.hostName,
    required this.port,
    required this.hostColor,
    required this.timeControl,
    this.boardName,
    this.discoveryPort = kLanDiscoveryPort,
    this.interval = kLanBeaconInterval,
    this.targets,
  });

  final String roomId;
  final String hostName;

  /// TCP port people should connect to.
  final int port;
  final LanColorChoice hostColor;
  final TimeControl? timeControl;

  /// Custom board being played, shown to joiners in the room list.
  final String? boardName;

  final int discoveryPort;
  final Duration interval;

  /// Overrides the destinations (tests use loopback only).
  final List<InternetAddress>? targets;

  RawDatagramSocket? _socket;
  Timer? _timer;
  List<InternetAddress> _targets = const [];
  int _beats = 0;

  bool get isRunning => _socket != null;

  /// Starts announcing. Returns false if no socket could be opened (then the
  /// game can still be joined by typing the host's IP address).
  Future<bool> start() async {
    if (_socket != null) return true;
    try {
      final s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      s.broadcastEnabled = true;
      _socket = s;
    } catch (_) {
      return false;
    }
    _targets = targets ?? await lanBroadcastTargets();
    _send();
    _timer = Timer.periodic(interval, (_) => _send());
    return true;
  }

  void _send() {
    final s = _socket;
    if (s == null) return;
    // Networks come and go (hotspot switched on, Wi-Fi joined): re-read the
    // interface list every few beats.
    if (targets == null && ++_beats % 4 == 0) {
      lanBroadcastTargets().then((t) => _targets = t, onError: (_) {});
    }
    final bytes = utf8.encode(encodeLanBeacon(
      roomId: roomId,
      hostName: hostName,
      port: port,
      hostColor: hostColor,
      timeControl: timeControl,
      boardName: boardName,
    ));
    for (final t in _targets) {
      try {
        s.send(bytes, t, discoveryPort);
      } catch (_) {
        // That network may be unreachable right now; the others still work.
      }
    }
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _socket?.close();
    _socket = null;
  }
}

/// Listens for beacons and keeps a live list of the games that are waiting.
class LanRoomScanner {
  LanRoomScanner({
    this.discoveryPort = kLanDiscoveryPort,
    this.expiry = kLanRoomExpiry,
    int Function()? nowMs,
  }) : _now = nowMs ?? (() => _clock.elapsedMilliseconds);

  static final Stopwatch _clock = Stopwatch()..start();

  final int discoveryPort;
  final Duration expiry;
  final int Function() _now;

  final Map<String, LanRoom> _rooms = {};
  final StreamController<List<LanRoom>> _controller =
      StreamController<List<LanRoom>>.broadcast();
  RawDatagramSocket? _socket;
  StreamSubscription<RawSocketEvent>? _sub;
  Timer? _pruneTimer;

  /// Why scanning could not start (null while fine).
  String? error;

  /// Emits the full room list whenever it changes.
  Stream<List<LanRoom>> get rooms => _controller.stream;

  /// The rooms heard so far, newest host first by name.
  List<LanRoom> get current => _sorted();

  bool get isRunning => _socket != null;

  /// Starts listening. Returns false (and sets [error]) if the port can't be
  /// opened; typing the host's IP address still works then.
  Future<bool> start() async {
    if (_socket != null) return true;
    try {
      _socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        discoveryPort,
        reuseAddress: true,
        // Not supported on Windows (SO_REUSEADDR already does the job there).
        reusePort: !Platform.isWindows,
      );
    } catch (e) {
      error = 'Could not listen for games on this network ($e).';
      return false;
    }
    error = null;
    _sub = _socket!.listen(_onEvent);
    _pruneTimer = Timer.periodic(const Duration(milliseconds: 500), (_) => _prune());
    return true;
  }

  void _onEvent(RawSocketEvent event) {
    if (event != RawSocketEvent.read) return;
    final s = _socket;
    if (s == null) return;
    // Drain every queued datagram.
    for (var d = s.receive(); d != null; d = s.receive()) {
      String text;
      try {
        text = utf8.decode(d.data, allowMalformed: true);
      } catch (_) {
        continue;
      }
      final room = decodeLanBeacon(
        text,
        fromAddress: d.address.address,
        nowMs: _now(),
      );
      if (room == null) continue;
      final old = _rooms[room.id];
      _rooms[room.id] = room;
      // Re-announcing the same room only refreshes its timer; tell listeners
      // only when something they display actually changed.
      if (old == null ||
          old.hostName != room.hostName ||
          old.address != room.address ||
          old.port != room.port ||
          old.hostColor != room.hostColor ||
          old.timeControl != room.timeControl) {
        _emit();
      }
    }
  }

  void _prune() {
    final cutoff = _now() - expiry.inMilliseconds;
    final before = _rooms.length;
    _rooms.removeWhere((_, r) => r.lastSeenMs < cutoff);
    if (_rooms.length != before) _emit();
  }

  List<LanRoom> _sorted() => _rooms.values.toList()
    ..sort((a, b) {
      final c = a.hostName.toLowerCase().compareTo(b.hostName.toLowerCase());
      return c != 0 ? c : a.id.compareTo(b.id);
    });

  void _emit() {
    if (!_controller.isClosed) _controller.add(_sorted());
  }

  /// Forgets everything heard so far (the screen's refresh button).
  void clear() {
    if (_rooms.isEmpty) return;
    _rooms.clear();
    _emit();
  }

  Future<void> stop() async {
    _pruneTimer?.cancel();
    _pruneTimer = null;
    await _sub?.cancel();
    _sub = null;
    _socket?.close();
    _socket = null;
  }

  Future<void> dispose() async {
    await stop();
    await _controller.close();
  }
}
