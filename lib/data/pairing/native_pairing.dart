import 'dart:convert';
import 'dart:ffi';
import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../export_service.dart';
import 'pair_transport.dart';
import 'pairing_runtime.dart';
import 'pairing_service.dart';

final class NativePairingException implements Exception {
  const NativePairingException(this.code);
  final int code;
  @override
  String toString() => 'Native pairing failed ($code).';
}

final class _Library {
  _Library(DynamicLibrary library)
    : _alloc = library
          .lookupFunction<
            Pointer<Uint8> Function(UintPtr),
            Pointer<Uint8> Function(int)
          >('circalog_pairing_alloc'),
      _free = library
          .lookupFunction<
            Void Function(Pointer<Uint8>, UintPtr),
            void Function(Pointer<Uint8>, int)
          >('circalog_pairing_free'),
      _vaultIdentity = library
          .lookupFunction<
            Int32 Function(
              Pointer<Uint8>,
              UintPtr,
              Pointer<Uint8>,
              UintPtr,
              Pointer<UintPtr>,
              Pointer<Uint8>,
            ),
            int Function(
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<UintPtr>,
              Pointer<Uint8>,
            )
          >('circalog_vault_identity'),
      _vaultClear = library
          .lookupFunction<
            Int32 Function(Pointer<Uint8>, UintPtr),
            int Function(Pointer<Uint8>, int)
          >('circalog_vault_clear'),
      _sessionNew = library
          .lookupFunction<
            Int32 Function(
              Pointer<Uint8>,
              UintPtr,
              Pointer<Uint8>,
              UintPtr,
              Int32,
              Pointer<Uint8>,
              Pointer<UintPtr>,
            ),
            int Function(
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              int,
              Pointer<Uint8>,
              Pointer<UintPtr>,
            )
          >('circalog_session_new'),
      _write = library
          .lookupFunction<
            Int32 Function(
              UintPtr,
              Pointer<Uint8>,
              UintPtr,
              Pointer<Uint8>,
              UintPtr,
              Pointer<UintPtr>,
            ),
            int Function(
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<UintPtr>,
            )
          >('circalog_session_write'),
      _read = library
          .lookupFunction<
            Int32 Function(
              UintPtr,
              Pointer<Uint8>,
              UintPtr,
              Pointer<Uint8>,
              UintPtr,
              Pointer<UintPtr>,
            ),
            int Function(
              int,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
              Pointer<UintPtr>,
            )
          >('circalog_session_read'),
      _binding = library
          .lookupFunction<
            Int32 Function(
              UintPtr,
              Pointer<Uint8>,
              Pointer<Uint8>,
              Pointer<Int32>,
            ),
            int Function(int, Pointer<Uint8>, Pointer<Uint8>, Pointer<Int32>)
          >('circalog_session_binding'),
      _public = library
          .lookupFunction<
            Int32 Function(UintPtr, Pointer<Uint8>),
            int Function(int, Pointer<Uint8>)
          >('circalog_session_public_key'),
      _active = library
          .lookupFunction<Int32 Function(UintPtr), int Function(int)>(
            'circalog_session_is_active',
          ),
      _close = library
          .lookupFunction<Int32 Function(UintPtr), int Function(int)>(
            'circalog_session_close',
          ),
      _keypair = library
          .lookupFunction<
            Int32 Function(Pointer<Uint8>, Pointer<Uint8>),
            int Function(Pointer<Uint8>, Pointer<Uint8>)
          >('circalog_pairing_keypair'),
      _sessionFromKey = library
          .lookupFunction<
            Int32 Function(
              Pointer<Uint8>,
              Pointer<Uint8>,
              Int32,
              Pointer<Uint8>,
              Pointer<UintPtr>,
            ),
            int Function(
              Pointer<Uint8>,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              Pointer<UintPtr>,
            )
          >('circalog_session_new_from_key');

