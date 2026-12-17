import 'package:circalog/app/strings.dart';
import 'package:circalog/app/theme.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/event_type.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/features/analysis/analysis_screen.dart';
import 'package:circalog/features/graph/graph_screen.dart';
import 'package:circalog/features/log/log_controller.dart';
import 'package:circalog/features/log/log_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fixtures.dart';
import '../support/temp_database.dart';

void main() {
  testWidgets('day-milestone types have visible Log, Graph and Analysis markers while normal events stay unchanged', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    await store.ensureDefaultTypes();
    const milestoneType = EventType(
      id: EventTypeId('t-vacation'),
      name: 'Vacation',
      kind: EventTypeKind.interval,
      isDayMilestone: true,
    );
    await store.createEventType(milestoneType);
    final person = await store.ensureDefaultPerson();
    final now = fakeClockAt(atUtc(2026, 12, 11, 12, 0, 60));
    Future<EventRecord> create(
      String op,
      EventTypeId typeId,
      Instant start,
      Instant? end,
    ) async {
      return (await store.apply(
        CreateEvent(
          operationId: OperationId(op),
          personId: person.id,
          requestedAt: now.now().utc,
          typeId: typeId,
          start: start,
          end: end,
        ),
      ) as Committed).event;
    }

    final milestone = await create(
      'vacation-event',
      milestoneType.id,
      atUtc(2026, 12, 10, 14, 0, 60, 'Europe/Paris'),
      atUtc(2026, 12, 11, 10, 0, 60, 'Europe/Paris'),
    );
    final coffee = await create(
      'coffee-event',
      coffeeType().id,
      atUtc(2026, 12, 10, 16, 0, 60, 'Europe/Paris'),
      null,
    );
    final controller = LogController(
      store: store,
      clock: fakeClockAt(atUtc(2026, 12, 11, 12, 0, 60)),
    );
    addTearDown(controller.dispose);
    await controller.load();
    final types = await store.types();

    // Log: recent rows and idle tile carry a visible day-milestone marker.
    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(body: LogScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(Key('recent-${milestone.id.value}')), findsOneWidget);
    expect(
      find.byKey(Key('recent-milestone-${milestone.id.value}')),
      findsOneWidget,
    );
    expect(
      find.byKey(Key('recent-milestone-${coffee.id.value}')),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('tile-t-vacation')),
        matching: find.textContaining(CircalogStrings.dayMilestone),
      ),
      findsOneWidget,
    );

    // Graph: legend names the milestone and the accessible List marks it.
    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(
          body: GraphScreen(
            store: store,
            person: person,
            types: types,
            clock: now,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining(CircalogStrings.dayMilestone), findsWidgets);
    final graphState = tester.state<GraphScreenState>(find.byType(GraphScreen));
    final plot = find.byKey(const Key('graph-plot'));
    final geometry = graphState.controller.geometryFor(tester.getSize(plot));
    final milestoneSegment = geometry.segmentsFor(milestone.id).first;
    final band = milestoneSegment.milestoneBandRect!;
    final bandOnly = Offset(band.left + 2, band.top + 2);
    expect(milestoneSegment.rect.contains(bandOnly), isFalse);
    expect(geometry.hitTest(bandOnly), milestone.id);
    await tester.tapAt(tester.getTopLeft(plot) + bandOnly);
    await tester.pumpAndSettle();
    expect(graphState.controller.draft, isNull);
    expect(graphState.controller.selectedId, milestone.id);
    await tester.tap(find.byKey(const Key('graph-list-toggle')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(Key('graph-list-milestone-${milestone.id.value}')),
      findsOneWidget,
    );
    expect(
      find.byKey(Key('graph-list-milestone-${coffee.id.value}')),
      findsNothing,
    );

    // Analysis: a Day milestones section lists the contributing record.
    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: AnalysisScreen(
          store: store,
          person: person,
          types: types,
          clock: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(Key('stats-milestone-${milestone.id.value}')),
      findsOneWidget,
    );
    expect(
      find.byKey(Key('stats-milestone-${coffee.id.value}')),
      findsNothing,
    );

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
