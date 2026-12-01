import 'dart:async';

import 'package:chess_arena/ai/uci/uci_transport.dart';

/// A scripted stand-in for a UCI engine, so the protocol and engine code can
/// be tested without a Stockfish binary.
///
/// It answers the handshake itself and calls [responder] for every `go`,
/// which returns the lines the "engine" prints (`info ...`, `bestmove ...`).
class FakeUci implements UciTransport {
  FakeUci({this.responder});

  /// (goCommand, positionFen) -> engine output lines for that search.
  final List<String> Function(String go, String fen)? responder;

  final StreamController<String> _controller = StreamController<String>();

  /// Every command received, in order.
  final List<String> sent = [];

  /// When true, a `go` is not answered until the session sends `stop`
  /// (which then yields `bestmove e2e4`): a search that is "still thinking".
  bool hold = false;

  String _fen = '';

  @override
  Stream<String> get lines => _controller.stream;

  Iterable<String> get goCommands => sent.where((c) => c.startsWith('go'));

  @override
  void send(String command) {
    sent.add(command);
    if (command == 'uci') {
      _emit(['id name FakeFish 1', 'uciok']);
    } else if (command == 'isready') {
      _emit(['readyok']);
    } else if (command.startsWith('position fen ')) {
      _fen = command.substring('position fen '.length);
    } else if (command.startsWith('go')) {
      if (hold) return;
      _emit(responder!(command, _fen));
    } else if (command == 'stop' && hold) {
      hold = false;
      _emit(['bestmove e2e4']);
    }
  }

  void _emit(List<String> lines) {
    scheduleMicrotask(() {
      for (final l in lines) {
        if (!_controller.isClosed) _controller.add(l);
      }
    });
  }

  /// The engine process "dies".
  Future<void> crash() => _controller.close();

  @override
  Future<void> dispose() async {
    if (!_controller.isClosed) await _controller.close();
  }
}

/// `info depth 12 multipv 1 score cp 30 nodes 1000 pv e2e4 e7e5`
String infoLine(int multipv, String pv, {int? cp, int? mate, String? bound}) =>
    'info depth 12 multipv $multipv '
    'score ${mate != null ? 'mate $mate' : 'cp $cp'}${bound != null ? ' $bound' : ''} '
    'nodes 1000 nps 100000 time 10 pv $pv';
