import 'dart:async';

import '../../app/format.dart';
import '../../data/local_store.dart';
import '../../domain/clock.dart';
import '../../domain/ids.dart';
import '../../domain/instant.dart';
import '../../domain/light.dart';
import '../../domain/operation.dart';
import '../../platform/light_sensor.dart';

/// Start sensing in parallel with a tap, but publish only after its transaction has committed. The event path never awaits this future.
final class LightCapture {
  LightCapture(this._store, this._clock, this._create);

  static const timeout = Duration(seconds: 2);
  final LocalStore _store;
  final Clock _clock;
  final LightSensor Function() _create;
  final _pending = <Completer<void>,PersonId>{};

  void cancelAll({PersonId? person}) {
    for (final cancellation in _pending.keys) {
      if (person != null && _pending[cancellation] != person) continue;
      if (!cancellation.isCompleted) cancellation.complete();
    }
  }

  Future<void> capture(
    DiaryOperation tap,
    Future<CommitResult> commit,
    void Function(LightReading? saved) report,
  ) async {
    final cancellation = Completer<void>();
    _pending[cancellation] = tap.personId;
    try {
      final reading = _read(tap, cancellation);
      final CommitResult result;
      try {
        result = await commit;
      } catch (_) {
        // The diary owns uncertain writes and retry. Never sample again for an old operation or attach a reading to an unconfirmed event.
        return;
      }
      if (result is! Committed || result.event.personId != tap.personId) return;
      final value = await reading;
      if (cancellation.isCompleted || value == null) return;
      try {
        await _store.saveObservation(
          Observation(
            id: ObservationId(newId()),
            personId: tap.personId,
            eventId: result.event.id,
            operationId: tap.operationId,
            reading: value,
          ),
        );
      } catch (_) {
        if (!cancellation.isCompleted) report(null);
        return;
      }
      if (!cancellation.isCompleted) report(value);
    } finally {
      _pending.remove(cancellation);
      if (!cancellation.isCompleted) cancellation.complete();
    }
  }

  Future<LightReading?> _read(
    DiaryOperation tap,
    Completer<void> cancellation,
  ) async {
    LightSensor? sensor;
    try {
      sensor = _create();
      final value = await Future.any<LightReading?>([
        sensor.readOnce(timeout),
        cancellation.future.then((_) => null),
      ]).timeout(timeout);
      if (value == null || value.lux == null) return value;
      final sample = value.sampledAtUtc ?? value.receivedAtUtc;
      if (sample.isBefore(tap.requestedAt) ||
          sample.isAfter(value.receivedAtUtc) ||
          value.receivedAtUtc.difference(tap.requestedAt) > timeout) {
        return LightReading.missing(
          LightStatus.stale,
          source: value.source,
          sampled: value.sampled,
          received: value.received,
        );
      }
      return value;
    } catch (_) {
      return LightReading.missing(
        LightStatus.error,
        source: sensor?.source ?? 'ambient sensor',
        received: _clock.now(),
      );
    } finally {
      // The sensor lifetime is bounded independently of a slow or failed event transaction. No cancellation failure can invalidate a committed event.
      try {
        await sensor?.dispose().timeout(timeout);
      } catch (_) {
        // Native requests also own an independent deadline and lifecycle cleanup.
      }
    }
  }
}

String lightLabel(LightReading reading, {bool hideTime = false}) {
  // Use the shortest round-tripping decimal. Rounding to a fixed number of places could turn a small positive measurement into darkness.
  final value = switch (reading.status) {
    LightStatus.ok =>
      '${reading.lux.toString().replaceFirst(RegExp(r'\.0$'), '')} lx',
    LightStatus.zero => '0 lx',
    LightStatus.unavailable => 'Light unavailable',
    LightStatus.denied => 'Light access denied',
    LightStatus.stale => 'Stale light reading',
    LightStatus.error => 'Light reading failed',
  };
  final summary = '$value · ${reading.source}';
  if (hideTime) return summary;
  final sample = reading.sampled;
  return sample == null
      ? '$summary · received ${clockLabel(reading.received)}'
      : '$summary · ${clockLabel(sample)}';
}

String lightDetails(Observation observation) {
  final reading = observation.reading;
  final action = switch (observation.action) {
    'start' => 'Start',
    'end' => 'End',
    'end-at-wake' => 'End at wake',
    'interruption-start' => 'Interruption',
    'interruption-resume' => 'Resume sleep',
    _ => null,
  };
  final description = lightLabel(reading, hideTime: true);
  return [
    action == null ? description : '$action · $description',
    if (reading.sampled case final sample?) 'sampled ${_exactTime(sample)}',
    'received ${_exactTime(reading.received)}',
  ].join('\n');
}

String _exactTime(Instant instant) {
  final offset = instant.offsetMinutes.abs();
  final hours = (offset ~/ 60).toString().padLeft(2, '0');
  final minutes = (offset % 60).toString().padLeft(2, '0');
  final wall = instant.local
      .toIso8601String()
      .split('T')
      .last
      .replaceFirst(RegExp(r'(\.000)?Z$'), '');
  return '${dateOnlyLabel(instant)} $wall ${instant.offsetMinutes < 0 ? '-' : '+'}$hours:$minutes';
}
