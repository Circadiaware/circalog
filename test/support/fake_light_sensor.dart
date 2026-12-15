import 'dart:async';

import 'package:circalog/domain/light.dart';
import 'package:circalog/platform/light_sensor.dart';

/// Deliberately allows results after disposal to exercise the late callback boundary.
final class FakeLightSensor implements LightSensor {
  FakeLightSensor({this.source = 'phone sensor'});

  @override
  final String source;
  final result = Completer<LightReading>();
  int reads = 0;
  int releases = 0;

  @override
  Future<LightCapability> capability() async => LightCapability.available;

  @override
  Future<LightReading> readOnce(Duration timeout) {
    reads++;
    return result.future;
  }

  @override
  Future<void> dispose() async {
    releases++;
  }
}
