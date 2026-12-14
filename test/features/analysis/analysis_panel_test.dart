import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:circalog/app/theme.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/features/analysis/analysis_screen.dart';
import 'package:circalog/features/editor/event_editor.dart';

import '../../support/analysis_seed.dart';
import '../../support/fixtures.dart';
import '../../support/wake_fixtures.dart';

/// Task 6.2: the analysis panel lists settled statistics with separate Hours
/// and Clock change units, visible exclusions and a route from every
/// contribution back to its entry.
void main() {
  final clock = fakeClockAt(atUtc(2026, 12, 15, 9, 0, 60, 'Europe/Paris'));

  Future<SeededAnalysis> pumpAnalysis(WidgetTester tester) async {
    final seeded = await seedAnalysisFixtures();
    addTearDown(seeded.dispose);
    await tester.binding.setSurfaceSize(const Size(700, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final types = await seeded.store.types();
    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: AnalysisScreen(
          store: seeded.store,
          person: mePerson(),
          types: types,
          clock: clock,
          zone: wakeZone(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    return seeded;
  }

  testWidgets(
    'analysis panel shows separate units, exclusions and opens entries',
    (tester) async {
      final seeded = await pumpAnalysis(tester);

      expect(await seeded.store.disputedEventIds(mePerson().id), <EventId>{
        seeded.disputed.id,
      });
      expect(find.text('Statistics'), findsOneWidget);
      expect(find.text('Hours'), findsOneWidget);
      expect(find.text('Clock change'), findsOneWidget);
      expect(
        find.text('Mean 7.0 h · Median 7.0 h · IQR 4.0 h'),
        findsOneWidget,
      );
      expect(
        find.text('Mean 6.0 h · Median 6.0 h · IQR 2.0 h'),
        findsOneWidget,
      );
      expect(
        find.text('Mean +30 min · Median +30 min · IQR 40 min'),
        findsOneWidget,
      );
      expect(find.text('Excluded (2)'), findsOneWidget);
      expect(
        find.text('Open interval — not counted as complete'),
        findsOneWidget,
      );
      expect(
        find.text('Disputed night — excluded from settled totals'),
        findsOneWidget,
      );
      expect(
        find.byKey(Key('stats-excluded-${seeded.open.id.value}')),
        findsOneWidget,
      );
      expect(
        find.byKey(Key('stats-excluded-${seeded.disputed.id.value}')),
        findsOneWidget,
      );

      Future<void> openAndClose(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
        expect(find.byType(EventEditor), findsOneWidget);
        expect(find.text('Edit entry'), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.byType(EventEditor), findsNothing);
      }

      // A duration contribution opens its night; a tag contribution opens the
      // same entry through the tag section.
      await openAndClose(
        find.byKey(Key('stats-type-t-sleep-entry-${seeded.sleep5h.id.value}')),
      );
      await openAndClose(
        find.byKey(Key('stats-tag-Study-entry-${seeded.sleep7h.id.value}')),
      );
      // An instant count contribution opens its coffee entry.
      await openAndClose(
        find.byKey(Key('stats-type-t-coffee-entry-${seeded.coffee.id.value}')),
      );
      // A clock-change contribution opens the night whose final wake changed.
      await openAndClose(
        find.byKey(Key('stats-clock-entry-${seeded.sleep9h.id.value}')),
      );
      // Excluded entries remain reachable too, open and disputed alike.
      await openAndClose(
        find.byKey(Key('stats-excluded-${seeded.open.id.value}')),
      );
      await openAndClose(
        find.byKey(Key('stats-excluded-${seeded.disputed.id.value}')),
      );
    },
  );
}
