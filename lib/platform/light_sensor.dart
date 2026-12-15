import '../domain/light.dart';

enum LightCapability { available, unavailable, denied, error }

/// Each instance owns at most one request. Capability checks must not subscribe. Disposing cancels only this request, including while awaiting an answer.
abstract interface class LightSensor {
  String get source;
  Future<LightCapability> capability();
  Future<LightReading> readOnce(Duration timeout);
  Future<void> dispose();
}
