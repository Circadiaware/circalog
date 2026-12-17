import 'package:sqlite3/sqlite3.dart';

import '../domain/ids.dart';
import '../domain/type_order.dart';
import '../domain/undo.dart';

/// Device-local settings. The selected person is stored on this device only
/// and is never part of the diary records that an exchange would carry.
final class SettingsStore {
  SettingsStore(this._database);

  static const String selectedPersonKey = 'selected_person';
  static const String usageWindowKey = 'usage_window_days';
  static const String undoWindowKey = 'undo_window_minutes';
  static const String saveHapticsKey = 'save_haptics';

  final Database _database;

  PersonId? get selectedPerson {
    final rows = _database.select(
      'SELECT value FROM app_settings WHERE key = ?',
      <Object?>[selectedPersonKey],
    );
    if (rows.isEmpty) {
      return null;
    }
    return PersonId(rows.first['value']! as String);
  }

  set selectedPerson(PersonId? personId) {
    if (personId == null) {
      _database.execute('DELETE FROM app_settings WHERE key = ?', <Object?>[
        selectedPersonKey,
      ]);
      return;
    }
    _database.execute(
      'INSERT INTO app_settings (key, value) VALUES (?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value',
      <Object?>[selectedPersonKey, personId.value],
    );
  }

  String? read(String key) {
    final rows = _database.select(
      'SELECT value FROM app_settings WHERE key = ?',
      <Object?>[key],
    );
    return rows.isEmpty ? null : rows.first['value']! as String;
  }

  int get usageWindowDays {
    final raw = read(usageWindowKey);
    final parsed = int.tryParse(raw ?? '');
    return normalizeUsageWindowDays(parsed ?? defaultUsageWindowDays);
  }

  set usageWindowDays(int days) {
    write(usageWindowKey, normalizeUsageWindowDays(days).toString());
  }

  int get undoWindowMinutes {
    final raw = read(undoWindowKey);
    final parsed = int.tryParse(raw ?? '');
    return normalizeUndoWindowMinutes(parsed ?? defaultUndoWindowMinutes);
  }

  set undoWindowMinutes(int minutes) {
    write(undoWindowKey, normalizeUndoWindowMinutes(minutes).toString());
  }

  /// Optional vibration after a durable local save. The approved design calls
  /// the feedback optional but does not choose a default; it is enabled by
  /// default for new installations and can be turned off in More. Only a
  /// capable adapter can actually vibrate, so the preference never promises
  /// feedback that the current device cannot produce.
  bool get saveHaptics => read(saveHapticsKey) != '0';

  set saveHaptics(bool enabled) {
    write(saveHapticsKey, enabled ? '1' : '0');
  }

  void write(String key, String value) {
    _database.execute(
      'INSERT INTO app_settings (key, value) VALUES (?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value',
      <Object?>[key, value],
    );
  }

  void remove(String key) {
    _database.execute('DELETE FROM app_settings WHERE key = ?', <Object?>[key]);
  }
}
