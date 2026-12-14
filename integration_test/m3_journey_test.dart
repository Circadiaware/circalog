import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'package:circalog/app/app.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/stage.dart';

import 'support.dart';

/// Task 3.4 Windows journey: four explicit stages, a dated gap and an unknown
/// placement, an anchored correction that flags an out-of-range gap, and an end
/// at wake. It uses a dedicated test database and never opens the real diary.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Test-harness workaround for the Flutter 3.50.3 Windows teardown crash:
  // platform semantics flips true after the tester handle is disposed. The
  // override below and semanticsEnabled:false on each testWidgets call keep the
  // integration binding out of platform accessibility. Widget tests still cover
  // semantics; real Windows Narrator/UIA enablement is not exercised here.
  binding.platformDispatcher.semanticsEnabledTestValue = false;

  // Flutter 3.50.3 Windows teardown flips platform semantics true after the
  // tester-owned handle is disposed, tripping the SemanticsHandle assertion and
  // crashing flutter_windows.dll. Widget tests still cover semantics.
  testWidgets('stages, gaps and an anchored correction work through Windows', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final path = integrationTestDatabasePath(name: 'm3-stages');
    deleteDatabaseFiles(path);

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final offset = now.timeZoneOffset.inMinutes;
    Instant at(DateTime local) {
      return Instant(utc: local.toUtc(), offsetMinutes: offset);
    }

    String stamp(DateTime local) {
      String two(int value) => value.toString().padLeft(2, '0');
      return '${local.year}-${two(local.month)}-${two(local.day)} '
          '${two(local.hour)}:${two(local.minute)}';
    }

    final seed = await SqliteStore.open(path);
    final person = await seed.ensureDefaultPerson();
    await seed.ensureDefaultTypes();
    final opened = (await seed.apply(
      StartEvent(
        operationId: OperationId('op-m3-journey-start'),
        personId: person.id,
        requestedAt: at(DateTime(
          yesterday.year,
          yesterday.month,
          yesterday.day,
          23,
          10,
        )).utc,
        typeId: const EventTypeId('t-sleep'),
        start: at(DateTime(
          yesterday.year,
          yesterday.month,
          yesterday.day,
          23,
          10,
        )),
      ),
    ) as Committed).event;
    var sealedNight = (await seed.apply(
      EndEvent(
        operationId: OperationId('op-m3-journey-end'),
        personId: person.id,
        requestedAt: at(DateTime(
          today.year,
          today.month,
          today.day,
          7,
          10,
        )).utc,
        eventId: opened.id,
        end: at(DateTime(
          today.year,
          today.month,
          today.day,
          7,
          10,
        )),
        expectedRevision: opened.revisionId,
      ),
    ) as Committed).event;
    sealedNight = (await seed.apply(
      AddInterruption.known(
        operationId: OperationId('op-m3-journey-gap'),
        personId: person.id,
        requestedAt: at(DateTime(
          today.year,
          today.month,
          today.day,
          8,
          0,
        )).utc,
        eventId: sealedNight.id,
        start: at(DateTime(
          today.year,
          today.month,
          today.day,
          2,
          0,
        )),
        end: at(DateTime(
          today.year,
          today.month,
          today.day,
          2,
          20,
        )),
        expectedRevision: sealedNight.revisionId,
      ),
    ) as Committed).event;
    sealedNight = (await seed.apply(
      AddInterruption.unknown(
        operationId: OperationId('op-m3-journey-unknown'),
        personId: person.id,
        requestedAt: at(DateTime(
          today.year,
          today.month,
          today.day,
          8,
          1,
        )).utc,
        eventId: sealedNight.id,
        durationMinutes: 15,
        expectedRevision: sealedNight.revisionId,
      ),
    ) as Committed).event;
    final seededId = sealedNight.id;
    await seed.close();

    await tester.pumpWidget(CircalogApp(databasePath: path));
    await pumpUntilFound(tester, find.text('Start sleep'));

    // History -> seeded night -> four stages and an anchored correction.
    await tester.tap(find.text('History').first);
    await pumpUntilFound(tester, find.text('Me · Sleep'));
    await tester.tap(find.text('Me · Sleep').first);
    await tester.pumpAndSettle();
    if (find.byKey(const Key('editor-start')).evaluate().isEmpty) {
      await tester.tap(find.byKey(const Key('history-detail-edit')));
    }
    await pumpUntilFound(tester, find.text('Edit entry'));

    await tester.enterText(
      find.byKey(const Key('stage-inBed')),
      stamp(DateTime(
        yesterday.year,
        yesterday.month,
        yesterday.day,
        22,
        50,
      )),
    );
    await tester.enterText(
      find.byKey(const Key('stage-sleepStart')),
      stamp(DateTime(
        yesterday.year,
        yesterday.month,
        yesterday.day,
        23,
        10,
      )),
    );
    await tester.enterText(
      find.byKey(const Key('stage-wake')),
      stamp(DateTime(
        today.year,
        today.month,
        today.day,
        7,
        0,
      )),
    );
    await tester.enterText(
      find.byKey(const Key('stage-outOfBed')),
      stamp(DateTime(
        today.year,
        today.month,
        today.day,
        7,
        10,
      )),
    );
    await tester.enterText(
      find.byKey(const Key('editor-start')),
      stamp(DateTime(
        today.year,
        today.month,
        today.day,
        2,
        30,
      )),
    );
    await tester.pump();
    await pumpUntilFound(
      tester,
      find.byKey(const Key('editor-correction-flags')),
    );
    expect(find.textContaining('outside'), findsOneWidget);
    await tester.tap(find.byKey(const Key('editor-save')));
    await pumpUntilGone(tester, find.byKey(const Key('editor-start')));
    await pumpUntilFound(tester, find.textContaining('02:30'));

    // Log: a new night with start interruption, resume, an unknown gap and an
    // explicit end at wake.
    await tester.tap(find.text('Log').first);
    await pumpUntilFound(tester, find.text('Start sleep'));
    await tester.tap(find.byKey(const Key('tile-t-sleep')));
    await pumpUntilFound(tester, find.textContaining('Sleep saved'));
    await tester.tap(find.byKey(const Key('interruption-t-sleep')));
    await pumpUntilFound(tester, find.textContaining('Interruption started'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(const Key('resume-t-sleep')));
    await pumpUntilFound(tester, find.textContaining('Sleep resumed'));
    await tester.tap(find.byKey(const Key('add-interruption-t-sleep')));
    await pumpUntilFound(tester, find.byKey(const Key('interruption-dialog')));
    await tester.tap(find.byKey(const Key('interruption-unknown')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('interruption-minutes')), '15');
    await tester.tap(find.byKey(const Key('interruption-save')));
    await pumpUntilFound(tester, find.textContaining('About 15 min saved'));
    await tester.tap(find.byKey(const Key('end-at-wake-t-sleep')));
    await pumpUntilFound(tester, find.textContaining('ended at wake'));
    await pumpUntilFound(tester, find.text('Start sleep'));

    // Durable verification through the same store the app used.
    final verified = await SqliteStore.open(path);
    final events = await verified.history(person.id);
    final corrected = events.singleWhere((event) => event.id == seededId);
    expect(corrected.start.local.hour, 2);
    expect(corrected.start.local.minute, 30);
    expect(corrected.end!.local.hour, 7);
    expect(corrected.end!.local.minute, 10);
    final stages = await verified.stagesFor(seededId);
    expect(stages, hasLength(4));
    expect(stages.map((stage) => stage.kind), <StageKind>[
      StageKind.inBed,
      StageKind.sleepStart,
      StageKind.wake,
      StageKind.outOfBed,
    ]);
    final sealedGaps = await verified.interruptionsFor(seededId);
    expect(sealedGaps, hasLength(2));
    final known = sealedGaps.singleWhere((gap) => !gap.placementUnknown);
    expect(known.start!.local.hour, 2);
    expect(known.start!.local.minute, 0);
    expect(known.end!.local.minute, 20);
    final uncertain = sealedGaps.singleWhere((gap) => gap.placementUnknown);
    expect(uncertain.start, isNull);
    expect(uncertain.durationMinutes, 15);

    final newNight = events.singleWhere(
      (event) => event.id != seededId && event.end != null,
    );
    final newGaps = await verified.interruptionsFor(newNight.id);
    expect(
      newGaps.singleWhere((gap) => gap.placementUnknown).durationMinutes,
      15,
    );
    expect(
      newGaps.where((gap) => !gap.placementUnknown),
      hasLength(1),
    );
    await verified.close();

    final raw = sqlite3.open(path);
    expect(raw.select('PRAGMA integrity_check').first.values.first, 'ok');
    expect(raw.select('PRAGMA foreign_key_check'), isEmpty);
    raw.close();
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    deleteDatabaseFiles(path);
  }, semanticsEnabled: false);
}
