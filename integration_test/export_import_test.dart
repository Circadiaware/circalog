import 'dart:convert';
import 'dart:io';

import 'package:circalog/app/app.dart';
import 'package:circalog/data/export_service.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/features/log/log_controller.dart';
import 'package:circalog/features/log/log_screen.dart';
import 'package:circalog/platform/exchange_files.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import '../test/support/exchange_fixture.dart';
import '../test/support/fixtures.dart';
import '../test/support/temp_database.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Decision 0006: verify spoken controls separately under the widget binding.
  binding.platformDispatcher.semanticsEnabledTestValue = false;

  testWidgets(
    'one-tap correction, scoped backup, separate owner, deletion and replay on a second installation',
    (tester) => _Exchange.run(tester, (journey) async {
      final source = await SqliteStore.open(journey.source);
      await source.ensureDefaultTypes();
      final night = await richNight(source);
      await source.createPerson(leoPerson());
      source.settings.selectedPerson = night.personId;
      source.settings.write('auto_light', '0');
      source.settings.write('device-only', 'private-setting');
      await source.close();
      final db = sqlite3.open(journey.source);
      db.execute('INSERT INTO local_pairings VALUES (?,?,?)', [
        night.personId.value,
        'private-peer',
        'private-handle',
      ]);
      db.close();

      await journey.launch(journey.source);
      await journey.press('tile-t-coffee');
      final saved = journey.log.receipt as Saved;
      expect(find.text(saved.text), findsOneWidget);
      final coffee = saved.event;
      expect(coffee.start, morning);
      expect(coffee.personId, night.personId);
      await journey.press('receipt-edit');
      await tester.enterText(find.byKey(const Key('editor-note')), 'Decaf');
      await tester.pumpAndSettle();
      await journey.press('editor-save');
      await journey.launch(journey.source);
      expect((await journey.log.store.eventById(coffee.id))!.note, 'Decaf');
      await journey.data();
      final file = await journey.save('export-person');
      final bytes = file.readAsBytesSync();
      final snapshot = PortableSnapshot.verify(bytes);
      expect(snapshot.scope, ExportScope.person);
      expect(snapshot.counts['persons'], 1);
      expect(snapshot.counts['events'], 2);
      for (final sentinel in [
        'p-leo',
        'private-setting',
        'private-peer',
        'private-handle',
      ]) {
        expect(latin1.decode(bytes), isNot(contains(sentinel)));
      }

      await journey.launch(journey.target);
      final original = journey.log.person!.id;
      await journey.data();
      await journey.press('open-file');
      await journey.press('separate-p-inez');
      await journey.press('preview-import');
      expect(find.textContaining('Entries: 2 new'), findsOneWidget);
      expect(find.textContaining('open'), findsWidgets);
      await journey.press('cancel-review');
      await journey.launch(journey.target);
      expect(journey.log.people.single.id, original);
      await journey.data();
      await journey.press('open-file');
      await journey.press('separate-p-inez');
      await journey.press('preview-import');
      await journey.press('confirm-import');
      expect(find.textContaining('Imported.'), findsOneWidget);
      await journey.press('review-recovery');
      // Inez is now a possible destination, but must not be in the pre-import file.
      expect(find.textContaining('From file:'), findsOneWidget);
      expect(find.text('From file: Me · ${original.value}'), findsOneWidget);
      await journey.press('map-${original.value}-${original.value}');
      await journey.press('preview-import');
      expect(find.textContaining('· 0 entries'), findsOneWidget);
      expect(find.textContaining('p-inez'), findsNothing);
      await journey.press('cancel-review');
      await journey.launch(journey.target);
      expect(journey.log.person!.id, original);
      await journey.press('person-switcher');
      await journey.press('switch-p-inez');
      expect(journey.log.activeEvents.single.id, night.id);
      final reading = (await journey.log.store.observationsFor(night.personId))
          .single
          .reading;
      expect(reading.lux, 0);
      expect(reading.sampled, bedtime);
      expect(reading.received, morning);
      final corrected = (await journey.log.store.eventById(coffee.id))!;
      expect(corrected.note, 'Decaf');
      expect(corrected.start, morning);
      await journey.tab('History');
      await journey.press('history-delete-${coffee.id.value}');
      await journey.press('history-delete-confirm');
      expect(find.byKey(Key('history-${coffee.id.value}')), findsNothing);
      await journey.data();
      await journey.press('open-file');
      await journey.press('map-p-inez-p-inez');
      await journey.press('preview-import');
      expect(find.textContaining('Already present'), findsOneWidget);
      await journey.press('confirm-import');
      await journey.launch(journey.target);
      final history = await journey.log.store.history(
        night.personId,
        includeDeleted: true,
      );
      expect(history, hasLength(2));
      expect(history.singleWhere((e) => e.isDeleted).id, coffee.id);
      expect(
        (await journey.log.store.history(night.personId)).single.id,
        night.id,
      );
      expect((await journey.log.store.history(original)), isEmpty);
      expect(file.readAsBytesSync(), bytes);
    }),
    semanticsEnabled: false,
  );

  testWidgets(
    'empty definitions, whole household, CSV and both resets with fresh review',
    (tester) => _Exchange.run(tester, (journey) async {
      await journey.launch(journey.source);
      await journey.data();
      final templates = await journey.save('export-definitions');
      final empty = PortableSnapshot.verify(templates.readAsBytesSync());
      expect(empty.counts['event_types'], 2);
      expect(empty.counts['persons'], 0);
      expect(empty.counts['events'], 0);
      final other = await SqliteStore.open(journey.source);
      final original = other.settings.selectedPerson!;
      final night = await richNight(other);
      other.settings.selectedPerson = night.personId;
      await other.close();
      await journey.launch(journey.source);
      await journey.data();
      final csv = (await journey.save('csv-person')).readAsStringSync();
      expect(csv, contains('Sleep'));
      expect(csv, contains('First night'));
      final household = await journey.save('export-household');
      final before = household.readAsBytesSync();
      expect(PortableSnapshot.verify(before).counts['persons'], 2);
      await journey.press('reset-person');
      expect(find.textContaining('unsent'), findsOneWidget);
      await journey.press('confirm-reset');
      await journey.launch(journey.source);
      expect(journey.log.people.map((p) => p.id), contains(original));
      expect(journey.log.people, hasLength(2));
      expect(journey.log.person!.id, isNot(night.personId));
      expect(await journey.log.store.eventById(night.id), isNull);
      await journey.data();
      await journey.press('open-file');
      expect(find.byKey(const Key('separate-p-inez')), findsOneWidget);
      expect(find.byKey(const Key('confirm-import')), findsNothing);
      await journey.press('cancel-review');
      await journey.press('reset-all');
      await journey.press('confirm-reset');
      await journey.launch(journey.source);
      expect(journey.log.people.single.displayName, 'Me');
      expect(journey.log.person!.id, isNot(original));
      expect(await journey.log.store.questions(), isEmpty);
      expect(await journey.log.store.eventById(night.id), isNull);
      expect(household.readAsBytesSync(), before);
    }),
    semanticsEnabled: false,
  );
}