  final Pointer<Uint8> Function(int) _alloc;
  final void Function(Pointer<Uint8>, int) _free;
  final int Function(
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<UintPtr>,
    Pointer<Uint8>,
  )
  _vaultIdentity;
  final int Function(Pointer<Uint8>, int) _vaultClear;
  final int Function(
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    int,
    Pointer<Uint8>,
    Pointer<UintPtr>,
  )
  _sessionNew;
  final int Function(
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<UintPtr>,
  )
  _write;
  final int Function(
    int,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    int,
    Pointer<UintPtr>,
  )
  _read;
  final int Function(int, Pointer<Uint8>, Pointer<Uint8>, Pointer<Int32>)
  _binding;
  final int Function(int, Pointer<Uint8>) _public;
  final int Function(int) _active;
  final int Function(int) _close;
  final int Function(Pointer<Uint8>, Pointer<Uint8>) _keypair;
  final int Function(
    Pointer<Uint8>,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    Pointer<UintPtr>,
  )
  _sessionFromKey;

  ({Uint8List privateKey, Uint8List publicKey}) keypair() {
    final private = _alloc(32);
    final public = _alloc(32);
    try {
      check(_keypair(private, public));
      return (
        privateKey: Uint8List.fromList(private.asTypedList(32)),
        publicKey: Uint8List.fromList(public.asTypedList(32)),
      );
    } finally {
      release(private, 32);
      release(public, 32);
    }
  }

  Pointer<Uint8> bytes(Uint8List source) {
    final pointer = _alloc(source.length);
    if (source.isNotEmpty) {
      pointer.asTypedList(source.length).setAll(0, source);
    }
    return pointer;
  }

  void release(Pointer<Uint8> pointer, int length) => _free(pointer, length);

  void check(int status) {
    if (status != 0) throw NativePairingException(status);
  }
}

String _handleFor(Uint8List publicKey) {
  const hex = '0123456789abcdef';
  final out = StringBuffer('key-');
  for (final byte in publicKey) {
    out.write(hex[(byte >> 4) & 15]);
    out.write(hex[byte & 15]);
  }
  return out.toString();
}

bool _same32(Uint8List left, Uint8List right) {
  if (left.length != 32 || right.length != 32) return false;
  var difference = 0;
  for (var index = 0; index < 32; index++) {
    difference |= left[index] ^ right[index];
  }
  return difference == 0;
}

/// Protected device identity. Windows keeps the Snow private key inside native
/// DPAPI custody; Android unwraps it only through the AndroidKeyStore channel
/// for the duration of a session call and never writes plaintext to storage.
final class NativePairingVault {
  NativePairingVault._(this._library, this.directory, this._android);

  static const _keystore = MethodChannel('org.circalog/pairing_keystore');
  static final Map<String, _Library> _libraries = {};

  final _Library _library;
  final bool _android;
  final String directory;
  String? _handle;
  Uint8List? _public;

  static NativePairingVault open(
    String directory, {
    String? libraryPath,
    bool? androidOverride,
  }) {
    final android = androidOverride ?? Platform.isAndroid;
    final path =
        libraryPath ??
        (android ? 'libcircalog_pairing.so' : 'circalog_pairing.dll');
    final library = _libraries.putIfAbsent(
      path,
      () => _Library(DynamicLibrary.open(path)),
    );
    return NativePairingVault._(library, directory, android);
  }

