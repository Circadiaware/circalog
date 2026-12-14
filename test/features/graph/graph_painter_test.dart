import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:circalog/app/theme.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/graph_model.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/features/graph/graph_painter.dart';
import 'package:circalog/features/graph/graph_screen.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

/// Review findings 4 and 5: axis ticks and boundary labels follow the real
/// window duration and local labels, and the painter palette has readable Night
/// contrast.
void main() {
  GraphZone paris() => const GraphZone(
    offsetMinutes: 60,
    zoneName: 'Europe/Paris',
  );

  GraphModel emptyModel(GraphWindow window) =>
      buildGraph(const <EventRecord>[], window, const GraphFilters());

  test('axis helpers expose truthful boundary labels for noon, midnight, custom and DST rows', () {
    final noon = emptyModel(
      GraphWindow.noon(
        startDate: DateTime.utc(2026, 12, 11),
        dayCount: 1,
        zone: paris(),
      ),
    ).rows.single;
    final noonAxis = graphAxisTicks(noon);
    expect(noonAxis.first.fraction, 0);
    expect(noonAxis.first.label, '12:00');
    expect(noonAxis.last.fraction, 1);
    expect(noonAxis.last.label, '12:00');
    expect(noonAxis.map((tick) => tick.label), isNot(contains('24:00')));
    expect(noonAxis.map((tick) => tick.label), containsAll(<String>['15:00', '00:00', '09:00']));

    final midnight = emptyModel(
      GraphWindow.midnight(
        startDate: DateTime.utc(2026, 12, 11),
        dayCount: 1,
        zone: paris(),
      ),
    ).rows.single;
    final midnightAxis = graphAxisTicks(midnight);
    expect(midnightAxis.first.label, '00:00');
    expect(midnightAxis.last.label, '00:00');
    expect(midnightAxis.last.fraction, 1);

    final custom = emptyModel(
      GraphWindow.custom(
        startDate: DateTime.utc(2026, 12, 11),
        dayCount: 1,
        boundaryHour: 21,
        boundaryMinute: 30,
        zone: paris(),
      ),
    ).rows.single;
    final customAxis = graphAxisTicks(custom);
    expect(customAxis.first.label, '21:30');
    expect(customAxis.last.label, '21:30');
    expect(customAxis.last.fraction, 1);
    expect(customAxis.map((tick) => tick.label), isNot(contains('24:00')));

    final spring = emptyModel(
      GraphWindow.noon(
        startDate: DateTime.utc(2026, 3, 28),
        dayCount: 1,
        zone: GraphZone(
          offsetMinutes: 60,
          zoneName: 'Europe/Paris',
          transitions: <ZoneTransition>[
            ZoneTransition(
              utc: DateTime.utc(2026, 3, 29, 1, 0),
              offsetMinutesAfter: 120,
            ),
          ],
        ),
      ),
    ).rows.single;
    final springAxis = graphAxisTicks(spring);
    expect(springAxis.first.label, '12:00');
    expect(springAxis.last.label, '12:00');
    expect(springAxis.last.fraction, 1);
    expect(springAxis.map((tick) => tick.label), isNot(contains('02:00')));
    expect(springAxis.map((tick) => tick.label), contains('03:00'));
    expect(graphAnomalyLabel(spring), contains('02:00 skipped'));
    expect(graphAnomalyLabel(spring), contains('Europe/Paris'));

    final autumn = emptyModel(
      GraphWindow.noon(
        startDate: DateTime.utc(2026, 10, 24),
        dayCount: 1,
        zone: GraphZone(
          offsetMinutes: 120,
          zoneName: 'Europe/Paris',
          transitions: <ZoneTransition>[
            ZoneTransition(
              utc: DateTime.utc(2026, 10, 25, 1, 0),
              offsetMinutesAfter: 60,
            ),
          ],
        ),
      ),
    ).rows.single;
    expect(graphAnomalyLabel(autumn), contains('02:00 repeated'));
    expect(graphAnomalyLabel(autumn), contains('Europe/Paris'));
    expect(graphAxisTicks(autumn).last.fraction, 1);
  });

  test('Night palette has readable contrast and dark surfaces', () {
    final nightTheme = circalogTheme(night: true);
    final dayTheme = circalogTheme();
    final night = GraphPalette.fromThemeData(nightTheme);
    final day = GraphPalette.fromThemeData(dayTheme);
    expect(night.night, isTrue);
    expect(day.night, isFalse);
    expect(night.background.computeLuminance(), lessThan(0.05));
    expect(night.text.computeLuminance(), greaterThan(0.5));
    final textContrast =
        (night.text.computeLuminance() + 0.05) /
        (night.background.computeLuminance() + 0.05);
    expect(textContrast, greaterThanOrEqualTo(4.5));
    expect(night.cutFill, night.background);
    expect(night.sleepFill, isNot(day.sleepFill));
    expect(night.sleepFill.computeLuminance(), greaterThan(day.sleepFill.computeLuminance()));
    expect(night.grid.a, greaterThan(0.1));
  });

  testWidgets('GraphScreen passes the active Night palette to the painter', (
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
    await store.apply(
      CreateEvent(
        operationId: const OperationId('op-night-graph'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 10, 60),
        end: atUtc(2026, 12, 12, 7, 10, 60),
      ),
    );
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(night: true),
        home: Scaffold(
          body: GraphScreen(
            store: store,
            person: person,
            types: await store.types(),
            clock: fakeClockAt(atUtc(2026, 12, 12, 8, 0, 60)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final paint = tester.widget<CustomPaint>(find.byKey(const Key('graph-paint')));
    final painter = paint.painter! as GraphPainter;
    expect(painter.palette.night, isTrue);
    expect(painter.palette.cutFill, painter.palette.background);
    final contrast =
        (painter.palette.text.computeLuminance() + 0.05) /
        (painter.palette.background.computeLuminance() + 0.05);
    expect(contrast, greaterThanOrEqualTo(4.5));
    expect(
      painter.geometry.model.rows.every(
        (row) => row.hourTicks.last.label == '12:00',
      ),
      isTrue,
    );

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
