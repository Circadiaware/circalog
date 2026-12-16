import 'dart:typed_data';

import 'package:qr/qr.dart';

/// Encodes the finished binding for one pending session. The caller must
/// discard the image when the session changes or is cancelled.
QrImage pairingQr(Uint8List binding) {
  if (binding.length != 32) {
    throw ArgumentError.value(binding.length, 'binding length', 'Expected 32');
  }
  final payload = QrPayload.fromTypedData(Uint8List.fromList(binding));
  return QrImage(QrCode(payload: payload));
}
