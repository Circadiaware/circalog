import '../../platform/path_provider_adapter.dart';
import 'native_pairing.dart';

/// Remove the device's protected pairing identity when a local reset leaves no
/// active approvals. Production callers pass no overrides; tests may supply a
/// synthetic directory and the compiled native library explicitly.
Future<void> clearDefaultPairingVault({
  String? directory,
  String? libraryPath,
}) async {
  final vault = NativePairingVault.open(
    directory ?? await defaultPairingVaultPath(),
    libraryPath: libraryPath,
  );
  await vault.clear();
}
