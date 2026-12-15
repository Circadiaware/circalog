import 'dart:io';

import 'package:circalog/app/app.dart';
import 'package:circalog/data/export_service.dart';
import 'package:circalog/data/import_service.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/person.dart';
import 'package:circalog/platform/exchange_files.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/exchange_fixture.dart';
import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late String path;
  late Directory folder;
  setUp(() async {
    path = await tempDatabasePath();
    folder = File(path).parent;
    addTearDown(() => removeDatabaseFiles(path));
  });

  test('desktop publication never replaces a chosen original or reports an unverified write', () async {
    final old = File('${folder.path}/existing.sqlite')
      ..writeAsStringSync('original');
    final cancelled = ExchangeFiles(choose: (_) => null);
    final bytes = Uint8List.fromList([1, 2, 3]);
    expect(await cancelled.save('sqlite', bytes), isNull);
    expect(await cancelled.open(), isNull);
    final files = ExchangeFiles(choose: (_) => folder.path);
    final saved = await files.save('sqlite', bytes);
    expect(File(saved!).readAsBytesSync(), bytes);
    expect(old.readAsStringSync(), 'original');
    expect(folder.listSync(), hasLength(2));
    final channel =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    channel.setMockMethodCallHandler(
      ExchangeFiles.channel,
      (call) async => Uint8List.fromList([1, 2]),
    );
    addTearDown(
      () => channel.setMockMethodCallHandler(ExchangeFiles.channel, null),
    );
    expect(
      const ExchangeFiles().save('sqlite', bytes),
      throwsA(isA<FileSystemException>()),
    );
  });

  Future<void> start(
    WidgetTester tester,
    ExchangeFiles files,
    Size size, {
    double scale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
    await tester.pumpWidget(
      CircalogApp(databasePath: path, exchangeFiles: files),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('more-data')),
      160,
      scrollable: find.byType(Scrollable).first,
    );
    await tap(tester, 'more-data');
  }

  testWidgets('shared ancestry requires approval before retention and export', (
    tester,
  ) async {
    const marker = 'EarlierInezProtocol';
    final db = await SqliteStore.open(path);
    await db.ensureDefaultTypes();
    final first = await startNight(db);
    final sleep = (await db.types()).firstWhere(
      (type) => type.id == first.typeId,
    );
    await db.updateEventType(sleep.copyWith(name: marker));
    await db.updateEventType(sleep.copyWith(name: 'Shared rest'));
    final leo = await db.createPerson(leoPerson());
    await closedSleep(db, leo.id, 'leo-sleep');
    final prior = db.exports.exportSnapshot(
      ExportScope.person,
      personId: leo.id,
    );
    expect(String.fromCharCodes(prior.bytes), contains(marker));
    db.settings.selectedPerson = first.personId;
    await db.close();
    await start(
      tester,
      ExchangeFiles(choose: (_) => folder.path),
      const Size(360, 720),
    );
    await tap(tester, 'reset-person');
    expect(find.textContaining(marker), findsOneWidget);
    await tap(tester, 'confirm-reset');
    final check = await SqliteStore.open(path);
    addTearDown(check.close);
    expect(await check.history(first.personId), hasLength(1));
    await tap(tester, 'approve-retention');
    await tap(tester, 'confirm-reset');
    expect(await check.history(first.personId), isEmpty);
    expect(await check.history(leo.id), hasLength(1));
    expect(
      check.imports
          .stage(prior.bytes)
          .importPreview({leo.id: leo.id})
          .counts
          .hasChanges,
      isFalse,
    );
    await tap(tester, 'export-household');
    expect(find.textContaining(marker), findsOneWidget);
    await tap(tester, 'write-file');
    Iterable<File> saved() => folder.listSync().whereType<File>().where(
      (f) => f.path.endsWith('.sqlite') && f.path != path,
    );
    expect(saved(), isEmpty);
    await tap(tester, 'approve-sharing');
    await tap(tester, 'write-file');
    final shared = PortableSnapshot.verify(saved().single.readAsBytesSync());
    expect(String.fromCharCodes(shared.bytes), contains(marker));
    expect(String.fromCharCodes(shared.bytes), isNot(contains(first.id.value)));
  });

  testWidgets(
    'review includes stage labels before sharing or reusing a template',
    (tester) async {
      final db = await SqliteStore.open(path);
      await db.ensureDefaultTypes();
      await startNight(db);
      final sleep = (await db.types()).firstWhere(
        (type) => type.id == sleepType().id,
      );
      await db.updateEventType(
        sleep.copyWith(stageLabels: ['Earlier private stage']),
      );
      await db.updateEventType(
        sleep.copyWith(stageLabels: ['Current private stage']),
      );
      await db.close();
      await start(
        tester,
        ExchangeFiles(choose: (_) => null),
        const Size(360, 720),
      );
      await tap(tester, 'export-person');
      expect(find.textContaining('Earlier private stage'), findsOneWidget);
      expect(find.textContaining('Current private stage'), findsOneWidget);
      await tap(tester, 'cancel-review');
      await tap(tester, 'reset-person');
      expect(find.textContaining('Earlier private stage'), findsNothing);
      expect(find.textContaining('Current private stage'), findsOneWidget);
    },
  );

  testWidgets(
    'phone: separate backup, cancel, named confirmation and full reset are reachable at large text',
    (tester) async {
      final db = await SqliteStore.open(path);
      await db.ensureDefaultTypes();
      await richNight(db);
      await db.createPerson(leoPerson());
      await db.close();
      final files = ExchangeFiles(choose: (_) => folder.path);
      await start(tester, files, const Size(360, 720), scale: 1.55);
      await tap(tester, 'reset-person');
      expect(find.textContaining('Inez'), findsWidgets);
      expect(find.textContaining('unsent'), findsOneWidget);
      expect(find.textContaining('other devices'), findsOneWidget);
      await tap(tester, 'reset-backup');
      await tap(tester, 'write-file');
      expect(find.textContaining('Verified'), findsWidgets);
      final saved = folder.listSync().whereType<File>().singleWhere(
        (f) => f.path.endsWith('.sqlite') && f.path != path,
      );
      final backup = PortableSnapshot.verify(saved.readAsBytesSync());
      expect(backup.counts['persons'], 1);
      expect(backup.counts['events'], 1);
      await tap(tester, 'cancel-review');
      final check = await SqliteStore.open(path);
      addTearDown(check.close);
      expect(await check.history(inezPerson().id), hasLength(1));
      await tap(tester, 'reset-person');
      final confirm = find.byKey(const Key('confirm-reset'));
      await tester.ensureVisible(confirm);
      await tester.pumpAndSettle();
      expect(tester.getSemantics(confirm).label, contains('Inez'));
      expect(tester.getSize(confirm).height, greaterThanOrEqualTo(48));
      await tap(tester, 'confirm-reset');
      expect(await check.history(inezPerson().id), isEmpty);
      expect(await check.countPersons(), 2);
      expect(find.textContaining('New participant'), findsWidgets);
      await tap(tester, 'reset-all');
      expect(find.textContaining('Leo'), findsWidgets);
      await tap(tester, 'confirm-reset');
      expect((await check.people()).single.displayName, 'Me');
      expect(saved.readAsBytesSync(), backup.bytes);
    },
  );

  testWidgets(
    'landscape: same-name owners remain distinguishable and manual offsets reach a cancellable preview',
    (tester) async {
      final db = await SqliteStore.open(path);
      await db.createPerson(inezPerson());
      await db.createPerson(
        const Person(id: PersonId('local'), displayName: 'Inez'),
      );
      db.settings.selectedPerson = inezPerson().id;
      await db.close();
      await start(
        tester,
        ExchangeFiles(choose: (_) => null),
        const Size(720, 360),
      );
      await tap(tester, 'convert-legacy');
      for (final entry in {
        'id': 'old-night',
        'start': '2026-10-25 01:30+02:00',
        'end': '2026-10-25 02:30+02:00',
        'gaps': '10 40',
      }.entries) {
        final field = find.byKey(Key('legacy-${entry.key}'));
        await tester.ensureVisible(field);
        await tester.enterText(field, entry.value);
        await tester.pumpAndSettle();
      }
      await tap(tester, 'preview-legacy');
      expect(find.textContaining('1 matched'), findsOneWidget);
      expect(find.textContaining('Sleep'), findsWidgets);
      await tap(tester, 'cancel-review');
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Log'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const Key('log-person'))).data,
        contains('p-inez'),
      );
      await tap(tester, 'person-switcher');
      expect(find.textContaining('Inez · local'), findsWidgets);
      await tap(tester, 'switch-local');
      expect(
        tester.widget<Text>(find.byKey(const Key('log-person'))).data,
        contains('local'),
      );
    },
  );

  testWidgets(
    'desktop: preview owner choice is required, Escape cancels, Enter confirms the reviewed bytes',
    (tester) async {
      final source = await diary();
      await richNight(source);
      final input = File('${folder.path}/incoming.sqlite')
        ..writeAsBytesSync(
          source.exports.exportSnapshot(ExportScope.household).bytes,
        );
      await start(
        tester,
        ExchangeFiles(choose: (save) => save ? folder.path : input.path),
        const Size(1100, 680),
      );
      final check = await SqliteStore.open(path);
      addTearDown(check.close);
      await tap(tester, 'open-file');
      expect(find.byKey(const Key('confirm-import')), findsNothing);
      await tap(tester, 'separate-p-inez');
      await tap(tester, 'preview-import');
      expect(find.textContaining('1 new'), findsWidgets);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(await check.countPersons(), 1);
      await tap(tester, 'open-file');
      await tap(tester, 'separate-p-inez');
      await tap(tester, 'preview-import');
      input.writeAsBytesSync([0]);
      final confirm = find.byKey(const Key('confirm-import'));
      await tester.ensureVisible(confirm);
      await tester.pumpAndSettle();
      final button = tester.widget<FilledButton>(confirm);
      button.focusNode!.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect((await check.history(inezPerson().id)).single.note, 'First night');
      expect(find.textContaining('Imported'), findsWidgets);
      await tap(tester, 'open-file');
      expect(find.textContaining('Choose another'), findsWidgets);
      expect(await check.countPersons(), 2);
    },
  );
}

Future<void> tap(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  expect(
    finder,
    findsOneWidget,
    reason:
        '$key on ${tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).join(", ")}',
  );
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}