  Future<({String handle, Uint8List publicKey})> identity() async {
    final cached = _handle;
    final cachedPublic = _public;
    if (cached != null && cachedPublic != null) {
      return (handle: cached, publicKey: Uint8List.fromList(cachedPublic));
    }
    if (_android) return _androidIdentity();
    final dir = Uint8List.fromList(utf8.encode(directory));
    final dirPtr = _library.bytes(dir);
    final handlePtr = _library._alloc(128);
    final lengthPtr = _library._alloc(8).cast<UintPtr>();
    final publicPtr = _library._alloc(32);
    try {
      _library.check(
        _library._vaultIdentity(
          dirPtr,
          dir.length,
          handlePtr,
          128,
          lengthPtr,
          publicPtr,
        ),
      );
      final handle = String.fromCharCodes(
        handlePtr.asTypedList(lengthPtr.value),
      );
      final publicKey = Uint8List.fromList(publicPtr.asTypedList(32));
      _handle = handle;
      _public = Uint8List.fromList(publicKey);
      return (handle: handle, publicKey: publicKey);
    } finally {
      _library.release(dirPtr, dir.length);
      _library.release(handlePtr, 128);
      _library.release(lengthPtr.cast<Uint8>(), 8);
      _library.release(publicPtr, 32);
    }
  }

  Future<({String handle, Uint8List publicKey})> _androidIdentity() async {
    try {
      final exists = await _keystore.invokeMethod<bool>('exists', {
        'directory': directory,
      });
      if (exists == true) {
        final raw = await _keystore.invokeMethod<Uint8List>('loadPublic', {
          'directory': directory,
        });
        if (raw == null || raw.length != 32) {
          throw const NativePairingException(-2);
        }
        final publicKey = Uint8List.fromList(raw);
        final handle = _handleFor(publicKey);
        _handle = handle;
        _public = Uint8List.fromList(publicKey);
        return (handle: handle, publicKey: publicKey);
      }
      final pair = _library.keypair();
      try {
        final raw = await _keystore.invokeMethod<Uint8List>('store', {
          'directory': directory,
          'clear': pair.privateKey,
          'publicKey': pair.publicKey,
        });
        if (raw == null || !_same32(raw, pair.publicKey)) {
          throw const NativePairingException(-2);
        }
        final publicKey = Uint8List.fromList(raw);
        final handle = _handleFor(publicKey);
        _handle = handle;
        _public = Uint8List.fromList(publicKey);
        return (handle: handle, publicKey: publicKey);
      } finally {
        pair.privateKey.fillRange(0, pair.privateKey.length, 0);
      }
    } on NativePairingException {
      rethrow;
    } catch (_) {
      throw const NativePairingException(-2);
    }
  }

  Future<Uint8List> _unwrapAndroidIdentity() async {
    try {
      final raw = await _keystore.invokeMethod<Uint8List>('unwrap', {
        'directory': directory,
      });
      if (raw == null || raw.length != 64) {
        throw const NativePairingException(-2);
      }
      return Uint8List.fromList(raw);
    } on NativePairingException {
      rethrow;
    } catch (_) {
      throw const NativePairingException(-2);
    }
  }

  Future<void> clear() async {
    if (_android) {
      try {
        final cleared = await _keystore.invokeMethod<bool>('clear', {
          'directory': directory,
        });
        if (cleared != true) throw const NativePairingException(-2);
        _handle = null;
        _public = null;
        return;
      } on NativePairingException {
        rethrow;
      } catch (_) {
        throw const NativePairingException(-2);
      }
    }
    final dir = Uint8List.fromList(utf8.encode(directory));
    final pointer = _library.bytes(dir);
    try {
      _library.check(_library._vaultClear(pointer, dir.length));
      _handle = null;
      _public = null;
    } finally {
      _library.release(pointer, dir.length);
    }
  }
}

/// One native Noise XX session. Methods are synchronous FFI calls; callers
/// serialize use on a session. Closing it makes every subsequent operation fail.
final class NativeNoiseSession {
  NativeNoiseSession._(this._library, this._id);

  final _Library _library;
  final int _id;
  bool _closed = false;

