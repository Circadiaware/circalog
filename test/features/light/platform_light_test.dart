import 'dart:async';
import 'dart:isolate';

import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/clock.dart';
import 'package:circalog/domain/light.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/features/log/log_controller.dart';
import 'package:circalog/platform/light_sensor.dart';
import 'package:circalog/platform/platform_light_sensor.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../support/delegating_store.dart';
import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

final class _FailingWrite extends DelegatingLocalStore {
  _FailingWrite(super.delegate, this.order);
  final List<String> order;

  @override
  Future<CommitResult> apply(DiaryOperation operation) {
    order.add('write');
    throw StateError('synchronous write failure');
  }
}

// Hold longer than the sensor deadline, but shorter than the diary's writer limit. The second connection must be able to release even if the UI isolate blocks.
Future<void> _holdWriter(String path, SendPort ready) => Isolate.run(() async {
  final writer = sqlite3.open(path);
  try {
    writer.execute('BEGIN IMMEDIATE');
    ready.send(null);
    await Future<void>.delayed(const Duration(milliseconds: 2600));
    writer.execute('COMMIT');
  } finally {
    writer.close();
  }
});

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;
  const channel = MethodChannel('org.circalog/light');
  final sample = atUtc(2026, 12, 11, 23, 10, 60).utc;
  const limit = Duration(seconds: 2);
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('readOnce reaches the channel before a synchronous failing write and is cancelled', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    final order = <String>[];
    final reply = Completer<Object?>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      order.add(call.method);
      if (call.method == 'readOnce') return reply.future;
      reply.complete({'status': 'error'});
      return null;
    });
    final log = LogController(
      store: _FailingWrite(store, order),
      clock: const SystemClock(),
      lightSensor: PlatformLightSensor.new,
    );
    try {
      await log.load();
      await log.onTapType(coffeeType().id);
      await Future<void>.delayed(Duration.zero);
      expect(log.receipt, isA<Failed>());
      expect(order, ['readOnce', 'write', 'cancel']);
      expect(await store.countEvents(log.person!.id), 0);
      expect(await store.observationsFor(log.person!.id), isEmpty);
    } finally {
      log.dispose();
      await store.close();
      await removeDatabaseFiles(path);
    }
  });

  test(
    'a contended diary allows a fresh channel callback before commit',
    () async {
      final path = await tempDatabasePath();
      final store = await SqliteStore.open(path);
      final log = LogController(
        store: store,
        clock: const SystemClock(),
        lightSensor: PlatformLightSensor.new,
      );
      final ready = ReceivePort();
      final watch = Stopwatch();
      late DateTime sampled;
      late DateTime received;
      final order = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        order.add(call.method);
        if (call.method != 'readOnce') return null;
        sampled = DateTime.now().toUtc();
        final dispatch = watch.elapsedMilliseconds;
        // Like a native callback, the response needs a turn of the event loop, not just a completed future at factory construction.
        await Future<void>.delayed(Duration.zero);
        received = DateTime.now().toUtc();
        order.add('callback');
        debugPrint(
          'readOnce: +$dispatch ms; callback +${watch.elapsedMilliseconds} ms',
        );
        return {
          'status': 'ok',
          'lux': 0.6,
          'sampledUs': sampled.microsecondsSinceEpoch,
          'receivedUs': received.microsecondsSinceEpoch,
        };
      });
      try {
        await log.load();
        final writer = _holdWriter(path, ready.sendPort);
        try {
          await ready.first.timeout(const Duration(seconds: 5));
          watch.start();
          await log.onTapType(coffeeType().id);
          order.add('saved');
          expect(watch.elapsed, greaterThan(limit));
          expect(log.receipt, isA<Saved>());
          await Future<void>.delayed(Duration.zero);
          expect(order, ['readOnce', 'callback', 'saved']);
          final row = (await store.observationsFor(log.person!.id)).single;
          expect(row.eventId, (log.receipt as Saved).eventId);
          expect(row.reading.status, LightStatus.ok);
          expect(row.reading.lux, 0.6);
          expect(row.reading.sampledAtUtc, sampled);
          expect(row.reading.receivedAtUtc, received);
        } finally {
          await writer;
        }
      } finally {
        ready.close();
        log.dispose();
        await store.close();
        await removeDatabaseFiles(path);
      }
    },
  );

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
