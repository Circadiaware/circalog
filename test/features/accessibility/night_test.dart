import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:circalog/app/night_mode.dart';
import 'package:circalog/app/theme.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/features/log/log_controller.dart';
import 'package:circalog/features/log/log_screen.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

/// Task 4.2 Night proof. Night is a privacy mode for Log: the clock, elapsed
/// time and their speech disappear until the person reveals them. The person,
/// the next action and the save status always remain.
void main() {
  test('the night theme uses ink as the surface and paper as the text', () {
    final theme = circalogTheme(night: true);
    expect(theme.scaffoldBackgroundColor, CircalogColors.ink);
    expect(theme.colorScheme.surface, CircalogColors.ink);
    expect(theme.colorScheme.onSurface, CircalogColors.paper);
  });

  test('the Night setting is device-local and survives a new controller', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final first = NightMode();
    addTearDown(first.dispose);
    first.loadFrom(store.settings);
    expect(first.enabled, isFalse);
    first.setEnabled(true);
    expect(first.enabled, isTrue);
    expect(store.settings.read(NightMode.settingKey), '1');

    final second = NightMode();
    addTearDown(second.dispose);
    second.loadFrom(store.settings);
    expect(second.enabled, isTrue);
    expect(second.hidesTime, isTrue);
  });

  Future<({LogController controller, NightMode night})> startedNight(
    WidgetTester tester, {
    bool enabled = true,
  }) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();
    final controller = LogController(
      store: store,
      clock: fakeClockAt(atUtc(2026, 12, 11, 23, 30, 60)),
    );
    addTearDown(controller.dispose);
    await controller.load();
    final inez = await controller.createPerson('Inez');
    await controller.switchPerson(inez.id);
    await store.apply(
      StartEvent(
        operationId: OperationId('op-night-sleep-start'),
        personId: inez.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 10, 60),
      ),
    );
    await controller.load();
    final night = NightMode(enabled: enabled);
    addTearDown(night.dispose);
    return (controller: controller, night: night);
  }

  testWidgets('Night hides clock and elapsed text and their speech', (
    tester,
  ) async {
    final state = await startedNight(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(night: true),
        home: Scaffold(
          body: LogScreen(
            controller: state.controller,
            nightMode: state.night,
            onEditEvent: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Night'), findsOneWidget);
    expect(find.textContaining('23:10'), findsNothing);
    expect(find.textContaining('0 h 20'), findsNothing);
    expect(find.text('End sleep'), findsOneWidget);
    expect(find.text('Inez'), findsOneWidget);

    final tile = tester.getSemantics(find.byKey(const Key('tile-t-sleep')));
    expect(tile.label, 'Inez, Sleep, End sleep.');

    await tester.tap(find.byKey(const Key('tile-t-coffee')));
    await tester.pumpAndSettle();
    expect(find.textContaining('23:30'), findsNothing);
    expect(find.text('Inez · Coffee saved'), findsOneWidget);
    final status = tester.getSemantics(
      find.byKey(const Key('log-receipt-status')),
    );
    expect(status.label, 'Inez · Coffee saved');
    expect(find.bySemanticsLabel('Inez, Coffee, Undo.'), findsOneWidget);

    await tester.tap(find.byKey(const Key('night-reveal')));
    await tester.pumpAndSettle();
    expect(find.textContaining('23:10'), findsWidgets);
    final revealed = tester.getSemantics(
      find.byKey(const Key('tile-t-sleep')),
    );
    expect(revealed.label, 'Inez, Sleep, started Friday 23:10, End sleep.');

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('leaving Night restores the day labels', (tester) async {
    final state = await startedNight(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(night: true),
        home: Scaffold(
          body: LogScreen(
            controller: state.controller,
            nightMode: state.night,
            onEditEvent: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('23:10'), findsNothing);

    await tester.tap(find.byKey(const Key('night-toggle')));
    await tester.pumpAndSettle();
    expect(state.night.enabled, isFalse);
    expect(find.text('Night'), findsNothing);
    expect(find.textContaining('23:10'), findsWidgets);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('two independent opens stay dark and each End is labelled', (
    tester,
  ) async {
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
    final first = (await store.apply(
      StartEvent(
        operationId: OperationId('op-night-two-opens-first'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 10, 60),
      ),
    ) as Committed).event;
    final second = (await store.apply(
      StartEvent(
        operationId: OperationId('op-night-two-opens-second'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 23, 10),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 12, 0, 10, 60),
      ),
    ) as Committed).event;
    final controller = LogController(
      store: store,
      clock: fakeClockAt(atUtc(2026, 12, 12, 0, 30, 60)),
    );
    addTearDown(controller.dispose);
    await controller.load();
    expect(controller.activeEvents, hasLength(2));
    final additional = controller.activeEvents.firstWhere(
      (event) => event.id == first.id,
    );
    expect(controller.activeEvents.any((event) => event.id == second.id), isTrue);

    final night = NightMode(enabled: true);
    addTearDown(night.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(night: true),
        home: Scaffold(
          body: LogScreen(
            controller: controller,
            nightMode: night,
            onEditEvent: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Neither the primary tile nor the additional tile leaks a clock or an
    // elapsed duration in text or in speech.
    expect(find.textContaining('23:10'), findsNothing);
    expect(find.textContaining('00:10'), findsNothing);
    expect(find.textContaining('since '), findsNothing);
    expect(find.bySemanticsLabel(RegExp('23:10|00:10|since')), findsNothing);
    expect(find.text('End sleep'), findsWidgets);

    final endButton = find.byKey(Key('end-active-${additional.id.value}'));
    expect(endButton, findsOneWidget);
    expect(
      tester.getSemantics(endButton).label,
      'Me, Sleep, End sleep.',
    );

    // Reveal restores the day text and keeps the complete End sentence.
    await tester.tap(find.byKey(const Key('night-reveal')));
    await tester.pumpAndSettle();
    expect(find.textContaining('23:10'), findsWidgets);
    expect(find.textContaining('00:10'), findsWidgets);
    expect(
      tester.getSemantics(endButton).label,
      'Me, Sleep, End sleep.',
    );

    // Ending the additional start closes only that event; the other stays open.
    await tester.ensureVisible(endButton);
    await tester.tap(endButton);
    await tester.pumpAndSettle();
    final closed = await store.eventById(additional.id);
    final stillOpen = await store.eventById(second.id);
    expect(closed!.end, isNotNull);
    expect(stillOpen!.end, isNull);
    expect(controller.activeEvents, hasLength(1));
    expect(controller.activeEvents.single.id, second.id);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