  static Future<NativeNoiseSession> start(
    NativePairingVault vault, {
    required bool initiator,
    Uint8List? expectedRemote,
  }) async {
    if (expectedRemote != null && expectedRemote.length != 32) {
      throw ArgumentError('Expected remote key must be 32 bytes.');
    }
    final identity = await vault.identity();
    if (vault._android) {
      try {
        final clear = await vault._unwrapAndroidIdentity();
        final privateKey = Uint8List.fromList(clear.sublist(0, 32));
        final publicKey = Uint8List.fromList(clear.sublist(32, 64));
        try {
          if (!_same32(publicKey, identity.publicKey)) {
            throw const NativePairingException(-2);
          }
          final library = vault._library;
          final privatePtr = library.bytes(privateKey);
          final publicPtr = library.bytes(publicKey);
          final expectedPtr = expectedRemote == null
              ? nullptr.cast<Uint8>()
              : library.bytes(expectedRemote);
          final out = library._alloc(8).cast<UintPtr>();
          try {
            library.check(
              library._sessionFromKey(
                privatePtr,
                publicPtr,
                initiator ? 1 : 0,
                expectedPtr,
                out,
              ),
            );
            return NativeNoiseSession._(library, out.value);
          } finally {
            library.release(privatePtr, 32);
            library.release(publicPtr, 32);
            if (expectedRemote != null) {
              library.release(expectedPtr, 32);
            }
            library.release(out.cast<Uint8>(), 8);
          }
        } finally {
          privateKey.fillRange(0, 32, 0);
          clear.fillRange(0, clear.length, 0);
        }
      } on NativePairingException {
        rethrow;
      } catch (_) {
        throw const NativePairingException(-2);
      }
    }
    final dir = Uint8List.fromList(utf8.encode(vault.directory));
    final dirPtr = vault._library.bytes(dir);
    final handle = Uint8List.fromList(utf8.encode(identity.handle));
    final handlePtr = vault._library.bytes(handle);
    final expectedPtr = expectedRemote == null
        ? nullptr.cast<Uint8>()
        : vault._library.bytes(expectedRemote);
    final out = vault._library._alloc(8).cast<UintPtr>();
    try {
      vault._library.check(
        vault._library._sessionNew(
          dirPtr,
          dir.length,
          handlePtr,
          handle.length,
          initiator ? 1 : 0,
          expectedPtr,
          out,
        ),
      );
      return NativeNoiseSession._(vault._library, out.value);
    } finally {
      vault._library.release(dirPtr, dir.length);
      vault._library.release(handlePtr, handle.length);
      if (expectedRemote != null) {
        vault._library.release(expectedPtr, 32);
      }
      vault._library.release(out.cast<Uint8>(), 8);
    }
  }

  bool get isActive => !_closed && _library._active(_id) == 1;

  void close() {
    if (_closed) {
      return;
    }
    _closed = true;
    _library._close(_id);
  }

  Uint8List _run(
    Uint8List input,
    int Function(
      int,
      Pointer<Uint8>,
      int,
      Pointer<Uint8>,
      int,
      Pointer<UintPtr>,
    )
    operation,
    int capacity,
  ) {
    if (_closed) throw const NativePairingException(-8);
    final inputPtr = _library.bytes(input);
    final outputPtr = _library._alloc(capacity);
    final countPtr = _library._alloc(8).cast<UintPtr>();
    try {
      final status = operation(
        _id,
        inputPtr,
        input.length,
        outputPtr,
        capacity,
        countPtr,
      );
      _library.check(status);
      return Uint8List.fromList(outputPtr.asTypedList(countPtr.value));
    } finally {
      _library.release(inputPtr, input.length);
      _library.release(outputPtr, capacity);
      _library.release(countPtr.cast<Uint8>(), 8);
    }
  }

  /// Encrypt one complete handshake or transport message with library nonces.
  Uint8List seal(Uint8List plaintext) {
    if (_closed) throw const NativePairingException(-8);
    try {
      return _run(plaintext, _library._write, plaintext.length + 192);
    } on NativePairingException {
      close();
      rethrow;
    }
  }

