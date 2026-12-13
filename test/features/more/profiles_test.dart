import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:circalog/app/theme.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/features/log/log_controller.dart';
import 'package:circalog/features/log/log_screen.dart';
import 'package:circalog/features/more/profiles_screen.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

void main() {
  test(
    'people keep distinct entries and the device selection survives reopen',
    () async {
      final path = await tempDatabasePath();
      final store = await SqliteStore.open(path);
      final controller = LogController(
        store: store,
        clock: fakeClockAt(atUtc(2026, 12, 11, 12, 0, 60)),
      );
      addTearDown(controller.dispose);
      await controller.load();
      final me = controller.person!;

      final inez = await controller.createPerson('Inez');
      final leo = await controller.createPerson('Leo');
      expect(
        controller.people.map((person) => person.id.value),
        containsAll(<String>[me.id.value, inez.id.value, leo.id.value]),
      );

      await controller.switchPerson(leo.id);
      expect(controller.person?.id, leo.id);
      await controller.onTapType(const EventTypeId('t-sleep'));
      expect(controller.receipt, isA<Saved>());
      expect(
        (controller.receipt as Saved).text,
        'Leo · Sleep saved 12:00',
      );
      final leoOpen = controller.activeEventFor(const EventTypeId('t-sleep'));
      expect(leoOpen, isNotNull);

      await controller.switchPerson(inez.id);
      expect(controller.person?.id, inez.id);
      expect(controller.activeEventFor(const EventTypeId('t-sleep')), isNull);
      expect(await store.history(inez.id), isEmpty);
      expect(await store.history(leo.id), hasLength(1));

      await controller.onTapType(const EventTypeId('t-coffee'));
      expect(controller.receipt, isA<Saved>());
      expect(await store.countEvents(inez.id), 1);
      expect(await store.countEvents(leo.id), 1);

      await controller.switchPerson(leo.id);
      expect(
        controller.activeEventFor(const EventTypeId('t-sleep'))?.id,
        leoOpen!.id,
      );

      await controller.renamePerson(leo.id, 'Leo M.');
      expect(controller.person?.displayName, 'Leo M.');
      expect(controller.people.map((person) => person.displayName), contains(
        'Leo M.',
      ));
      expect(await store.countEvents(leo.id), 1);
      expect(await store.countEvents(inez.id), 1);

      await controller.switchPerson(leo.id);
      await store.close();

      final reopened = await SqliteStore.open(path);
      addTearDown(() async {
        await reopened.close();
        await removeDatabaseFiles(path);
      });
      final second = LogController(
        store: reopened,
        clock: fakeClockAt(atUtc(2026, 12, 11, 13, 0, 60)),
      );
      addTearDown(second.dispose);
      await second.load();

      expect(reopened.settings.selectedPerson, leo.id);
      expect(second.person?.id, leo.id);
      expect(second.person?.displayName, 'Leo M.');
      expect(second.people, hasLength(3));
      expect(
        second.activeEventFor(const EventTypeId('t-sleep'))?.id,
        leoOpen.id,
      );
      expect(await reopened.history(inez.id), hasLength(1));
      expect(await reopened.history(leo.id), hasLength(1));
    },
  );

  testWidgets('the Log header switches the diary and profiles explain the lock', (
    tester,
  ) async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    final controller = LogController(
      store: store,
      clock: fakeClockAt(atUtc(2026, 12, 11, 12, 0, 60)),
    );
    addTearDown(() async {
      controller.dispose();
      await store.close();
      await removeDatabaseFiles(path);
    });
    await controller.load();
    final inez = await controller.createPerson('Inez');
    var manageOpened = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(
          body: LogScreen(
            controller: controller,
            onManagePeople: () => manageOpened++,
          ),
        ),
      ),
    );

    expect(find.byKey(const Key('log-person')), findsOneWidget);
    expect(find.text('Me'), findsOneWidget);

    await tester.tap(find.byKey(const Key('person-switcher')));
    await tester.pumpAndSettle();
    expect(find.text('Inez'), findsOneWidget);
    await tester.tap(find.byKey(Key('switch-${inez.id.value}')));
    await tester.pumpAndSettle();

    expect(controller.person?.id, inez.id);
    expect(
      tester.widget<Text>(find.byKey(const Key('log-person'))).data,
      'Inez',
    );

    await tester.tap(find.byKey(const Key('person-switcher')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('manage-people')));
    await tester.pumpAndSettle();
    expect(manageOpened, 1);

    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: ProfilesScreen(controller: controller),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('profiles-explanation')), findsOneWidget);
    expect(find.textContaining('not a security lock'), findsOneWidget);
    expect(find.byKey(Key('profile-${inez.id.value}')), findsOneWidget);
    expect(find.text('Selected on this device'), findsOneWidget);
  });
}
