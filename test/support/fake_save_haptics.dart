import 'dart:async';

import 'package:circalog/platform/haptics.dart';

/// Controllable capability-gated fake for save confirmation tests.
final class FakeSaveHaptics implements SaveHaptics {
  FakeSaveHaptics({
    this.capabilityResult = SaveHapticCapability.available,
    this.gate,
  });

  SaveHapticCapability capabilityResult;
  Completer<void>? gate;
  int capabilityChecks = 0;
  int confirmations = 0;
  bool failCapability = false;
  bool failConfirmation = false;

  @override
  Future<SaveHapticCapability> capability() async {
    capabilityChecks++;
    if (failCapability) {
      throw StateError('capability unavailable');
    }
    return capabilityResult;
  }

  @override
  Future<void> confirmSave() async {
    if (gate != null) {
      await gate!.future;
    }
    confirmations++;
    if (failConfirmation) {
      throw StateError('haptic channel failed');
    }
  }
}
