import 'package:flutter/semantics.dart';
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

/// Task 4.1 speech proof. The visible button text is never the only label: the
/// screen reader receives the person, the type, the recorded start and the next
/// action, exactly as the approved design spells it.
void main() {
  /// Starts Sleep for Inez on Friday 11 December 2026 and leaves it open.
  Future<LogController> startedNight(WidgetTester tester) async {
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
        operationId: OperationId('op-a11y-sleep-start'),
        personId: inez.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 10, 60),
      ),
    );
    await controller.load();
    expect(controller.person?.displayName, 'Inez');
    return controller;
  }

  testWidgets('the active Sleep tile speaks person, type, start and next action', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = await startedNight(tester);

    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(body: LogScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    final node = tester.getSemantics(find.byKey(const Key('tile-t-sleep')));
    expect(node.label, 'Inez, Sleep, started Friday 23:10, End sleep.');
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('the person switcher is bounded and Night stays a sibling', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = await startedNight(tester);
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

    final switcher = find.bySemanticsLabel('Inez, switch person.');
    expect(switcher, findsOneWidget);
    final node = tester.getSemantics(switcher);
    expect(node.label, 'Inez, switch person.');
    // The actionable button itself carries the label and the tap action; there
    // is no unlabeled button plus a separate non-clickable label view.
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    // The bounded node is the switcher control, far smaller than the body and
    // not a container for the Night controls or the tiles.
    expect(node.rect.width, lessThan(250));
    expect(node.rect.height, lessThan(120));
    final buttonNode = tester.getSemantics(
      find.byKey(const Key('person-switcher')),
    );
    expect(buttonNode.label, 'Inez, switch person.');
    expect(
      buttonNode.getSemanticsData().hasAction(SemanticsAction.tap),
      isTrue,
    );
    expect(buttonNode.rect.width, lessThan(250));
    expect(buttonNode.rect.height, lessThan(120));

    final switcherRect = tester.getRect(
      find.byKey(const Key('person-switcher')),
    );
    final nightRect = tester.getRect(find.byKey(const Key('night-toggle')));
    final tileRect = tester.getRect(find.byKey(const Key('tile-t-sleep')));
    expect(switcherRect.contains(nightRect.center), isFalse);
    expect(switcherRect.contains(tileRect.center), isFalse);
    expect(switcherRect.width, lessThan(250));

    // Night and the tiles remain their own nodes with their own meaning.
    final nightNode = tester.getSemantics(
      find.byKey(const Key('night-toggle')),
    );
    expect(nightNode.tooltip, 'Night mode');
    expect(
      find.bySemanticsLabel('Inez, Sleep, End sleep.'),
      findsOneWidget,
    );
    // The visible Night badge is excluded from semantics, so no "Night" label
    // (and therefore no body-sized Night node) remains, and the body sentence
    // never absorbs the badge.
    expect(find.byKey(const Key('night-badge')), findsOneWidget);
    expect(find.bySemanticsLabel('Night'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('Night')), findsNothing);
    final bodyNode = tester.getSemantics(find.byType(LogScreen));
    expect(bodyNode.label.contains('Night'), isFalse);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('a person switch and every tile action carry their own label', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = await startedNight(tester);

    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(body: LogScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.bySemanticsLabel('Inez, Sleep, Start interruption.'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Inez, Sleep, End at wake.'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Inez, switch person.'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('the save receipt is one live region with person and status', (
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
    final controller = LogController(
      store: store,
      clock: fakeClockAt(atUtc(2026, 12, 11, 16, 5, 60)),
    );
    addTearDown(controller.dispose);
    await controller.load();
    final inez = await controller.createPerson('Inez');
    await controller.switchPerson(inez.id);

    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(
          body: LogScreen(controller: controller, onEditEvent: (_) {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tile-t-coffee')));
    await tester.pumpAndSettle();

    final receipt = tester.getSemantics(
      find.byKey(const Key('log-receipt-status')),
    );
    expect(receipt.label, 'Inez · Coffee saved 16:05');
    expect(receipt.getSemanticsData().flagsCollection.isLiveRegion, isTrue);
    expect(find.bySemanticsLabel('Inez, Coffee, Edit.'), findsOneWidget);
    expect(find.bySemanticsLabel('Inez, Coffee, Undo.'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
