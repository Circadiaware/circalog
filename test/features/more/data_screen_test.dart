import 'dart:convert';
import 'dart:io';

import 'package:circalog/app/app.dart';
import 'package:circalog/data/export_service.dart';
import 'package:circalog/data/import_service.dart';
import 'package:circalog/data/pairing/pairing_runtime.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/person.dart';
import 'package:circalog/domain/stage.dart';
import 'package:circalog/platform/exchange_files.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/exchange_fixture.dart';
import '../../support/fixtures.dart';
import '../../support/sleep_import_files.dart';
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
    PairingRuntime? runtime,
    Future<void> Function()? onResetPairingCustody,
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
      CircalogApp(
        databasePath: path,
        exchangeFiles: files,
        pairingRuntime: runtime,
        onResetPairingCustody: onResetPairingCustody,
      ),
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

  for (final (size, scale) in [
    (const Size(360, 720), 1.5),
    (const Size(1120, 720), 1.0),
  ]) {
    testWidgets(
      'sleep file requires an owner and can be corrected from History at $size',
      (tester) async {
        final db = await diary(path: path);
        final first = await db.createPerson(inezPerson());
        final second = await db.createPerson(leoPerson());
        final bytes = sleepZip({
          'sleep-export.csv': androidSleepFixture,
          'prefs.xml': '<fixture/>',
        });
        await start(
          tester,
          ExchangeFiles(openBytes: () async => bytes),
          size,
          scale: scale,
        );
        await tap(tester, 'open-sleep-file');
        final button = find.byKey(const Key('preview-sleep-import'));
        expect(tester.widget<FilledButton>(button).onPressed, isNull);
        await tap(tester, 'sleep-owner-${second.id.value}');
        await tester.ensureVisible(button);
        await tester.runAsync(() async {
          await tester.tap(button);
          for (var attempt = 0; attempt < 50; attempt++) {
            await tester.pump();
            if (find.byKey(const Key('confirm-import')).evaluate().isNotEmpty) {
              return;
            }
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
        });
        await tester.pumpAndSettle();
        expect(find.textContaining('Alarms, preferences'), findsOneWidget);
        expect(await db.history(second.id), isEmpty);
        await tap(tester, 'confirm-import');
        expect(
          find.textContaining('Imported into ${second.displayName}'),
          findsOneWidget,
        );
        final imported = (await db.history(second.id)).single;
        expect(await db.history(first.id), isEmpty);

        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.tap(find.text('Log').last);
        await tester.pumpAndSettle();
        await tap(tester, 'person-switcher');
        await tap(tester, 'switch-${second.id.value}');
        await tester.tap(find.text('History').last);
        await tester.pumpAndSettle();
        await tap(tester, 'history-${imported.id.value}');
        if (find
            .byKey(const Key('history-detail-edit'))
            .evaluate()
            .isNotEmpty) {
          await tap(tester, 'history-detail-edit');
        }
        final provenance = find.text('Imported from Sleep as Android');
        await tester.ensureVisible(provenance);
        await tester.tap(provenance);
        await tester.pumpAndSettle();
        expect(find.textContaining('3.25', findRichText: true), findsWidgets);

        final note = find.byKey(const Key('editor-note'));
        await tester.ensureVisible(note);
        await tester.enterText(note, 'Local correction');
        await tester.pumpAndSettle();
        await tap(tester, 'editor-save');
        final corrected = (await db.history(second.id)).single;
        expect(corrected.note, 'Local correction');
        expect(corrected.end, imported.end);
        expect((await db.detailsFor(corrected)).importedSource, isNotNull);
      },
    );
  }

  testWidgets(
    'a cancelled destination creates no association for a retired prompt',
    (tester) async {
      final db = await SqliteStore.open(path);
      addTearDown(db.close);
      await db.ensureDefaultTypes();
      final night = await startNight(db);
      await db.saveQuestion(mood);
      await start(
        tester,
        ExchangeFiles(choose: (_) => null),
        const Size(360, 720),
      );
      await tap(tester, 'export-person');
      await tap(tester, 'write-file');
      expect(find.textContaining('Save cancelled'), findsOneWidget);
      await tap(tester, 'cancel-review');
      await db.deleteQuestion(mood.id);
      final file = db.exports.exportSnapshot(
        ExportScope.person,
        personId: night.personId,
      );
      expect(latin1.decode(file.bytes), isNot(contains('Mood?')));
    },
  );

  for (final useRuntime in [true, false]) {
    for (final failing in [false, true]) {
      testWidgets(
        'full local reset invokes protected pairing custody cleanup (runtime=$useRuntime failure=$failing)',
        (tester) async {
          final runtime = _ResetRuntime()..fail = failing;
          var callbackClears = 0;
          await start(
            tester,
            ExchangeFiles(choose: (_) => folder.path),
            const Size(360, 720),
            runtime: useRuntime ? runtime : null,
            onResetPairingCustody: useRuntime
                ? null
                : () async {
                    callbackClears++;
                    if (failing) throw StateError('vault unavailable');
                  },
          );
          await tap(tester, 'reset-all');
          await tap(tester, 'confirm-reset');
          expect(runtime.cleared, useRuntime ? 1 : 0);
          expect(callbackClears, useRuntime ? 0 : 1);
          expect(
            find.textContaining(
              failing
                  ? 'protected pairing identity could not be removed'
                  : 'Local reset complete',
            ),
            findsWidgets,
          );
        },
      );
    }
  }

  for (final resetting in [false, true]) {
    testWidgets(
      'verified household save ${resetting ? 'before a cancelled reset' : 'from Data'} carries a later person retirement',
      (tester) async {
        final db = await diary(path: path);
        final night = await startNight(db);
        await db.saveQuestion(mood);
        await start(
          tester,
          ExchangeFiles(choose: (_) => folder.path),
          const Size(360, 720),
        );
        if (resetting) await tap(tester, 'reset-all');
        await tap(tester, resetting ? 'reset-backup' : 'export-household');
        await tap(tester, 'write-file');
        expect(find.textContaining('Verified'), findsWidgets);
        if (resetting) await tap(tester, 'cancel-review');
        await db.deleteQuestion(mood.id);
        final update = db.exports.exportSnapshot(
          ExportScope.person,
          personId: night.personId,
        );
        expect(
          db.imports.stage(update.bytes).warnings.join(),
          contains('Mood?'),
        );
      },
    );
  }

  testWidgets(
    'household cancellation, incomplete readback and CSV do not establish sharing',
    (tester) async {
      final db = await diary(path: path);
      final night = await startNight(db);
      await db.saveQuestion(mood);
      final channel =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      Uint8List? response;
      channel.setMockMethodCallHandler(ExchangeFiles.channel, (call) async {
        final args = call.arguments as Map;
        if ((args['name'] as String).endsWith('.csv')) return args['bytes'];
        return response;
      });
      addTearDown(
        () => channel.setMockMethodCallHandler(ExchangeFiles.channel, null),
      );
      await start(tester, const ExchangeFiles(), const Size(360, 720));
      await tap(tester, 'export-household');
      await tap(tester, 'write-file');
      expect(find.textContaining('Save cancelled'), findsOneWidget);
      response = Uint8List.fromList([1, 2]);
      await tap(tester, 'write-file');
      expect(find.textContaining('Save could not be verified'), findsOneWidget);
      await tap(tester, 'cancel-review');
      await tap(tester, 'csv-household');
      await tap(tester, 'write-file');
      expect(find.textContaining('Verified CSV'), findsOneWidget);
      await db.deleteQuestion(mood.id);
      final update = db.exports.exportSnapshot(
        ExportScope.person,
        personId: night.personId,
      );
      expect(update.counts['shared_questions'], 0);
      expect(latin1.decode(update.bytes).contains('Mood?'), isFalse);
    },
  );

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
    'phone: review duration tuples, their source and an unknown tag before committing and exporting once',
    (tester) async {
      await start(
        tester,
        ExchangeFiles(choose: (_) => folder.path),
        const Size(360, 720),
        scale: 1.55,
      );
      final check = await SqliteStore.open(path);
      addTearDown(check.close);
      final owner = check.settings.selectedPerson!;
      Future<void> field(String key, String value) async {
        final input = find.byKey(Key('legacy-$key'));
        expect(input, findsOneWidget);
        await tester.ensureVisible(input);
        await tester.enterText(input, value);
        await tester.pumpAndSettle();
      }

      Future<void> preview({bool validate = false}) async {
        await tap(tester, 'convert-legacy');
        await field('id', 'documented-night');
        await field('start', '2026-10-25 01:30+02:00');
        await field('end', '2026-10-25 03:30+02:00');
        if (validate) {
          await field('gaps', '10,30,2');
          await tap(tester, 'preview-legacy');
          expect(find.text('Review import'), findsNothing);
          expect(await check.history(owner), isEmpty);
        }
        await field('gaps', '10,30,1|60,5,0');
        await field('extra', '{"legacy":"original","score":7}');
        await field('tag-ids', 'unlisted-tag');
        await tap(tester, 'preview-legacy');
        expect(find.text('Review import'), findsOneWidget);
        expect(find.textContaining('2 matched · 1 uncertain'), findsOneWidget);
        expect(find.textContaining('30 min · tapped'), findsOneWidget);
        expect(find.textContaining('5 min · manual'), findsOneWidget);
        expect(
          find.textContaining('unknown tag ID unlisted-tag'),
          findsOneWidget,
        );
      }

      await preview(validate: true);
      await tap(tester, 'cancel-review');
      expect(await check.history(owner), isEmpty);
      expect(check.imports.hasRecovery, isFalse);
      await preview();
      await tap(tester, 'confirm-import');
      await preview();
      expect(find.textContaining('Already present'), findsOneWidget);
      await tap(tester, 'confirm-import');
      final event = (await check.history(owner)).single;
      final gaps = await check.interruptionsFor(event.id);
      expect(gaps.map((g) => g.knownDuration!.inMinutes), [30, 5]);
      expect(
        gaps.map((g) => g.start!.utc.difference(event.start.utc).inMinutes),
        [10, 60],
      );
      expect(gaps.map((g) => g.source), [StageSource.tap, StageSource.manual]);
      expect(await check.tags(), isEmpty);
      await tap(tester, 'export-person');
      await tap(tester, 'write-file');
      final file = folder.listSync().whereType<File>().singleWhere(
        (f) => f.path.endsWith('.sqlite') && f.path != path,
      );
      final backup = PortableSnapshot.verify(file.readAsBytesSync());
      backup.read((db) {
        final extra = jsonDecode(
          db
                  .select('SELECT additional_data FROM events')
                  .single['additional_data']
              as String,
        );
        expect(extra['legacy'], 'original');
        expect(extra['score'], 7);
        expect(extra['_legacy']['unmatched_tags'], ['unlisted-tag']);
        expect(
          db
              .select(
                'SELECT source FROM event_interruptions ORDER BY start_utc',
              )
              .map((r) => r['source']),
          ['tap', 'manual'],
        );
      });
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'documented duration tuples reach review instead of the endpoint error',
    (tester) async {
      await start(
        tester,
        ExchangeFiles(choose: (_) => null),
        const Size(360, 720),
      );
      await tap(tester, 'convert-legacy');
      for (final (key, value) in [
        ('id', 'uncertain-night'),
        ('start', '2026-10-25 01:30+02:00'),
        ('end', '2026-10-25 03:30+01:00'),
        ('gaps', '10,30,1|60,5,0'),
      ]) {
        final field = find.byKey(Key('legacy-$key'));
        await tester.ensureVisible(field);
        await tester.enterText(field, value);
        await tester.pumpAndSettle();
      }
      await tap(tester, 'preview-legacy');
      expect(find.text('Review import'), findsOneWidget);
      expect(find.textContaining('0 matched · 2 uncertain'), findsOneWidget);
      await tap(tester, 'confirm-import');
      final check = await SqliteStore.open(path);
      addTearDown(check.close);
      final event = (await check.history(check.settings.selectedPerson!))
          .single;
      expect(await check.interruptionsFor(event.id), isEmpty);
      final backup = check.exports.exportSnapshot(ExportScope.household);
      backup.read((db) {
        final extra = jsonDecode(
          db
                  .select('SELECT additional_data FROM events')
                  .single['additional_data']
              as String,
        );
        expect(extra['legacy']['holes'], '10,30,1|60,5,0');
      });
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

final class _ResetRuntime implements PairingRuntime {
  bool fail = false;
  int cleared = 0;

  @override
  Future<void> clearLocalReset() async {
    cleared++;
    if (fail) throw StateError('vault unavailable');
  }

  @override
  Future<Uint8List> identityPublicKey() => throw UnimplementedError();

  @override
  Future<({String host, int port})> startHosting({String? approvalId}) =>
      throw UnimplementedError();

  @override
  Future<PairingUiSession> acceptHost() => throw UnimplementedError();

  @override
  Future<PairingUiSession> join(String host, int port, {String? approvalId}) =>
      throw UnimplementedError();

  @override
  Future<String> approve(
    PairingUiSession session,
    PersonId localPerson,
    String remoteOwnerId,
  ) => throw UnimplementedError();

  @override
  Future<void> cancel() async {}

  @override
  Future<void> revoke(String approvalId) => throw UnimplementedError();

  @override
  Future<bool> syncNow(
    PairingUiSession session, {
    required bool host,
    required String approvalId,
    required PortableSnapshot snapshot,
  }) => throw UnimplementedError();

  @override
  List<PairingApprovalSummary> approvals() => const [];

  @override
  int conflictsFor(PersonId person) => 0;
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
