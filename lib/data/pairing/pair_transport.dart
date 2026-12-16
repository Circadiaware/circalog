import 'dart:typed_data';

typedef PairChange = ({String id, Uint8List bytes});

/// One verified live channel. A transport exposes this only after enrollment
/// or verified reconnect, using the peer key actually learned from that channel.
/// The local approval and both identity properties are fixed for the lifetime of the channel.
abstract interface class PairSession {
  bool get isOpen;
  String get approvalId;
  String get localKeyHandle;
  Uint8List get remoteStaticKey;

  /// Returns the change ID acknowledged on this session, or null if no
  /// acknowledgement arrived. Successful transmission alone is not receipt.
  Future<String?> sendChange(PairChange change);
}

/// A live ciphertext channel. Closing it stops every pending read or write.
abstract interface class PairDuplex {
  Future<void> send(Uint8List ciphertext);
  Future<Uint8List?> receive();
  void close();
}
