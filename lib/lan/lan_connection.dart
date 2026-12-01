import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'lan_protocol.dart';

/// One TCP connection between two ChessArena devices.
///
/// Turns the byte stream into JSON messages (one per line), sends a ping
/// every [heartbeat] and closes itself when nothing has been heard for
/// [timeout] — a phone that walks out of Wi-Fi range never closes its socket,
/// so silence is the only way to notice.
///
/// [onMessage] and [onClosed] can be reassigned (the host swaps them once a
/// connecting socket has said hello). [onClosed] fires exactly once, whether
/// the peer left, the network died or we called [close].
class LanConnection {
  LanConnection(
    this._socket, {
    this.onMessage,
    this.onClosed,
    this.heartbeat = kLanHeartbeatInterval,
    this.timeout = kLanPeerTimeout,
    int Function()? nowMs,
  }) : _now = nowMs ?? _defaultNow {
    _lastHeard = _now();
    try {
      _socket.setOption(SocketOption.tcpNoDelay, true);
    } catch (_) {}
    _sub = _socket.cast<List<int>>().transform(const Utf8Decoder(allowMalformed: true)).listen(
          _onChunk,
          onError: (Object e) => _finish('error: $e'),
          onDone: () => _finish('closed by peer'),
          cancelOnError: true,
        );
    // `done` completes with an error if a write fails; that's just another
    // way of finding out the connection is gone.
    _socket.done.then<void>((_) {}, onError: (Object e) => _finish('error: $e'));
    _timer = Timer.periodic(heartbeat, (_) => _beat());
  }

  /// Opens a connection to a host; throws on failure or after [timeout].
  static Future<LanConnection> connect(
    String host,
    int port, {
    Duration timeout = const Duration(seconds: 5),
    void Function(Map<String, dynamic> message)? onMessage,
    void Function(String reason)? onClosed,
    Duration heartbeat = kLanHeartbeatInterval,
    Duration peerTimeout = kLanPeerTimeout,
  }) async {
    final socket = await Socket.connect(host, port, timeout: timeout);
    return LanConnection(
      socket,
      onMessage: onMessage,
      onClosed: onClosed,
      heartbeat: heartbeat,
      timeout: peerTimeout,
    );
  }

  static final Stopwatch _clock = Stopwatch()..start();
  static int _defaultNow() => _clock.elapsedMilliseconds;

  final Socket _socket;
  final int Function() _now;
  final Duration heartbeat;
  final Duration timeout;

  void Function(Map<String, dynamic> message)? onMessage;
  void Function(String reason)? onClosed;

  late final StreamSubscription<String> _sub;
  Timer? _timer;
  String _pending = '';
  int _lastHeard = 0;
  bool _closed = false;

  bool get isClosed => _closed;

  /// The other device's IP address (empty if the socket is already gone).
  String get remoteAddress {
    try {
      return _socket.remoteAddress.address;
    } catch (_) {
      return '';
    }
  }

  // ---------------------------------------------------------------- receive

  void _onChunk(String chunk) {
    _lastHeard = _now();
    _pending += chunk;
    var i = _pending.indexOf('\n');
    while (i >= 0) {
      final line = _pending.substring(0, i).trim();
      _pending = _pending.substring(i + 1);
      if (line.isNotEmpty) {
        final message = decodeLanMessage(line);
        // Garbage lines are skipped; a peer speaking another protocol just
        // never gets anywhere (and times out on its side).
        if (message != null && message['t'] != LanType.ping) {
          onMessage?.call(message);
          if (_closed) return;
        }
      }
      i = _pending.indexOf('\n');
    }
    if (_pending.length > kLanMaxLineBytes) {
      _finish('message too large');
    }
  }

  // ------------------------------------------------------------------- send

  /// Sends one message. Returns false if the connection is already closed.
  bool send(Map<String, dynamic> message) {
    if (_closed) return false;
    try {
      _socket.write(encodeLanMessage(message));
      return true;
    } catch (e) {
      _finish('error: $e');
      return false;
    }
  }

  void _beat() {
    if (_closed) return;
    if (_now() - _lastHeard > timeout.inMilliseconds) {
      _finish('timed out');
      return;
    }
    send(LanMsg.ping());
  }

  // ------------------------------------------------------------------ close

  /// Flushes what is queued and closes. [onClosed] fires (once) with
  /// 'closed locally'.
  Future<void> close() async {
    if (_closed) return;
    try {
      await _socket.flush().timeout(const Duration(milliseconds: 500));
    } catch (_) {}
    _finish('closed locally');
  }

  void _finish(String reason) {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    _sub.cancel();
    try {
      _socket.destroy();
    } catch (_) {}
    final cb = onClosed;
    onClosed = null;
    onMessage = null;
    cb?.call(reason);
  }
}
