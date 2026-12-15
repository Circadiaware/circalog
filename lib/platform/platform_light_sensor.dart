import 'dart:io';

import 'package:flutter/services.dart';

import '../domain/clock.dart';
import '../domain/ids.dart';
import '../domain/instant.dart';
import '../domain/light.dart';
import 'light_sensor.dart';

/// Native adapters return epoch microseconds at the sample and callback, not when Dart happens to process the message.
final class PlatformLightSensor implements LightSensor {
  static const _channel = MethodChannel('org.circalog/light');
  final _id = newId();
  bool _pending = false;
  bool _disposed = false;

  @override
  String get source => Platform.isAndroid ? 'phone sensor' : 'ambient sensor';

  @override
  Future<LightCapability> capability() async {
    try {
      final status = await _channel
          .invokeMethod<String>('capability')
          .timeout(const Duration(seconds: 2));
      return LightCapability.values.byName(status ?? 'error');
    } on MissingPluginException {
      return LightCapability.unavailable;
    } catch (_) {
      return LightCapability.error;
    }
  }

  Instant _instant(int us) {
    final utc = DateTime.fromMicrosecondsSinceEpoch(us, isUtc: true);
    return Instant(
      utc: utc,
      offsetMinutes: utc.toLocal().timeZoneOffset.inMinutes,
    );
  }

  @override
  Future<LightReading> readOnce(Duration timeout) async {
    if (_pending || _disposed) throw StateError('Light request is not idle');
    _pending = true;
    try {
      final response = await _channel.invokeMapMethod<String, Object?>(
        'readOnce',
        {'id': _id, 'timeoutMs': timeout.inMilliseconds},
      );
      final status = LightStatus.values.byName(response?['status'] as String);
      final sampled = response?['sampledUs'] as int?;
      final received = response?['receivedUs'] as int?;
      if (status == LightStatus.ok) {
        return LightReading.measured(
          source: source,
          lux: (response?['lux'] as num).toDouble(),
          sampled: sampled == null ? null : _instant(sampled),
          received: _instant(received!),
        );
      }
      return LightReading.missing(
        status,
        source: source,
        sampled: sampled == null ? null : _instant(sampled),
        received: received == null
            ? const SystemClock().now()
            : _instant(received),
      );
    } on MissingPluginException {
      return LightReading.missing(
        LightStatus.unavailable,
        source: source,
        received: const SystemClock().now(),
      );
    } catch (_) {
      return LightReading.missing(
        LightStatus.error,
        source: source,
        received: const SystemClock().now(),
      );
    } finally {
      _pending = false;
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    if (_pending) await _channel.invokeMethod<void>('cancel', {'id': _id});
  }
}
