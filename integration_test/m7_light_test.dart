import 'dart:io';

import 'package:circalog/app/app.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/light.dart';
import 'package:circalog/features/light/light_capture.dart';
import 'package:circalog/features/log/log_controller.dart';
import 'package:circalog/features/log/log_screen.dart';
import 'package:circalog/platform/light_sensor.dart';
import 'package:circalog/platform/platform_light_sensor.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import '../test/support/light_journey.dart';
import '../test/support/temp_database.dart';
import 'support.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Match the native runner teardown workaround in decision 0006. Widget tests exercise the spoken Night labels separately.
  binding.platformDispatcher.semanticsEnabledTestValue = false;
  testWidgets('native capability, current Log tap and persistent opt-out', (
    tester,
  ) async {
    final path = await tempDatabasePath();
    try {
      final sensor = PlatformLightSensor();
      final capability = await sensor.capability();
      await sensor.dispose();
      // An absent channel and a present channel reporting no hardware look alike in the UI. Require registration on targets with a native adapter.
      if (Platform.isWindows || Platform.isAndroid || Platform.isLinux) {
        expect(
          await const MethodChannel('org.circalog/light')
              .invokeMethod<String>('capability')
              .timeout(const Duration(seconds: 4)),
          capability.name,
        );
      }
      debugPrint('Native ambient light: ${capability.name}');
      expect(capability, isNot(LightCapability.error));
      final tile = find.byKey(const Key('tile-t-coffee'));
      final toggle = find.byKey(const Key('light-toggle'));
      Future<LogController> open() async {
        await tester.pumpWidget(CircalogApp(databasePath: path));
        await pumpUntilFound(tester, tile);
        await tester.pumpAndSettle();
        return tester.widget<LogScreen>(find.byType(LogScreen)).controller;
      }

      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        expect(target.hitTestable(), findsOneWidget);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      final log = await open();
      final person = log.person!.id;
      expect(log.lightEnabled, isTrue);
      await tap(tile);
      final saved = log.receipt as Saved;
      expect(find.text(saved.text), findsOneWidget);
      await pumpUntilFound(
        tester,
        find.byKey(const Key('receipt-light')),
        timeout: const Duration(seconds: 6),
      );
      final row = (await log.store.observationsFor(person)).single;
      final reading = row.reading;
      debugPrint('Native observation: ${reading.status.name}');
      expect(row.eventId, saved.eventId);
      expect(row.operationId, isNotNull);
      expect(find.text(lightLabel(reading)), findsOneWidget);
      switch (capability) {
        case LightCapability.available:
          expect(reading.status, anyOf(LightStatus.ok, LightStatus.zero));
          expect(reading.lux, isNonNegative);
          if (reading.sampledAtUtc case final sample?) {
            expect(sample.isBefore(saved.event.start.utc), isFalse);
            expect(sample.isAfter(reading.receivedAtUtc), isFalse);
          }
        case LightCapability.unavailable:
          expect(reading.status, LightStatus.unavailable);
          expect(reading.lux, isNull);
        case LightCapability.denied:
          expect(reading.status, LightStatus.denied);
          expect(reading.lux, isNull);
        case LightCapability.error:
          fail('Capability check failed');
      }
      await tap(toggle);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      final next = await open();
      expect(next.lightEnabled, isFalse);
      await tap(tile);
      expect(next.receipt, isA<Saved>());
      expect(find.byKey(const Key('receipt-light')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      final reopened = await SqliteStore.open(path);
      try {
        expect(await reopened.countEvents(person), 2);
        final original = (await reopened.observationsFor(person)).single;
        expect(original.id, row.id);
        expect(original.reading.status, reading.status);
        expect(original.reading.lux, reading.lux);
        expect(original.reading.sampled, reading.sampled);
        expect(original.reading.received, reading.received);
      } finally {
        await reopened.close();
      }
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await removeDatabaseFiles(path);
      expect(File(path).parent.existsSync(), isFalse);
    }
  }, semanticsEnabled: false);

  testWidgets(
    'immediate Coffee edit keeps its draft as the controlled reading arrives',
    checkImmediateLightEdit,
    semanticsEnabled: false,
  );

  testWidgets(
    'controlled fractional and zero readings survive correction and reopen',
    checkLightJourney,
    semanticsEnabled: false,
  );
}
