import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:circalog/app/navigation_shell.dart';
import 'package:circalog/app/theme.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/features/log/log_controller.dart';
import 'package:circalog/features/log/log_screen.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

/// Task 4.2 enlarged-text proof. The system text scale is 2.0, twice the
/// default. Tiles stack and grow, labels wrap, and nothing overflows on the Log
/// screen or in the four-destination shell at 400 by 800 and 1200 by 800.
void main() {
  // The approved layout is judged at the two reference sizes with the same
  // enlarged text. A MediaQuery override keeps the real view size and applies
  // the scale exactly as the operating system would.
  Widget scaled(Widget home) {
    return MaterialApp(
      theme: circalogTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: const TextScaler.linear(2.0)),
        child: child!,
      ),
      home: home,
    );
  }

  Future<LogController> startedLog() async {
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
    final person = controller.person!;
    await store.apply(
      StartEvent(
        operationId: OperationId('op-scale-sleep-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 10, 60),
      ),
    );
    await controller.load();
    return controller;
  }

  testWidgets('Log reflows at scale 2.0 on a narrow window', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = await startedLog();

    await tester.pumpWidget(
      scaled(
        Scaffold(
          body: LogScreen(
            controller: controller,
            onEditEvent: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // The tile grows instead of clipping its wrapped label and subtitle.
    final sleepTile = tester.getSize(find.byKey(const Key('tile-t-sleep')));
    expect(sleepTile.height, greaterThanOrEqualTo(112));
    expect(sleepTile.width, greaterThanOrEqualTo(48));
    expect(tester.getTopRight(find.byKey(const Key('tile-t-sleep'))).dx,
        lessThanOrEqualTo(400));

    await tester.tap(find.byKey(const Key('tile-t-coffee')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('log-receipt')), findsOneWidget);
    expect(find.byKey(const Key('receipt-undo')), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('Log reflows at scale 2.0 on a wide window', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = await startedLog();

    await tester.pumpWidget(
      scaled(
        Scaffold(
          body: LogScreen(
            controller: controller,
            onEditEvent: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('the shell reflows at scale 2.0 on both reference widths', (
    tester,
  ) async {
    for (final size in <Size>[
      const Size(400, 800),
      const Size(1200, 800),
    ]) {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(scaled(const NavigationShell()));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'overflow at $size');
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    }
    addTearDown(() => tester.binding.setSurfaceSize(null));
  });
}
