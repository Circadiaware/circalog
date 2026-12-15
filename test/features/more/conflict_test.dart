import 'package:circalog/app/app.dart';
import 'package:circalog/data/import_service.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/graph_model.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/features/analysis/analysis_screen.dart';
import 'package:circalog/features/more/conflict_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/conflict_fixture.dart';
import '../../support/exchange_fixture.dart';
import '../../support/fixtures.dart';
import '../../support/temp_database.dart';
import '../../support/wake_fixtures.dart';

void main() {
  final owner = inezPerson().id;
  late String path;
  late SqliteStore local, remote;
  setUp(() async {
    path = await tempDatabasePath();
    addTearDown(() => removeDatabaseFiles(path));
    local = await diary(path: path);
    remote = await diary();
    await forkFriday(local, remote);
    previewFile(local, personFile(remote)).importApply();
  });

  Finder key(String value) => find.byKey(Key(value));
  Future<void> tap(WidgetTester tester, Finder finder) async {
    expect(finder, findsOneWidget);
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    expect(finder.hitTestable(), findsOneWidget);
    await tester.tap(finder);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> launch(WidgetTester tester) async {
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      CircalogApp(databasePath: path, clock: fakeClockAt(fixedEnd)),
    );
    await tester.pumpAndSettle();
  }

  Future<void> compare(WidgetTester tester) async {
    await tap(tester, find.text('More').first);
    await tester.scrollUntilVisible(
      key('more-data'),
      160,
      scrollable: find.byType(Scrollable).first,
    );
    await tap(tester, key('more-data'));
    await tap(tester, key('differences'));
    await tap(tester, find.text('Inez · Sleep'));
    expect(
      find.text(
        'Two starts for Friday · This device 23:00 / File 23:15 · End 07:10',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Previous 23:10'), findsOneWidget);
    expect(find.textContaining('02:00–02:20'), findsWidgets);
    expect(find.textContaining('excluded from settled totals'), findsWidgets);
  }

  Future<void> analysis(WidgetTester tester, {required bool disputed}) async {
    await tap(tester, find.text('Graphs').first);
    await tap(tester, key('graph-analysis'));
    final controller = tester
        .state<AnalysisScreenState>(find.byType(AnalysisScreen))
        .controller;
    expect(
      controller.stats.excludedDisputedIds,
      disputed ? [(await local.history(owner)).single.id] : isEmpty,
    );
    expect(
      controller.stats.countsByType[sleepType().id],
      disputed ? isNull : 1,
    );
    final label = disputed
        ? find.textContaining('Disputed night')
        : key('stats-no-exclusions');
    await tester.scrollUntilVisible(
      label,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(label, findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
  }

  for (final side in VersionChoice.values) {
    testWidgets(
      'choose ${side.name} from More; the saved version and both parents survive restart',
      (tester) async {
        final pending = local.imports.conflicts.single;
        await launch(tester);
        await compare(tester);
        await tap(tester, key('keep-${side.name}'));
        expect(find.textContaining('Resolution saved'), findsOneWidget);
        await launch(tester);
        expect(local.imports.conflicts, isEmpty);
        final chosen = (await local.history(owner)).single;
        expect(
          chosen.start,
          side == VersionChoice.local ? laptopStart : phoneStart,
        );
        expect(chosen.end, fixedEnd);
        personFile(local).read((raw) {
          final revision = raw.select(
            'SELECT * FROM event_revisions WHERE revision_id=?',
            [chosen.revisionId.value],
          ).single;
          expect(
            [revision['parent_revision_id'], revision['second_parent_id']],
            [pending.localId, pending.incomingId],
          );
        });
      },
    );
  }
  testWidgets(
    'Decide later retains a midnight edit on a narrow phone and analysis counts it only after resolution',
    (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });
      await launch(tester);
      await analysis(tester, disputed: true);
      await compare(tester);
      await tap(tester, key('another-start'));
      const draft = '2026-12-12 00:05';
      await tester.enterText(key('conflict-start'), draft);
      await tester.pumpAndSettle();
      await tap(tester, find.text('Decide later'));
      expect(local.imports.review(local.imports.conflicts.single).draft, draft);
      expect((await local.history(owner)).single.start, laptopStart);
      await launch(tester);
      await compare(tester);
      expect(
        tester.widget<TextField>(key('conflict-start')).controller!.text,
        draft,
      );
      tester.view.physicalSize = const Size(800, 400);
      await tester.pumpAndSettle();
      await tap(tester, key('save-start'));
      expect(find.textContaining('Resolution saved'), findsOneWidget);
      expect(local.imports.conflicts, isEmpty);
      final chosen = (await local.history(owner)).single;
      expect(chosen.start, saturdayStart);
      expect(chosen.end, fixedEnd);
      expect((await local.interruptionsFor(chosen.id)).single.start, gapStart);
      tester.view.physicalSize = const Size(400, 800);
      await launch(tester);
      await analysis(tester, disputed: false);
    },
  );
  testWidgets(
    'Escape and invalid dates keep the draft, both alternatives and the original end',
    (tester) async {
      await launch(tester);
      await compare(tester);
      await tap(tester, key('another-start'));
      for (final text in ['2026-02-31 00:15', '2026-12-12 07:11']) {
        await tester.enterText(key('conflict-start'), text);
        await tester.pumpAndSettle();
        expect(
          tester.widget<FilledButton>(key('save-start')).onPressed,
          isNull,
        );
        expect(
          local.imports.review(local.imports.conflicts.single).draft,
          text,
        );
      }
      await tester.enterText(key('conflict-start'), '2026-12-12 03:00');
      await tester.pumpAndSettle();
      expect(find.textContaining('outside'), findsWidgets);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Review conflicts'), findsOneWidget);
      expect(
        local.imports.review(local.imports.conflicts.single).draft,
        '2026-12-12 03:00',
      );
      expect((await local.history(owner)).single.end, fixedEnd);
    },
  );
  testWidgets(
    'known device labels, missing and repeated local time require a valid occurrence',
    (tester) async {
      final review = local.imports.review(local.imports.conflicts.single);
      final zone = GraphZone(
        offsetMinutes: 60,
        transitions: [
          ZoneTransition(
            utc: DateTime.utc(2026, 3, 29, 1),
            offsetMinutesAfter: 120,
          ),
          ...dstZone().transitions,
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ConflictScreen(
            review: review,
            zone: zone,
            localLabel: 'Laptop',
            incomingLabel: 'Phone',
          ),
        ),
      );
      expect(
        find.text(
          'Two starts for Friday · Laptop 23:00 / Phone 23:15 · End 07:10',
        ),
        findsOneWidget,
      );
      await tap(tester, key('another-start'));
      await tester.enterText(key('conflict-start'), '2026-03-29 02:30');
      await tester.pumpAndSettle();
      expect(find.textContaining('skipped'), findsOneWidget);
      expect(tester.widget<FilledButton>(key('save-start')).onPressed, isNull);
      await tester.enterText(key('conflict-start'), '2026-12-11 02:30');
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(key('save-start')).onPressed, isNull);
      await tap(tester, find.textContaining('Second occurrence'));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        MaterialApp(
          home: ConflictScreen(
            review: local.imports.review(local.imports.conflicts.single),
            zone: zone,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<FilledButton>(key('save-start')).onPressed,
        isNotNull,
      );
      await tap(tester, key('save-start'));
      expect(
        (await local.history(owner)).single.start.utc,
        DateTime.utc(2026, 12, 11, 1, 30),
      );
    },
  );
  testWidgets('intervening correction cannot be replaced from a stale screen', (
    tester,
  ) async {
    await launch(tester);
    await compare(tester);
    await annotate(
      local,
      (await local.history(owner)).single,
      'Keep this correction',
    );
    await tap(tester, key('keep-incoming'));
    expect(find.textContaining('diary changed'), findsOneWidget);
    expect((await local.history(owner)).single.note, 'Keep this correction');
    expect(local.imports.conflicts, hasLength(1));
  });
  testWidgets(
    'History flags the exact disputed entry until it is resolved; leaving with Back changes neither version',
    (tester) async {
      final id = (await local.history(owner)).single.id;
      await launch(tester);
      await tap(tester, find.text('History').first);
      expect(
        find.descendant(
          of: key('history-${id.value}'),
          matching: find.textContaining('Disputed'),
        ),
        findsOneWidget,
      );
      final comparison = local.imports.conflicts.single;
      await compare(tester);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(local.imports.conflicts.single, comparison);
      await tap(tester, find.text('Inez · Sleep'));
      await tap(tester, key('keep-local'));
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(tester, find.text('History').first);
      expect(key('history-${id.value}'), findsOneWidget);
      expect(find.textContaining('Disputed'), findsNothing);
    },
  );
  testWidgets(
    'a competing deletion is explicit, never a choice between two identical starts',
    (tester) async {
      final edited = (await remote.history(owner)).single;
      await remote.apply(
        DeleteEvent(
          operationId: const OperationId('delete-away'),
          personId: owner,
          requestedAt: fixedEnd.utc,
          eventId: edited.id,
          expectedRevision: edited.revisionId,
        ),
      );
      previewFile(local, personFile(remote)).importApply();
      await launch(tester);
      await tap(tester, find.text('More').first);
      await tap(tester, key('more-data'));
      await tap(tester, key('differences'));
      await tap(tester, find.text('Inez · Sleep'));
      expect(find.text('Review a deletion'), findsOneWidget);
      await tap(tester, find.text('Keep deletion · File'));
      expect(await local.history(owner), isEmpty);
      expect(local.imports.conflicts, isEmpty);
    },
  );
  testWidgets(
    'shared change requires separate confirmation and keeps the selected label',
    (tester) async {
      await local.updateEventType(sleepType().copyWith(name: 'Night at home'));
      await remote.updateEventType(sleepType().copyWith(name: 'Night away'));
      previewFile(local, personFile(remote)).importApply();
      await launch(tester);
      await tap(tester, find.text('More').first);
      await tap(tester, key('more-data'));
      await tap(tester, key('differences'));
      await tap(tester, find.textContaining('Shared definition'));
      expect(find.textContaining('Night at home'), findsWidgets);
      expect(find.textContaining('Night away'), findsWidgets);
      expect(
        tester.widget<OutlinedButton>(key('keep-incoming')).onPressed,
        isNull,
      );
      await tap(tester, key('approve-shared'));
      await tap(tester, key('keep-incoming'));
      expect((await local.eventTypeById(sleepType().id))!.name, 'Night away');
      expect(local.imports.conflicts.single.family, isNull);
    },
  );
}
