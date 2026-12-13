import 'package:flutter_test/flutter_test.dart';

import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/ids.dart';

import '../support/fixtures.dart';

void main() {
  test('offset change keeps two elapsed hours', () {
    final start = Instant(
      utc: DateTime.utc(2026, 12, 11, 23, 30),
      offsetMinutes: 120,
      zoneName: 'Europe/Paris',
    );
    final end = Instant(
      utc: DateTime.utc(2026, 12, 12, 1, 30),
      offsetMinutes: 60,
      zoneName: 'Europe/Paris',
    );
    expect(end.utc.difference(start.utc), const Duration(hours: 2));
    expect(end.offsetMinutes, 60);
    expect(start.local.hour, 1);
    expect(start.local.day, 12);
    expect(end.local.hour, 2);
    expect(end.local.day, 12);
  });

  test('round-trips UTC, original offset and named zone through JSON', () {
    final instant = atUtc(2026, 12, 11, 23, 10, 60, 'Europe/Paris');
    final restored = Instant.fromJson(instant.toJson());
    expect(restored, instant);
    expect(restored.utc, DateTime.utc(2026, 12, 11, 22, 10));
    expect(restored.offsetMinutes, 60);
    expect(restored.zoneName, 'Europe/Paris');
    expect(restored.local.hour, 23);
    expect(restored.local.minute, 10);
  });

  test('treats a missing zone as unknown, never as UTC', () {
    final instant = atUtc(2026, 12, 11, 23, 10, 60);
    expect(instant.zoneName, isNull);
    expect(instant.offsetMinutes, 60);
    final restored = Instant.fromJson(instant.toJson());
    expect(restored.zoneName, isNull);
  });

  test('newId returns 32 lowercase hex characters and stays unique', () {
    final ids = <String>{};
    for (var index = 0; index < 1000; index++) {
      final id = newId();
      expect(id, matches(RegExp(r'^[0-9a-f]{32}$')));
      ids.add(id);
    }
    expect(ids, hasLength(1000));
  });

  test('typed identifiers keep their string value', () {
    const person = PersonId('p-me');
    const event = EventId('e-1');
    const revision = RevisionId('r-1');
    expect(person.value, 'p-me');
    expect(event.value, 'e-1');
    expect(revision.value, 'r-1');
    expect(person, const PersonId('p-me'));
  });
}
