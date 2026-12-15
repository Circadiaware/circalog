import 'ids.dart';
import 'instant.dart';

enum LightStatus { ok, zero, unavailable, denied, stale, error }

/// Only a measurement has a value. A sensor without a sample clock may still report a fresh value, but its receipt is never promoted to a sample time.
final class LightReading {
  LightReading.measured({
    required this.source,
    required double lux,
    this.sampled,
    required this.received,
  }) : lux = lux == 0 ? 0 : lux,
       status = lux == 0 ? LightStatus.zero : LightStatus.ok {
    if (!lux.isFinite || lux < 0) throw ArgumentError.value(lux, 'lux');
  }

  LightReading.missing(
    this.status, {
    required this.source,
    this.sampled,
    required this.received,
  }) : lux = null {
    if (status == LightStatus.ok || status == LightStatus.zero) {
      throw ArgumentError.value(status, 'status', 'A measurement needs lux');
    }
  }

  final String source;
  final LightStatus status;
  final double? lux;
  final Instant? sampled;
  final Instant received;
  DateTime? get sampledAtUtc => sampled?.utc;
  DateTime get receivedAtUtc => received.utc;
}

/// One observation per tap, not per event: starting and ending the same night can yield different observations.
final class Observation {
  const Observation({
    required this.id,
    required this.personId,
    required this.reading,
    this.eventId,
    this.operationId,
    this.action,
  });

  final ObservationId id;
  final PersonId personId;
  final EventId? eventId;
  final OperationId? operationId;

  /// Original tap kind joined from the immutable operation receipt.
  final String? action;
  final LightReading reading;
}