class _Exchange {
  _Exchange(this.tester, this.source, this.target, this.folder);
  final WidgetTester tester;
  final String source, target;
  final Directory folder;
  File? selected;

  static Future<void> run(
    WidgetTester tester,
    Future<void> Function(_Exchange) body,
  ) async {
    final source = await tempDatabasePath();
    final target = await tempDatabasePath();
    final folder = File(source).parent.createTempSync('exchange_');
    try {
      await body(_Exchange(tester, source, target, folder));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      for (final path in [source, target]) {
        await removeDatabaseFiles(path);
        expect(File(path).parent.existsSync(), isFalse);
      }
    }
  }

  LogController get log =>
      tester.widget<LogScreen>(find.byType(LogScreen)).controller;

  Future<void> launch(String path) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    // Replace only the interactive path selection. The app writes, closes, reads and verifies real files inside this test's own directory.
    await tester.pumpWidget(
      CircalogApp(
        databasePath: path,
        clock: fakeClockAt(morning),
        exchangeFiles: ExchangeFiles(
          choose: (save) => save ? folder.path : selected?.path,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(log.isLoaded, isTrue);
  }

  Future<void> tab(String label) => _tap(find.text(label).first);
  Future<void> press(String key) => _tap(find.byKey(Key(key)));
  Future<void> _tap(Finder finder) async {
    expect(finder, findsOneWidget);
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    expect(finder.hitTestable(), findsOneWidget);
    await tester.tap(finder);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> data() async {
    await tab('More');
    await tester.scrollUntilVisible(
      find.byKey(const Key('more-data')),
      160,
      scrollable: find.byType(Scrollable).first,
    );
    await press('more-data');
  }

  Future<File> save(String action) async {
    final before = folder.listSync().map((f) => f.path).toSet();
    await press(action);
    await press('write-file');
    expect(find.textContaining('Verified'), findsWidgets);
    return selected = folder.listSync().whereType<File>().singleWhere(
      (f) => !before.contains(f.path),
    );
  }
}
