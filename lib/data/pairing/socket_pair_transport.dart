import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'pair_transport.dart';

/// Length-prefixed byte channel over one TCP connection. [PairDuplex] and the
/// native Snow session remain responsible for the handshake, authentication
/// and encryption; this class only transports complete ciphertext messages.
final class PairSocketDuplex implements PairDuplex {
  PairSocketDuplex._(this._socket) {
    _subscription = _socket.listen(
      _onData,
      onDone: _onDone,
      onError: _onError,
      cancelOnError: true,
    );
  }

  static const _maxFrame = 32 * 1024 * 1024 + 64;

  final Socket _socket;
  late final StreamSubscription<Uint8List> _subscription;
  final Queue<Uint8List> _ready = Queue<Uint8List>();
  final Queue<Completer<Uint8List?>> _waiters = Queue<Completer<Uint8List?>>();
  Uint8List _pending = Uint8List(0);
  Future<void> _writes = Future<void>.value();
  bool _closed = false;

  static Future<PairSocketDuplex> connect(
    String host,
    int port, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final socket = await Socket.connect(host, port, timeout: timeout);
    return PairSocketDuplex._(socket);
  }

  bool get isClosed => _closed;

  @override
  Future<void> send(Uint8List ciphertext) {
    if (_closed) {
      return Future<void>.error(StateError('Pairing socket closed.'));
    }
    if (ciphertext.length > _maxFrame) {
      return Future<void>.error(
        const FormatException('Pairing frame exceeds the supported size.'),
      );
    }
    final operation = _writes.then((_) async {
      if (_closed) throw StateError('Pairing socket closed.');
      final frame = Uint8List(4 + ciphertext.length);
      ByteData.sublistView(frame).setUint32(0, ciphertext.length, Endian.big);
      frame.setRange(4, frame.length, ciphertext);
      _socket.add(frame);
      await _socket.flush();
    });
    _writes = operation.then((_) {}, onError: (_) {});
    return operation;
  }

  @override
  Future<Uint8List?> receive() {
    if (_ready.isNotEmpty) return Future.value(_ready.removeFirst());
    if (_closed) return Future.value(null);
    final waiter = Completer<Uint8List?>();
    _waiters.add(waiter);
    return waiter.future;
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    unawaited(_subscription.cancel());
    _socket.destroy();
    _pending = Uint8List(0);
    _ready.clear();
    while (_waiters.isNotEmpty) {
      final waiter = _waiters.removeFirst();
      if (!waiter.isCompleted) waiter.complete(null);
    }
  }

  void _emit(Uint8List frame) {
    if (_closed) return;
    if (_waiters.isNotEmpty) {
      _waiters.removeFirst().complete(frame);
    } else {
      _ready.add(frame);
    }
  }

  void _onData(Uint8List chunk) {
    if (_closed) return;
    final combined = Uint8List(_pending.length + chunk.length);
    combined.setRange(0, _pending.length, _pending);
    combined.setRange(_pending.length, combined.length, chunk);
    var offset = 0;
    while (combined.length - offset >= 4) {
      final length = ByteData.sublistView(
        combined,
        offset,
        offset + 4,
      ).getUint32(0, Endian.big);
      if (length > _maxFrame) {
        close();
        return;
      }
      if (combined.length - offset < 4 + length) break;
      _emit(
        Uint8List.fromList(combined.sublist(offset + 4, offset + 4 + length)),
      );
      offset += 4 + length;
    }
    _pending = offset == 0
        ? combined
        : Uint8List.fromList(combined.sublist(offset));
  }

  void _onDone() {
    _closed = true;
    while (_waiters.isNotEmpty) {
      final waiter = _waiters.removeFirst();
      if (!waiter.isCompleted) waiter.complete(null);
    }
  }

  void _onError(Object error, StackTrace stack) {
    _onDone();
  }
}

/// One bounded TCP listener for an explicit host/join pairing attempt. Binding
/// to a loopback address is used by isolated tests; a same-network host passes
/// its chosen interface address. No address is advertised by this class.
final class PairSocketListener {
  PairSocketListener._(this._server) {
    _subscription = _server.listen((socket) {
      if (_accepted.isCompleted) {
        socket.destroy();
        return;
      }
      _accepted.complete(PairSocketDuplex._(socket));
    }, onError: _onError);
  }

  final ServerSocket _server;
  late final StreamSubscription<Socket> _subscription;
  final Completer<PairSocketDuplex> _accepted = Completer<PairSocketDuplex>();

  int get port => _server.port;

  static Future<PairSocketListener> bind({
    required InternetAddress address,
    int port = 0,
  }) async {
    final server = await ServerSocket.bind(address, port);
    return PairSocketListener._(server);
  }

  Future<PairSocketDuplex> accept() async {
    try {
      return await _accepted.future;
    } finally {
      await _subscription.cancel();
      await _server.close();
    }
  }

  Future<void> close() async {
    await _subscription.cancel();
    await _server.close();
    if (!_accepted.isCompleted) {
      _accepted.completeError(StateError('Pairing listener closed.'));
    }
  }

  void _onError(Object error, StackTrace stack) {
    if (!_accepted.isCompleted) _accepted.completeError(error, stack);
  }
}
