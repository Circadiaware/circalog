import 'dart:convert';
import 'dart:io';

import 'package:circalog/app/app.dart';
import 'package:circalog/data/export_service.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/question.dart';
import 'package:circalog/domain/stage.dart';
import 'package:circalog/domain/wake_series.dart';
import 'package:circalog/features/analysis/analysis_screen.dart';
import 'package:circalog/features/log/log_controller.dart';
import 'package:circalog/features/log/log_screen.dart';
import 'package:circalog/platform/exchange_files.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import '../test/support/conflict_fixture.dart';
import '../test/support/exchange_fixture.dart';
import '../test/support/fixtures.dart';
import '../test/support/temp_database.dart';
import '../test/support/wake_fixtures.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Decision 0006: verify spoken controls separately under the widget binding.
  binding.platformDispatcher.semanticsEnabledTestValue = false;

  testWidgets(
    'Friday file conflict: compare, defer, reopen, correct across midnight, return and replay',
    (tester) => _Exchange.run(tester, (journey) async {
      final a = await SqliteStore.open(journey.source);
      final b = await SqliteStore.open(journey.target);
      late EventId night;
      try {
        await a.ensureDefaultTypes();
        await b.ensureDefaultTypes();
        night = (await forkFriday(a, b)).id;
      } finally {
        await a.close();
        await b.close();
      }

      Future<SqliteStore> open(String path) async {
        await journey.launch(path, at: fixedEnd);
        expect(journey.log.person!.id, inezPerson().id);
        return journey.log.store as SqliteStore;
      }

      Future<void> preview(File file) async {
        journey.selected = file;
        await journey.data();
        await journey.press('open-file');
        await journey.press('map-p-inez-p-inez');
        await journey.press('preview-import');
      }

      Future<void> compare() async {
        await journey.press('differences');
        await journey.tab('Inez · Sleep');
        expect(
          find.text(
            'Two starts for Friday · This device 23:00 / File 23:15 · End 07:10',
          ),
          findsOneWidget,
        );
        expect(find.text('Previous 23:10'), findsOneWidget);
        expect(
          find.textContaining('02:00–02:20', findRichText: true),
          findsWidgets,
        );
      }

      Future<void> analysis(bool disputed) async {
        await journey.tab('Graphs');
        await journey.press('graph-analysis');
        final stats = tester
            .state<AnalysisScreenState>(find.byType(AnalysisScreen))
            .controller
            .stats;
        expect(stats.excludedDisputedIds, disputed ? [night] : isEmpty);
        expect(stats.countsByType[sleepType().id], disputed ? isNull : 1);
        final result = disputed
            ? find.textContaining('Disputed night')
            : find.byKey(const Key('stats-no-exclusions'));
        await tester.scrollUntilVisible(
          result,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        expect(result, findsOneWidget);
      }

      await open(journey.target);
      await journey.data();
      final originalFile = await journey.save('export-person');
      final originalBytes = originalFile.readAsBytesSync();
      final local = await open(journey.source);
      await preview(originalFile);
      expect(find.textContaining('1 new conflict'), findsOneWidget);
      await journey.press('cancel-review');
      expect(local.imports.conflicts, isEmpty);
      expect(local.imports.hasRecovery, isFalse);
      final reopenedLocal = await open(journey.source);
      await preview(originalFile);
      await journey.press('confirm-import');
      await compare();
      await journey.press('another-start');
      const field = Key('conflict-start');
      const draft = '2026-12-12 00:05';
      await tester.enterText(find.byKey(field), draft);
      await tester.pumpAndSettle();
      await annotate(
        reopenedLocal,
        (await reopenedLocal.history(inezPerson().id)).single,
        'Intervening edit',
      );
      const unsaved = '2026-12-12 00:12';
      await tester.enterText(find.byKey(field), unsaved);
      await tester.pumpAndSettle();
      expect(find.textContaining('Draft not saved'), findsOneWidget);
      await journey.tab('Decide later');
      await journey.tab('Keep editing');
      expect(
        tester.widget<TextField>(find.byKey(field)).controller!.text,
        unsaved,
      );
      await journey.tab('Decide later');
      await journey.tab('Discard');
      final pending = await open(journey.source);
      final conflict = pending.imports.conflicts.single;
      expect(pending.imports.review(conflict).draft, draft);
      expect((await pending.eventById(night))!.start, laptopStart);
      expect((await pending.eventById(night))!.note, 'Intervening edit');
      final recovery = pending.imports.recovery!.bytes;
      await analysis(true);
      await open(journey.source);
      await journey.data();
      await compare();
      expect(
        tester.widget<TextField>(find.byKey(field)).controller!.text,
        draft,
      );
      await journey.press('save-start');
      expect(find.textContaining('Resolution saved'), findsOneWidget);
      final file = await journey.save('export-person');
      final portable = PortableSnapshot.verify(file.readAsBytesSync());
      portable.read((db) {
        final row = db
            .select(
              'SELECT * FROM event_revisions WHERE second_parent_id IS NOT NULL',
            )
            .single;
        expect(
          [row['parent_revision_id'], row['second_parent_id']],
          [conflict.localId, conflict.incomingId],
        );
        expect(
          db.select(
            "SELECT name FROM sqlite_master WHERE name='conflict_drafts'",
          ),
          isEmpty,
        );
      });
      final settled = await open(journey.source);
      expect(settled.imports.recovery!.bytes, recovery);
      await analysis(false);
      await open(journey.target);
      await preview(file);
      expect(find.textContaining('Entries: 0 new · 1 updated'), findsOneWidget);
      await journey.press('confirm-import');
      final received = await open(journey.target);
      final beforeReplay = received.imports.recovery!.bytes;
      for (final replay in [originalFile, file]) {
        await preview(replay);
        expect(find.textContaining('Already present'), findsOneWidget);
        await journey.press('confirm-import');
        final reopened = await open(journey.target);
        expect(reopened.imports.recovery!.bytes, beforeReplay);
        expect(reopened.imports.conflicts, isEmpty);
        final saved = (await reopened.history(inezPerson().id)).single;
        expect(saved.id, night);
        expect(saved.start, saturdayStart);
        expect(saved.end, fixedEnd);
        final gap = (await reopened.interruptionsFor(night)).single;
        expect(gap.start, gapStart);
        expect(gap.end, gapEnd);
      }
      expect(originalFile.readAsBytesSync(), originalBytes);
      await analysis(false);
    }),
    semanticsEnabled: false,
  );

  testWidgets(
    'Return the kept Friday edit to the diary that deleted it, cancel, confirm and replay',
    (tester) => _Exchange.run(tester, (journey) async {
      final a = await SqliteStore.open(journey.source);
      final b = await SqliteStore.open(journey.target);
      final owner = inezPerson().id;
      late EventId night;
      late RevisionId edit, deletion;
      try {
        await a.ensureDefaultTypes();
        await b.ensureDefaultTypes();
        final original = await fridayNight(a);
        night = original.id;
        previewFile(b, personFile(a), first: true).importApply();
        edit = (await annotate(a, original, 'Keep this correction')).revisionId;
        deletion = (await deleteNight(b, original)).revisionId;
      } finally {
        await a.close();
        await b.close();
      }

      Future<SqliteStore> open(String path) async {
        await journey.launch(path, at: fixedEnd);
        expect(journey.log.person!.id, owner);
        final store = journey.log.store as SqliteStore;
        await journey.data();
        return store;
      }

      Future<void> preview(File file) async {
        journey.selected = file;
        await journey.press('open-file');
        await journey.press('map-p-inez-p-inez');
        await journey.press('preview-import');
      }

      final receiver = await open(journey.target);
      final before = receiver.imports.recovery!.bytes;
      final deleted = await journey.save('export-person');
      final editor = await open(journey.source);
      final edited = await journey.save('export-person');
      await preview(deleted);
      expect(find.textContaining('1 new conflict'), findsOneWidget);
      await journey.press('confirm-import');
      await journey.press('differences');
      await journey.tab('Inez · Sleep');
      expect(find.text('Keep deletion · File'), findsOneWidget);
      expect(
        find.textContaining('Keep this correction', findRichText: true),
        findsWidgets,
      );
      await journey.tab('Keep This device');
      expect(find.textContaining('Resolution saved'), findsOneWidget);
      final decision = (await editor.history(owner)).single.revisionId;
      final file = await journey.save('export-person');
      await open(journey.target);
      await preview(file);
      expect(find.textContaining('Entries: 0 new · 1 updated'), findsOneWidget);
      expect(find.textContaining('0 new conflicts'), findsOneWidget);
      expect(find.textContaining('Restore deleted entry'), findsOneWidget);
      await journey.press('cancel-review');
      final cancelled = await open(journey.target);
      expect(cancelled.imports.recovery!.bytes, before);
      expect(await cancelled.history(owner), isEmpty);
      expect(cancelled.imports.conflicts, isEmpty);
      await preview(file);
      await journey.press('confirm-import');
      final received = await open(journey.target);
      final recovery = received.imports.recovery!.bytes;
      for (final prior in [deleted, edited, file]) {
        await preview(prior);
        expect(find.textContaining('Already present'), findsOneWidget);
        expect(find.textContaining('Restore deleted entry'), findsNothing);
        await journey.press('confirm-import');
      }
      for (final path in [journey.target, journey.source]) {
        final db = await open(path);
        if (path == journey.target) {
          expect(db.imports.recovery!.bytes, recovery);
        }
        expect(db.imports.conflicts, isEmpty);
        final saved = (await db.history(owner)).single;
        expect(saved.id, night);
        expect(saved.revisionId, decision);
        expect(saved.note, 'Keep this correction');
        expect(saved.end, fixedEnd);
        final gap = (await db.interruptionsFor(night)).single;
        expect((gap.start, gap.end), (gapStart, gapEnd));
        personFile(db).read((raw) {
          final row = raw.select(
            'SELECT * FROM event_revisions WHERE revision_id=?',
            [decision.value],
          ).single;
          expect(
            [row['parent_revision_id'], row['second_parent_id']],
            [edit.value, deletion.value],
          );
        });
      }
    }),
    semanticsEnabled: false,
  );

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

  testWidgets(
    'retain an unanswered protocol through reset and backup, then combine independent session links',
    (tester) => _Exchange.run(tester, (journey) async {
      final source = await SqliteStore.open(journey.source);
      await source.ensureDefaultTypes();
      final inez = await source.createPerson(inezPerson());
      final leo = await source.createPerson(leoPerson());
      source.settings.selectedPerson = inez.id;
      await source.saveQuestion(mood.copyWith(prompt: 'EarlierInezProtocol'));
      await source.saveQuestion(
        mood.copyWith(required: true, askTiming: AskTiming.afterEnd),
      );
      final a = await closedSleep(source, leo.id, 'early');
      final b = await closedSleep(source, leo.id, 'late', hour: 6);
      await source.close();
      await journey.launch(journey.source);
      await journey.data();
      await journey.press('reset-person');
      expect(find.textContaining('EarlierInezProtocol'), findsOneWidget);
      await journey.press('approve-retention');
      await journey.press('confirm-reset');
      await journey.launch(journey.source);
      expect(await journey.log.store.incompleteEventIds(leo.id), {a.id, b.id});
      await journey.press('person-switcher');
      await journey.press('switch-p-leo');
      await journey.data();
      final file = await journey.save('export-person', approveHistory: true);
      final bytes = file.readAsBytesSync();
      expect(PortableSnapshot.verify(bytes).counts['questions'], 1);
      expect(latin1.decode(bytes), isNot(contains(inez.id.value)));
      await journey.launch(journey.target);
      await journey.data();
      await journey.press('open-file');
      await journey.press('separate-p-leo');
      await journey.press('preview-import');
      await journey.press('confirm-import');
      await journey.launch(journey.target);
      expect(await journey.log.store.incompleteEventIds(leo.id), {a.id, b.id});
      LinkSessions link(String id) => LinkSessions(
        operationId: OperationId(id),
        personId: leo.id,
        requestedAt: b.end!.utc,
        earlierId: a.id,
        laterId: b.id,
        expectedEarlierRevision: a.revisionId,
        expectedLaterRevision: b.revisionId,
      );
      expect(
        await journey.log.store.apply(link('second-link')),
        isA<Committed>(),
      );
      final first = await SqliteStore.open(journey.source);
      expect(await first.apply(link('first-link')), isA<Committed>());
      final next = await closedSleep(first, leo.id, 'next-day', hour: 27);
      await first.close();
      await journey.launch(journey.source);
      await journey.data();
      await journey.save('export-person', approveHistory: true);
      await journey.launch(journey.target);
      await journey.data();
      await journey.press('open-file');
      await journey.press('map-p-leo-p-leo');
      await journey.press('preview-import');
      expect(find.textContaining('Entries: 1 new'), findsOneWidget);
      await journey.press('confirm-import');
      await journey.launch(journey.target);
      final store = journey.log.store;
      expect(await store.incompleteEventIds(leo.id), {a.id, b.id, next.id});
      final links = await store.sessionLinksFor(a.id);
      expect(links, hasLength(1));
      final daily = dailySeries(
        person: leo.id,
        events: await store.history(leo.id),
        links: links,
        zone: wakeZone(),
      );
      expect(daily.samples.first.kind, WakeKind.linked);
      expect(daily.samples.first.wake, b.end);
      expect(file.readAsBytesSync(), bytes);
    }),
    semanticsEnabled: false,
  );

  testWidgets(
    'a household backup followed by a person backup retires an unanswered question',
    (tester) => _Exchange.run(tester, (journey) async {
      final source = await SqliteStore.open(journey.source);
      await source.ensureDefaultTypes();
      final owner = await source.createPerson(inezPerson());
      final night = await closedSleep(source, owner.id, 'shared');
      await source.saveQuestion(mood);
      await source.close();
      await journey.launch(journey.source);
      await journey.data();
      final household = await journey.save('export-household');
      final original = household.readAsBytesSync();
      expect(PortableSnapshot.verify(original).scope, ExportScope.household);

      await journey.launch(journey.target);
      final local = journey.log.person!.id;
      Future<void> preview() async {
        await journey.data();
        await journey.press('open-file');
        await journey.press('map-p-inez-${local.value}');
        await journey.press('preview-import');
      }

      await preview();
      expect(find.text('1 new shared question links'), findsOneWidget);
      await journey.press('confirm-import');
      await journey.launch(journey.target);
      expect((await journey.log.store.questions()).single.id, mood.id);
      expect((await journey.log.store.history(local)).single.id, night.id);

      await journey.launch(journey.source);
      await journey.log.store.deleteQuestion(mood.id);
      await journey.data();
      await journey.save('export-person', approveHistory: true);
      await journey.launch(journey.target);
      await preview();
      expect(find.text('Question deleted in this file: Mood?'), findsOneWidget);
      expect(
        find.textContaining('Definitions: 0 new · 1 updated'),
        findsOneWidget,
      );
      await journey.press('confirm-import');
      await journey.launch(journey.target);
      expect(await journey.log.store.questions(), isEmpty);
      expect((await journey.log.store.history(local)).single.id, night.id);
      await preview();
      expect(find.textContaining('Already present.'), findsOneWidget);
      await journey.press('confirm-import');
      expect(household.readAsBytesSync(), original);
    }),
    semanticsEnabled: false,
  );

  testWidgets(
    'a new sleep stays editable after its prompt was deleted on this device',
    (tester) => _Exchange.run(tester, (journey) async {
      final source = await SqliteStore.open(journey.source);
      await source.ensureDefaultTypes();
      final owner = await source.createPerson(inezPerson());
      await closedSleep(source, owner.id, 'baseline');
      await source.saveQuestion(mood);
      await source.close();
      await journey.launch(journey.source);
      await journey.data();
      final shared = await journey.save('export-person');
      final peer = await SqliteStore.open(journey.target);
      peer.imports.stage(shared.readAsBytesSync()).importPreview({
        owner.id: null,
      }).importApply();
      final local = await SqliteStore.open(journey.source);
      await local.deleteQuestion(mood.id);
      await local.close();
      final retired = await journey.save('export-person', approveHistory: true);
      expect(
        peer.imports
            .stage(retired.readAsBytesSync())
            .importPreview({owner.id: owner.id})
            .counts
            .updatedDefinitions,
        1,
      );
      final night = await closedSleep(peer, owner.id, 'away', hour: 8);
      final answered = (await peer.apply(
        AnswerQuestion(
          operationId: const OperationId('answer-away'),
          personId: owner.id,
          requestedAt: night.end!.utc,
          eventId: night.id,
          questionId: mood.id,
          value: 'Rested away',
        ),
      ) as Committed).event;
      await peer.close();
      await journey.launch(journey.target);
      await journey.data();
      await journey.save('export-person');
      await journey.launch(journey.source);
      await journey.data();
      Future<void> preview() async {
        await journey.press('open-file');
        await journey.press('map-p-inez-p-inez');
        await journey.press('preview-import');
      }

      await preview();
      expect(find.textContaining('Entries: 1 new'), findsOneWidget);
      await journey.tab('Shared question · Mood?');
      expect(
        find.textContaining('Mood? → Rested away', findRichText: true),
        findsWidgets,
      );
      expect(find.text('deleted', findRichText: true), findsWidgets);
      await journey.press('confirm-import');
      await journey.launch(journey.source);
      final store = journey.log.store;
      expect(await store.questions(), isEmpty);
      expect((await store.history(owner.id)), hasLength(2));
      final corrected = await annotate(
        store as SqliteStore,
        answered,
        'Corrected here',
      );
      final pending = store.imports.conflicts.single;
      await journey.data();
      await journey.press('differences');
      await journey.tab('Shared question · Mood?');
      expect(
        find.textContaining('Mood? → Rested away', findRichText: true),
        findsWidgets,
      );
      await journey.tab('Decide later');
      expect(store.imports.conflicts.single, pending);
      expect(await store.questions(), isEmpty);
      await journey.press('cancel-review');
      await preview();
      expect(find.textContaining('Already present.'), findsOneWidget);
      await journey.press('confirm-import');
      await journey.save('export-person', approveHistory: true);
      await journey.launch(journey.target);
      await journey.data();
      await preview();
      await journey.press('confirm-import');
      await journey.launch(journey.target);
      expect(
        (await journey.log.store.eventById(night.id))!.revisionId,
        corrected.revisionId,
      );
      expect(
        (await journey.log.store.answersFor(night.id)).single.value,
        'Rested away',
      );

      // A file confirming the deletion must still name the question before the other diary archives its live answer.
      await journey.launch(journey.source);
      await journey.data();
      await journey.press('differences');
      await journey.tab('Shared question · Mood?');
      await journey.press('approve-shared');
      await journey.press('keep-local');
      await journey.save('export-person', approveHistory: true);
      await journey.launch(journey.target);
      final receiving = journey.log.store as SqliteStore;
      final recovery = receiving.imports.recovery!.bytes;
      await journey.data();
      await preview();
      expect(find.text('Question deleted in this file: Mood?'), findsOneWidget);
      await journey.press('cancel-review');
      expect(receiving.imports.recovery!.bytes, recovery);
      expect(
        (await receiving.answersFor(night.id)).single.value,
        'Rested away',
      );
      await preview();
      await journey.press('confirm-import');
      await journey.launch(journey.target);
      final archived = journey.log.store as SqliteStore;
      expect(await archived.questions(), isEmpty);
      expect(archived.imports.conflicts, isEmpty);
      personFile(archived).read((db) {
        expect(
          db.select('SELECT value FROM held_answers').single['value'],
          'Rested away',
        );
      });
    }),
    semanticsEnabled: false,
  );

  testWidgets(
    'review a deleted question against an edited answer and reopen both conflicts',
    (tester) => _Exchange.run(tester, (journey) async {
      final source = await SqliteStore.open(journey.source);
      await source.ensureDefaultTypes();
      final night = await richNight(source);
      final initial = source.exports.exportSnapshot(
        ExportScope.person,
        personId: night.personId,
      );
      final target = await SqliteStore.open(journey.target);
      target.imports.stage(initial.bytes).importPreview({
        night.personId: null,
      }).importApply();
      expect(
        await target.apply(
          AnswerQuestion(
            operationId: const OperationId('edit-answer'),
            personId: night.personId,
            requestedAt: morning.utc,
            eventId: night.id,
            questionId: mood.id,
            value: 'Kept answer',
          ),
        ),
        isA<Committed>(),
      );
      await target.close();
      await source.deleteQuestion(mood.id);
      final extra = await closedSleep(source, night.personId, 'separate-night');
      await source.close();
      await journey.launch(journey.source);
      await journey.data();
      await journey.save('export-person', approveHistory: true);
      await journey.launch(journey.target);
      await journey.data();
      await journey.press('open-file');
      await journey.press('map-p-inez-p-inez');
      await journey.press('preview-import');
      expect(find.textContaining('2 new conflicts'), findsOneWidget);
      expect(find.textContaining('Shared question · Mood?'), findsOneWidget);
      await journey.press('confirm-import');
      await journey.launch(journey.target);
      expect(
        (await journey.log.store.answersFor(night.id)).single.value,
        'Kept answer',
      );
      expect(
        (await journey.log.store.eventById(extra.id))!.personId,
        night.personId,
      );
      await journey.data();
      await journey.press('differences');
      await journey.tab('Inez · Sleep');
      expect(
        find.textContaining('Mood? → Kept answer', findRichText: true),
        findsWidgets,
      );
      expect(
        find.textContaining('No answers', findRichText: true),
        findsWidgets,
      );
    }),
    semanticsEnabled: false,
  );

  testWidgets(
    'convert a tapped and a manual gap, cancel, then preserve unknown input through a file',
    (tester) => _Exchange.run(tester, (journey) async {
      await journey.launch(journey.source);
      final owner = journey.log.person!.id;
      await journey.data();
      Future<void> preview() async {
        await journey.press('convert-legacy');
        for (final (key, value) in [
          ('id', 'documented-night'),
          ('start', '2026-10-25 01:30+02:00'),
          ('end', '2026-10-25 03:30+02:00'),
          ('gaps', '10,30,1|60,5,0'),
          ('tag-ids', 'unlisted-tag'),
          ('extra', '{"score":7}'),
        ]) {
          final field = find.byKey(Key('legacy-$key'));
          await tester.ensureVisible(field);
          await tester.pumpAndSettle();
          expect(field.hitTestable(), findsOneWidget);
          await tester.enterText(field, value);
          await tester.pumpAndSettle();
        }
        await journey.press('preview-legacy');
        expect(find.textContaining('2 matched · 1 uncertain'), findsOneWidget);
        expect(find.textContaining('30 min · tapped'), findsOneWidget);
        expect(find.textContaining('5 min · manual'), findsOneWidget);
      }

      await preview();
      await journey.press('cancel-review');
      await journey.launch(journey.source);
      expect(await journey.log.store.history(owner), isEmpty);
      await journey.data();
      await preview();
      await journey.press('confirm-import');
      final file = await journey.save('export-person');
      PortableSnapshot.verify(file.readAsBytesSync()).read((raw) {
        final extra = jsonDecode(
          raw
                  .select('SELECT additional_data FROM events')
                  .single['additional_data']
              as String,
        );
        expect(extra['legacy']['unmatched_tags'], ['unlisted-tag']);
        expect(extra['score'], 7);
      });
      await journey.launch(journey.target);
      await journey.data();
      await journey.press('open-file');
      await journey.press('separate-${owner.value}');
      await journey.press('preview-import');
      await journey.press('confirm-import');
      await journey.launch(journey.target);
      final night = (await journey.log.store.history(owner)).single;
      final gaps = await journey.log.store.interruptionsFor(night.id);
      expect(gaps.map((gap) => gap.knownDuration!.inMinutes), [30, 5]);
      expect(gaps.map((gap) => gap.source), [
        StageSource.tap,
        StageSource.manual,
      ]);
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

  Future<void> launch(String path, {Instant? at}) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    // Replace only the interactive path selection. The app writes, closes, reads and verifies real files inside this test's own directory.
    await tester.pumpWidget(
      CircalogApp(
        databasePath: path,
        clock: fakeClockAt(at ?? morning),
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

  Future<File> save(String action, {bool approveHistory = false}) async {
    final before = folder.listSync().map((f) => f.path).toSet();
    await press(action);
    if (approveHistory) await press('approve-sharing');
    await press('write-file');
    expect(find.textContaining('Verified'), findsWidgets);
    return selected = folder.listSync().whereType<File>().singleWhere(
      (f) => !before.contains(f.path),
    );
  }
}