  /// Authenticate and decrypt exactly one message. Any failure closes it.
  Uint8List open(Uint8List ciphertext) {
    if (_closed) throw const NativePairingException(-8);
    final capacity = ciphertext.length > 192 ? ciphertext.length : 192;
    try {
      return _run(ciphertext, _library._read, capacity);
    } on NativePairingException {
      close();
      rethrow;
    }
  }

  Uint8List get localPublicKey {
    if (_closed) throw const NativePairingException(-8);
    final pointer = _library._alloc(32);
    try {
      _library.check(_library._public(_id, pointer));
      return Uint8List.fromList(pointer.asTypedList(32));
    } finally {
      _library.release(pointer, 32);
    }
  }

  ({Uint8List bindingAlias, Uint8List remote})? get completed {
    if (_closed) return null;
    final hash = _library._alloc(32);
    final remote = _library._alloc(32);
    final finished = _library._alloc(4).cast<Int32>();
    try {
      _library.check(_library._binding(_id, hash, remote, finished));
      if (finished.value != 1) return null;
      return (
        bindingAlias: Uint8List.fromList(hash.asTypedList(32)),
        remote: Uint8List.fromList(remote.asTypedList(32)),
      );
    } finally {
      _library.release(hash, 32);
      _library.release(remote, 32);
      _library.release(finished.cast<Uint8>(), 4);
    }
  }

  /// Returns the frozen full 32-byte handshake hash once finished.
  Uint8List get binding {
    final value = completed;
    if (value == null) throw const NativePairingException(-8);
    return value.bindingAlias;
  }

  /// Returns the actual key learned from the channel, never a caller claim.
  Uint8List get remoteStaticKey {
    final value = completed;
    if (value == null) throw const NativePairingException(-8);
    return value.remote;
  }
}

final class _Envelope {
  static const change = 1;
  static const ack = 2;

  static Uint8List encodeChange(PairChange change) {
    final id = Uint8List.fromList(utf8.encode(change.id));
    if (id.isEmpty ||
        id.length > 0xffff ||
        change.bytes.length > 32 * 1024 * 1024) {
      throw ArgumentError('Pair change envelope is invalid.');
    }
    // Type, 2-byte ID length, ID, payload. Payload follows the ID immediately.
    final result = Uint8List(3 + id.length + change.bytes.length);
    result[0] = _Envelope.change;
    result[1] = id.length >> 8;
    result[2] = id.length & 255;
    result.setAll(3, id);
    result.setAll(3 + id.length, change.bytes);
    return result;
  }

  static Uint8List encodeAck(String id) {
    final bytes = Uint8List.fromList(utf8.encode(id));
    if (bytes.isEmpty || bytes.length > 0xffff) {
      throw ArgumentError('Pair acknowledgement envelope is invalid.');
    }
    return Uint8List(3 + bytes.length)
      ..[0] = ack
      ..[1] = bytes.length >> 8
      ..[2] = bytes.length & 255
      ..setAll(3, bytes);
  }

  static ({int type, String id, Uint8List bytes}) decode(Uint8List frame) {
    if (frame.length < 3) {
      throw const FormatException('Pairing message is incomplete.');
    }
    final type = frame[0];
    final idLength = (frame[1] << 8) | frame[2];
    if (idLength == 0 || 3 + idLength > frame.length) {
      throw const FormatException('Pairing message has no valid identifier.');
    }
    final id = utf8.decode(frame.sublist(3, 3 + idLength));
    if (type != _Envelope.change &&
        (type != _Envelope.ack || frame.length != 3 + idLength)) {
      throw const FormatException('Pairing message type is invalid.');
    }
    return (
      type: type,
      id: id,
      bytes: Uint8List.fromList(frame.sublist(3 + idLength)),
    );
  }
}

/// Live native session behind the existing PairSession contract. The approval
/// is fixed once after dual approval; no diary is accepted before that binding.
final class NativePairSession implements PairSession, PairingUiSession {
  NativePairSession._(
    this._noise,
    this._wire,
    this.localKeyHandle,
    this._remote,
    this._binding,
  );

