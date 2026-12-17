import 'package:flutter/services.dart';

enum SaveHapticCapability { available, unavailable }

/// Optional confirmation feedback after a local save has committed. Callers
/// must probe [capability] first and must never trigger this for a draft,
/// failed write or pre-commit optimistic state.
abstract interface class SaveHaptics {
  Future<SaveHapticCapability> capability();
  Future<void> confirmSave();
}

/// Native platform-channel adapter for the optional save haptic.
///
/// Every target probes the same channel; there is no Dart-side OS allow list.
/// Platforms whose native runner does not expose a generic haptic performer
/// report [SaveHapticCapability.unavailable] (or a missing plugin is treated
/// as unavailable), so the diary keeps working without vibration. Android
/// (`Vibrator`), iOS (`UIImpactFeedbackGenerator`) and macOS
/// (`NSHapticFeedbackManager`) provide native performers; desktop Windows and
/// Linux have no generic built-in haptic API and therefore stay silent rather
/// than claiming a capability they cannot provide.
final class PlatformSaveHaptics implements SaveHaptics {
  const PlatformSaveHaptics();

  static const MethodChannel _channel = MethodChannel('org.circalog/haptics');

  @override
  Future<SaveHapticCapability> capability() async {
    try {
      // The channel replies from the native capability check. Avoid an
      // artificial timeout timer here: optional feedback must never leave a
      // pending timer behind after a widget test or a fast save.
      final available = await _channel.invokeMethod<bool>('capability');
      return available == true
          ? SaveHapticCapability.available
          : SaveHapticCapability.unavailable;
    } on MissingPluginException {
      return SaveHapticCapability.unavailable;
    } catch (_) {
      return SaveHapticCapability.unavailable;
    }
  }

  @override
  Future<void> confirmSave() async {
    try {
      await _channel.invokeMethod<void>('confirmSave');
    } on MissingPluginException {
      // A platform without haptics is a supported, silent configuration.
    } catch (_) {
      // Optional feedback must never turn a confirmed save into a failure.
    }
  }
}
