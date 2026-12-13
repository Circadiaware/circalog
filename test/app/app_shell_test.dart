import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:circalog/app/app.dart';

void main() {
  Future<void> pumpAt(WidgetTester tester, Size size) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const CircalogApp(databasePath: 'circalog-test.sqlite'),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows four destinations with Log selected by default', (
    tester,
  ) async {
    await pumpAt(tester, const Size(400, 800));

    expect(find.text('Log'), findsWidgets);
    expect(find.text('History'), findsOneWidget);
    expect(find.text('Graphs'), findsOneWidget);
    expect(find.text('More'), findsOneWidget);

    final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(bar.destinations, hasLength(4));
    expect(bar.selectedIndex, 0);
    expect(find.byKey(const Key('log-title')), findsOneWidget);
  });

  testWidgets('uses a rail at 1200 by 800 and keeps Log selected', (
    tester,
  ) async {
    await pumpAt(tester, const Size(1200, 800));

    final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
    expect(rail.destinations, hasLength(4));
    expect(rail.selectedIndex, 0);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byKey(const Key('log-title')), findsOneWidget);
  });

  testWidgets('does not overflow at 400 by 800', (tester) async {
    await pumpAt(tester, const Size(400, 800));
    expect(tester.takeException(), isNull);
  });

  testWidgets('does not overflow at 1200 by 800', (tester) async {
    await pumpAt(tester, const Size(1200, 800));
    expect(tester.takeException(), isNull);
  });
}
