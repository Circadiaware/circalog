import 'package:flutter/services.dart';

enum PairingQrScanStatus {
  scanned,
  cancelled,
  invalid,
  denied,
  unavailable,
  error,
}

final class PairingQrScanResult {
  const PairingQrScanResult(this.status, [this.bytes]);
  final PairingQrScanStatus status;
  final Uint8List? bytes;
}

/// Platform camera scanner. Android launches the real Camera2 preview activity
/// and returns only a canonical 32-byte binary v3-M QR value.
abstract interface class PairingQrScanner {
  Future<PairingQrScanResult> scan();
}

final class PlatformPairingQrScanner implements PairingQrScanner {
  const PlatformPairingQrScanner();

  static const _channel = MethodChannel('org.circalog/pairing_scan');

  @override
  Future<PairingQrScanResult> scan() async {
    try {
      final raw = await _channel.invokeMethod<Uint8List>('scan');
      if (raw == null) {
        return const PairingQrScanResult(PairingQrScanStatus.cancelled);
      }
      if (raw.length != 32) {
        return const PairingQrScanResult(PairingQrScanStatus.invalid);
      }
      return PairingQrScanResult(
        PairingQrScanStatus.scanned,
        Uint8List.fromList(raw),
      );
    } on PlatformException catch (error) {
      return PairingQrScanResult(switch (error.code) {
        'cancelled' => PairingQrScanStatus.cancelled,
        'invalid' => PairingQrScanStatus.invalid,
        'denied' => PairingQrScanStatus.denied,
        'unavailable' => PairingQrScanStatus.unavailable,
        _ => PairingQrScanStatus.error,
      });
    } on MissingPluginException {
      return const PairingQrScanResult(PairingQrScanStatus.unavailable);
    } catch (_) {
      return const PairingQrScanResult(PairingQrScanStatus.error);
    }
  }
}