  final NativeNoiseSession _noise;
  final PairDuplex _wire;
  @override
  final String localKeyHandle;
  final Uint8List _remote;
  final Uint8List _binding;
  String? _approval;
  bool _closed = false;

  static Future<NativePairSession> connect({
    required NativePairingVault vault,
    required PairDuplex wire,
    required bool host,
    Uint8List? expectedRemote,
  }) async {
    final identity = await vault.identity();
    final noise = await NativeNoiseSession.start(
      vault,
      initiator: host,
      expectedRemote: expectedRemote,
    );
    try {
      final empty = Uint8List(0);
      if (host) {
        await wire.send(noise.seal(empty));
        final second = await wire.receive();
        if (second == null) throw const NativePairingException(-8);
        noise.open(second);
        await wire.send(noise.seal(empty));
      } else {
        final first = await wire.receive();
        if (first == null) throw const NativePairingException(-8);
        noise.open(first);
        await wire.send(noise.seal(empty));
        final third = await wire.receive();
        if (third == null) throw const NativePairingException(-8);
        noise.open(third);
      }
      final result = noise.completed;
      if (result == null) throw const NativePairingException(-8);
      return NativePairSession._(
        noise,
        wire,
        identity.handle,
        result.remote,
        result.bindingAlias,
      );
    } catch (_) {
      noise.close();
      wire.close();
      rethrow;
    }
  }

  /// The full 256-bit value both completed sessions must compare locally.
  @override
  Uint8List get handshakeHash => Uint8List.fromList(_binding);

  /// Actual learned remote static from this channel's completed handshake.
  @override
  Uint8List get remoteStaticKey => Uint8List.fromList(_remote);

  bool get finished => _noise.completed != null;

  @override
  void bindApproval(String approval) {
    if (approval.isEmpty) throw ArgumentError('Approval ID is required.');
    if (_approval != null) {
      throw StateError('This session already has an approval.');
    }
    _approval = approval;
  }

  @override
  String get approvalId => _approval ?? '';

  @override
  bool get isOpen => !_closed && _noise.isActive;

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _noise.close();
    _wire.close();
  }

  /// Passes an encrypted pre-approval control message over the same Noise
  /// channel as diary changes. No diary records are included.
  Future<Uint8List> _control(int type, Uint8List payload) async {
    if (!isOpen) throw const NativePairingException(-8);
    await _wire.send(_noise.seal(Uint8List.fromList([type, ...payload])));
    final reply = await _wire.receive();
    if (reply == null) throw const NativePairingException(-8);
    final clear = _noise.open(reply);
    if (clear.isEmpty || clear[0] != type) {
      throw const FormatException('Pairing control reply did not match.');
    }
    return Uint8List.fromList(clear.sublist(1));
  }

  /// Exchanges the currently displayed local diary identity after the live
  /// handshake and before approval. Both sides still approve explicitly.
  @override
  Future<String> exchangeProfile(String profileId) async {
    final bytes = Uint8List.fromList(utf8.encode(profileId));
    if (bytes.isEmpty || bytes.length > 256) {
      throw ArgumentError('Pairing profile identifier is invalid.');
    }
    return utf8.decode(await _control(3, bytes));
  }

  /// Both live peers must call this only after their own explicit approval.
  /// It confirms that the peer also chose to approve this exact session.
  @override
  Future<void> confirmApproval() async {
    await _control(4, Uint8List(0));
  }

  @override
  Future<void> sendCiphertext(Uint8List ciphertext) => _wire.send(ciphertext);

  @override
  Future<Uint8List?> receiveCiphertext() => _wire.receive();

  static const _chunk = 60000;
  static const _start = 1;
  static const _end = 2;
  static const _receipt = 4;

  Uint8List _sealReceipt(String receipt) => _noise.seal(
    Uint8List.fromList([_receipt, ..._Envelope.encodeAck(receipt)]),
  );

  @override
  Future<String?> sendChange(PairChange change) async {
    if (!isOpen || _approval == null) return null;
    try {
      final envelope = _Envelope.encodeChange(change);
      for (var offset = 0; offset < envelope.length; offset += _chunk) {
        final end = offset + _chunk < envelope.length
            ? offset + _chunk
            : envelope.length;
        final flags =
            (offset == 0 ? _start : 0) | (end == envelope.length ? _end : 0);
        final plain = Uint8List(1 + end - offset);
        plain[0] = flags;
        plain.setRange(1, plain.length, envelope, offset);
        await _wire.send(_noise.seal(plain));
      }
      final reply = await _wire.receive();
      if (reply == null) return null;
      final clear = _noise.open(reply);
      if (clear.length < 2 || clear[0] != _receipt) return null;
      final decoded = _Envelope.decode(Uint8List.sublistView(clear, 1));
      return decoded.type == _Envelope.ack && decoded.id == change.id
          ? decoded.id
          : null;
    } catch (_) {
      close();
      return null;
    }
  }
}

