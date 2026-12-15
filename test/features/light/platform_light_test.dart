import 'dart:async';

import 'package:circalog/domain/light.dart';
import 'package:circalog/platform/light_sensor.dart';
import 'package:circalog/platform/platform_light_sensor.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fixtures.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;
  const channel = MethodChannel('org.circalog/light');
  final sample = atUtc(2026, 12, 11, 23, 10, 60).utc;
  const limit = Duration(seconds: 2);
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('absent public adapter is unavailable, not zero', () async {
    final sensor = PlatformLightSensor();
    expect(await sensor.capability(), LightCapability.unavailable);
    final reading = await sensor.readOnce(limit);
    expect(reading.status, LightStatus.unavailable);
    expect(reading.lux, isNull);
    await sensor.dispose();
  });

  test('public channel retains fractional lux, sample and receipt, and refuses malformed readings', () async {
    final received = sample.add(const Duration(microseconds: 404321));
    final response = <String, Object?>{
      'status': 'ok',
      'lux': 0.6,
      'sampledUs': sample.microsecondsSinceEpoch,
      'receivedUs': received.microsecondsSinceEpoch,
    };
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => switch (call.method) {
        'capability' => 'available',
        'readOnce' => response,
        _ => null,
      },
    );
    Future<LightReading> read() async {
      final sensor = PlatformLightSensor();
      expect(await sensor.capability(), LightCapability.available);
      try {
        return await sensor.readOnce(limit);
      } finally {
        await sensor.dispose();
      }
    }

    final first = await read();
    expect(first.lux, 0.6);
    expect(first.sampledAtUtc, sample);
    expect(first.receivedAtUtc, received);
    response.remove('sampledUs');
    response['lux'] = 0;
    final zero = await read();
    expect(zero.status, LightStatus.zero);
    expect(zero.sampledAtUtc, isNull);
    for (final invalid in [null, -1, double.nan, double.infinity, '55']) {
      response['lux'] = invalid;
      expect((await read()).status, LightStatus.error);
    }
    response['status'] = 'denied';
    expect((await read()).status, LightStatus.denied);
    response['status'] = 'stale';
    response['lux'] = 7;
    final stale = await read();
    expect(stale.lux, isNull);
    expect(stale.status, LightStatus.stale);
  });

  test('overlapping native requests cancel only their own listener', () async {
    final pending = <String, Completer<Object?>>{};
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map;
      final id = args['id'] as String;
      if (call.method == 'cancel') {
        pending.remove(id)!.complete({'status': 'error'});
        return null;
      }
      expect(call.method, 'readOnce');
      expect(args['timeoutMs'], 2000);
      return (pending[id] = Completer<Object?>()).future;
    });
    final a = PlatformLightSensor();
    final b = PlatformLightSensor();
    final one = a.readOnce(limit);
    final two = b.readOnce(limit);
    expect(pending, hasLength(2));
    await a.dispose();
    await a.dispose();
    expect(pending, hasLength(1));
    expect((await one).status, LightStatus.error);
    pending.values.single.complete({
      'status': 'ok',
      'lux': 45,
      'receivedUs': sample.microsecondsSinceEpoch,
    });
    expect((await two).lux, 45);
    await b.dispose();
  });
}
