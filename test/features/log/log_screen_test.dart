import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:circalog/app/theme.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/features/log/log_controller.dart';
import 'package:circalog/features/log/log_screen.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

void main() {
  testWidgets('tapping Coffee shows the receipt with Edit and Undo above the tile', (
    tester,
  ) async {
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

    EventRecord? edited;
    EventRecord? undone;
    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(
          body: LogScreen(
            controller: controller,
            onEditEvent: (event) => edited = event,
            onUndoEvent: (event) => undone = event,
          ),
        ),
      ),
    );

    final tile = find.byKey(const Key('tile-t-coffee'));
    expect(tile, findsOneWidget);
    expect(find.text('Log coffee'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);

    await tester.tap(tile);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));

    expect(controller.receipt, isA<Saved>());
    expect(find.text('Me · Coffee saved 16:05'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);

    final receiptBottom = tester
        .getBottomLeft(find.byKey(const Key('log-receipt')))
        .dy;
    final tileTop = tester.getTopLeft(tile).dy;
    expect(receiptBottom, lessThanOrEqualTo(tileTop));

    await tester.tap(find.text('Edit'));
    await tester.pump();
    expect(edited, isNotNull);
    expect(edited!.typeId, const EventTypeId('t-coffee'));

    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect(undone, isNotNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
