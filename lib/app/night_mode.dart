import 'package:flutter/foundation.dart';

import '../data/settings_store.dart';

/// The device-local Night setting for Log.
///
/// Night hides the clock, elapsed time and their spoken labels until the person
/// explicitly reveals them. The person name, the next action and the save
/// status always remain visible, so a night check still says whose diary is
/// open, what the button will do and whether the last action saved.
///
/// The setting is stored in the existing `app_settings` table. No schema change
/// is required. It is device-local, like the selected person, and never travels
/// with an exported diary or a pairing exchange.
class NightMode extends ChangeNotifier {
  NightMode({bool enabled = false, SettingsStore? settings}) {
    _enabled = enabled;
    _settings = settings;
  }

  static const String settingKey = 'night_mode';

  bool _enabled = false;
  bool _revealed = false;
  SettingsStore? _settings;

  /// True while the app paints its ink-black night surface.
  bool get enabled => _enabled;

  /// True after the person explicitly asked to see the hidden times once.
  /// Revealing never changes the stored setting.
  bool get revealed => _revealed;

  /// True when time labels and their speech must be hidden.
  bool get hidesTime => _enabled && !_revealed;

  /// Reads the stored device setting. Called once the durable store is open.
  void loadFrom(SettingsStore settings) {
    _settings = settings;
    final stored = settings.read(settingKey) == '1';
    if (stored != _enabled) {
      _enabled = stored;
      _revealed = false;
      notifyListeners();
    }
  }

  void setEnabled(bool value) {
    if (_enabled == value) {
      return;
    }
    _enabled = value;
    _revealed = false;
    _settings?.write(settingKey, value ? '1' : '0');
    notifyListeners();
  }

  /// Shows the times in Night until the person hides them again or leaves
  /// Night. The setting itself stays on.
  void reveal() {
    if (!_enabled || _revealed) {
      return;
    }
    _revealed = true;
    notifyListeners();
  }

  void conceal() {
    if (!_revealed) {
      return;
    }
    _revealed = false;
    notifyListeners();
  }
}
