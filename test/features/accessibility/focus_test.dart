import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:circalog/app/theme.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/features/editor/editor_controller.dart';
import 'package:circalog/features/editor/event_editor.dart';
import 'package:circalog/features/log/log_controller.dart';
import 'package:circalog/features/log/log_screen.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

/// Task 4.1 touch, focus and keyboard proof: at least 48 by 48 targets, Tab
/// between groups, arrows inside the tile group, Enter and Space activation,
/// Escape cancel and Back protection for a changed draft.
void main() {
  Future<LogController> pumpStartedLog(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final person = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();
    final controller = LogController(
      store: store,
      clock: fakeClockAt(atUtc(2026, 12, 11, 23, 30, 60)),
    );
    addTearDown(controller.dispose);
    await controller.load();
    await store.apply(
      StartEvent(
        operationId: OperationId('op-focus-sleep-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 10, 60),
      ),
    );
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(
          body: LogScreen(
            controller: controller,
            onEditEvent: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  String? focusedLabel() => FocusManager.instance.primaryFocus?.debugLabel;

  testWidgets('every interactive Log target is at least 48 by 48', (
    tester,
  ) async {
    final controller = await pumpStartedLog(tester);

    final keys = <Key>[
      const Key('person-switcher'),
      const Key('tile-t-sleep'),
      const Key('tile-t-coffee'),
      const Key('interruption-t-sleep'),
      const Key('add-interruption-t-sleep'),
      const Key('end-at-wake-t-sleep'),
    ];
    for (final key in keys) {
      final finder = find.byKey(key);
      expect(finder, findsOneWidget, reason: 'missing $key');
      final size = tester.getSize(finder);
      expect(
        size.width,
        greaterThanOrEqualTo(48),
        reason: '$key is ${size.width} wide',
      );
      expect(
        size.height,
        greaterThanOrEqualTo(48),
        reason: '$key is ${size.height} high',
      );
    }

    await tester.tap(find.byKey(const Key('tile-t-coffee')));
    await tester.pumpAndSettle();
    for (final key in <Key>[
      const Key('receipt-edit'),
      const Key('receipt-undo'),
    ]) {
      final size = tester.getSize(find.byKey(key));
      expect(size.width, greaterThanOrEqualTo(48), reason: '$key width');
      expect(size.height, greaterThanOrEqualTo(48), reason: '$key height');
    }
    expect(controller.receipt, isA<Saved>());

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('Tab crosses groups and arrows move inside the tiles', (
    tester,
  ) async {
    final controller = await pumpStartedLog(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('focus-ring-person')), findsOneWidget);
    expect(find.byKey(const Key('person-switcher')), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(focusedLabel(), 'tiles-0');
    expect(find.byKey(const Key('focus-ring-tiles-0')), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(focusedLabel(), 'tiles-1');
    expect(find.byKey(const Key('focus-ring-tiles-1')), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(focusedLabel(), 'tiles-0');

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(focusedLabel(), 'sleep-actions-0');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    final sleep = controller.activeEventFor(const EventTypeId('t-sleep'));
    expect(sleep, isNotNull);
    expect(
      controller.interruptionsFor(sleep!).where((gap) => gap.isOpen),
      isNotEmpty,
      reason: 'Enter must activate Start interruption',
    );

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('Space activates the focused tile', (tester) async {
    final controller = await pumpStartedLog(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(focusedLabel(), 'tiles-1');

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(controller.receipt, isA<Saved>());
    expect(find.text('Me · Coffee saved 23:30'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('Escape and Back ask before discarding a changed draft', (
    tester,
  ) async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final person = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();
    final opened = (await store.apply(
      StartEvent(
        operationId: OperationId('op-guard-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 10, 60),
      ),
    ) as Committed).event;
    final closed = (await store.apply(
      EndEvent(
        operationId: OperationId('op-guard-end'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 6, 10),
        eventId: opened.id,
        end: atUtc(2026, 12, 12, 7, 10, 60),
        expectedRevision: opened.revisionId,
      ),
    ) as Committed).event;

    EditorController buildController() {
      return EditorController(
        store: store,
        event: closed,
        type: sleepType(),
        person: person,
        clock: fakeClockAt(atUtc(2026, 12, 12, 8, 0, 60)),
      );
    }

    Widget harness() {
      return MaterialApp(
        theme: circalogTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                key: const Key('open-editor'),
                onPressed: () {
                  final editor = buildController();
                  Navigator.of(context)
                      .push<bool>(
                        MaterialPageRoute<bool>(
                          builder: (context) =>
                              EventEditor(controller: editor),
                        ),
                      )
                      .whenComplete(editor.dispose);
                },
                child: const Text('Open editor'),
              ),
            ),
          ),
        ),
      );
    }

    await tester.pumpWidget(harness());
    await tester.tap(find.byKey(const Key('open-editor')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('editor-start')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('editor-start')),
      '2026-12-11 23:00',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('editor-save')), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('discard-keep')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('editor-start')), findsOneWidget);

    final back = await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(back, isTrue);
    expect(find.text('Discard changes?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('discard-confirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('editor-start')), findsNothing);
    expect(find.byKey(const Key('open-editor')), findsOneWidget);

    // An unchanged draft closes immediately, without asking.
    await tester.tap(find.byKey(const Key('open-editor')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('editor-cancel')));
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsNothing);
    expect(find.byKey(const Key('open-editor')), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
