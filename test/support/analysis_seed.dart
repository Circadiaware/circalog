import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/event_type.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/person.dart';

import 'fixtures.dart';
import 'stats_fixtures.dart';
import 'temp_database.dart';

/// A store seeded with the named analytics fixtures: five closed Sleep nights
/// with exact durations, one Coffee point, one open Sleep, one disputed Sleep
/// night with a divergent sibling revision and the fixture tags.
final class SeededAnalysis {
  SeededAnalysis({
    required this.path,
    required this.store,
    required this.person,
    required this.sleeps,
    required this.coffee,
    required this.open,
    required this.disputed,
  });

  final String path;
  final SqliteStore store;
  final Person person;

  /// Closed included Sleep nights ordered by the fixture durations 3, 5, 7, 9
  /// and 11 hours.
  final List<EventRecord> sleeps;
  final EventRecord coffee;
  final EventRecord open;
  final EventRecord disputed;

  EventRecord get sleep3h => sleeps[0];
  EventRecord get sleep5h => sleeps[1];
  EventRecord get sleep7h => sleeps[2];
  EventRecord get sleep9h => sleeps[3];
  EventRecord get sleep11h => sleeps[4];

  Future<void> dispose() async {
    await store.close();
    await removeDatabaseFiles(path);
  }
}

Future<SeededAnalysis> seedAnalysisFixtures() async {
  final path = await tempDatabasePath();
  final store = await SqliteStore.open(path);
  final person = await store.createPerson(mePerson());
  await store.ensureDefaultTypes();

  final closedFixtures = <EventRecord>[
    statsSleep3h(),
    statsSleep5h(),
    statsSleep7h(),
    statsSleep9h(),
    statsSleep11h(),
  ];
  final tagsByFixtureId = statsTagsByEvent();
  final sleeps = <EventRecord>[];
  for (final fixture in closedFixtures) {
    final committed = (await store.apply(
      CreateEvent(
        operationId: OperationId('op-analysis-${fixture.id.value}'),
        personId: person.id,
        requestedAt: fixture.start.utc,
        typeId: fixture.typeId,
        start: fixture.start,
        end: fixture.end,
      ),
    ) as Committed).event;
    final tags = tagsByFixtureId[fixture.id] ?? const <String>[];
    if (tags.isEmpty) {
      sleeps.add(committed);
    } else {
      final updated = (await store.apply(
        SetEventTags(
          operationId: OperationId('op-analysis-tags-${committed.id.value}'),
          personId: person.id,
          requestedAt: committed.modifiedAtUtc,
          eventId: committed.id,
          tagNames: tags,
          expectedRevision: committed.revisionId,
        ),
      ) as Committed).event;
      sleeps.add(updated);
    }
  }

  final coffeeFixture = statsCoffee();
  final coffee = (await store.apply(
    StartEvent(
      operationId: const OperationId('op-analysis-coffee'),
      personId: person.id,
      requestedAt: coffeeFixture.start.utc,
      typeId: coffeeType().id,
      start: coffeeFixture.start,
    ),
  ) as Committed).event;

  final openFixture = statsOpenSleep();
  final open = (await store.apply(
    StartEvent(
      operationId: const OperationId('op-analysis-open-sleep'),
      personId: person.id,
      requestedAt: openFixture.start.utc,
      typeId: sleepType().id,
      start: openFixture.start,
    ),
  ) as Committed).event;

  final disputedFixture = statsDisputedNight();
  var disputed = (await store.apply(
    CreateEvent(
      operationId: const OperationId('op-analysis-disputed-night'),
      personId: person.id,
      requestedAt: disputedFixture.start.utc,
      typeId: sleepType().id,
      start: disputedFixture.start,
      end: disputedFixture.end,
    ),
  ) as Committed).event;
  if ((tagsByFixtureId[disputedFixture.id] ?? const <String>[]).isNotEmpty) {
    disputed = (await store.apply(
      SetEventTags(
        operationId: OperationId('op-analysis-tags-${disputed.id.value}'),
        personId: person.id,
        requestedAt: disputed.modifiedAtUtc,
        eventId: disputed.id,
        tagNames: tagsByFixtureId[disputedFixture.id]!,
        expectedRevision: disputed.revisionId,
      ),
    ) as Committed).event;
  }
  // Simulate the sibling revision preserved for a disputed night. The store's
  // local operations always write a linear chain; a rival child of the same
  // parent is how an unresolved conflict is retained in event_revisions.
  final raw = sqlite3.open(path);
  raw.execute('PRAGMA busy_timeout = 5000');
  raw.execute(
    'INSERT INTO event_revisions '
    '(revision_id, event_id, parent_revision_id, snapshot_json, '
    'created_at_utc) VALUES (?, ?, ?, ?, ?)',
    <Object?>[
      'r-rival-${disputed.id.value}',
      disputed.id.value,
      disputed.parentRevisionId?.value,
      jsonEncode(disputed.toJson()),
      disputed.modifiedAtUtc.toIso8601String(),
    ],
  );
  raw.close();

  return SeededAnalysis(
    path: path,
    store: store,
    person: person,
    sleeps: sleeps,
    coffee: coffee,
    open: open,
    disputed: disputed,
  );
}

EventType? findFixtureType(List<EventType> types, EventTypeId id) {
  for (final type in types) {
    if (type.id == id) {
      return type;
    }
  }
  return null;
}