/// Accumulates authenticated fragment messages for one live native session.
/// The service merge runs only on the final fragment, and a sealed receipt is
/// returned only if that call reports a durable transaction commit.
final class NativePairingReceiver {
  NativePairingReceiver(this._session, {int? maxEnvelopeBytes})
    : _maxEnvelopeBytes = _boundedLimit(maxEnvelopeBytes);

  /// Type byte, two-byte identifier length, and at most one identifier.
  static const int _maxEnvelopeOverhead = 3 + 0xffff;

  static int _boundedLimit(int? requested) {
    final hardLimit = _maxEnvelopeOverhead + PortableSnapshot.maxBytes;
    final limit = requested ?? hardLimit;
    if (limit < 4 || limit > hardLimit) {
      throw ArgumentError.value(
        requested,
        'maxEnvelopeBytes',
        'Pairing envelope bound is outside the supported range.',
      );
    }
    return limit;
  }

  final NativePairSession _session;
  final int _maxEnvelopeBytes;
  final BytesBuilder _buffer = BytesBuilder(copy: false);
  bool _open = false;

  Uint8List? receive(
    String approval,
    Uint8List ciphertext,
    PairingService service,
  ) {
    try {
      final clear = _session._noise.open(ciphertext);
      if (clear.length < 2) {
        throw const FormatException('Pairing frame is incomplete.');
      }
      final flags = clear[0];
      final payload = Uint8List.sublistView(clear, 1);
      if ((flags & ~(NativePairSession._start | NativePairSession._end)) != 0) {
        throw const FormatException('Pairing frame flags are invalid.');
      }
      if ((flags & NativePairSession._start) != 0) {
        if (_open) throw const FormatException('Pairing frame restarted.');
        _open = true;
        _buffer.clear();
      } else if (!_open) {
        throw const FormatException('Pairing frame has no start.');
      }
      if (_buffer.length + payload.length > _maxEnvelopeBytes) {
        _session.close();
        throw const FormatException(
          'Pairing change exceeds the supported size.',
        );
      }
      _buffer.add(payload);
      if ((flags & NativePairSession._end) == 0) return null;
      final complete = _buffer.takeBytes();
      _open = false;
      final frame = _Envelope.decode(complete);
      if (frame.type != _Envelope.change) {
        throw const FormatException('Expected a paired change.');
      }
      final receipt = service.receive(approval, _session, (
        id: frame.id,
        bytes: frame.bytes,
      ));
      if (receipt == null) {
        throw StateError('The recipient did not commit the change.');
      }
      return _session._sealReceipt(receipt);
    } catch (_) {
      _open = false;
      _buffer.clear();
      rethrow;
    }
  }
}
