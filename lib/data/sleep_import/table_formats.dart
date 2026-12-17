part of 'reader.dart';

final _isoClock = RegExp(
  r'^(\d{4})-(\d{1,2})-(\d{1,2})(?:[Tt ](\d{1,2}):(\d{2})(?::(\d{2})(?:\.(\d{1,6}))?)?\s*([Zz]|[+-]\d{2}:?\d{2})?)?$',
);
final _plainClock = RegExp(
  r'^(\d{1,2}):(\d{2})(?::(\d{2}))?\s*(am|pm)?$',
  caseSensitive: false,
);

DateTime _isoWall(Match match) {
  int number(int index) => int.parse(match[index] ?? '0');
  return _wall(
    number(1),
    number(2),
    number(3),
    number(4),
    number(5),
    number(6),
    int.parse((match[7] ?? '').padRight(6, '0')),
  );
}

DateTime? _timeOnly(String input) {
  // Normalize spreadsheet clock labels the way people write them: outer and
  // repeated whitespace is ignored and separated period letters ("3p m",
  // "3 P M", "3 pm") describe the same 12-hour clock form.
  final text = _key(input).replaceAll(RegExp(r'\s+'), ' ');
  final compact = text.replaceAllMapped(
    RegExp(r'([ap])\s+m\b'),
    (match) => '${match[1]}m',
  );
  DateTime? named(String word) => switch (word) {
    'noon' || 'midday' => _wall(2000, 1, 1, 12),
    'midnight' => _wall(2000, 1, 1),
    _ => null,
  };
  // Bare names and upstream twelve-prefixed forms ("12 noon",
  // "12:00 noon", "12 midnight", "12:00 midday") all name an exact hour.
  // A non-zero minute part before the name is deliberately not accepted.
  final special = RegExp(r'^(?:12(?::00(?::00)?)?\s*)?(noon|midday|midnight)$')
      .firstMatch(compact);
  if (special != null) return named(special[1]!);
  final short = RegExp(r'^(\d{1,2})\s*(am|pm)$').firstMatch(compact);
  final match = _plainClock.firstMatch(
    short == null ? compact : '${short[1]}:00${short[2]}',
  );
  if (match == null) return null;
  var hour = int.parse(match[1]!);
  final period = match[4];
  if (period != null) {
    if (hour < 1 || hour > 12) {
      throw const FormatException('Invalid 12-hour clock time.');
    }
    hour = hour % 12 + (_key(period) == 'pm' ? 12 : 0);
  }
  return _wall(
    2000,
    1,
    1,
    hour,
    int.parse(match[2]!),
    int.parse(match[3] ?? '0'),
  );
}

Instant _timestamp(String source, _Read read, {DateTime? date}) {
  final text = source.trim();
  if (RegExp(r'^-?\d{10}(?:\d{3})?$').hasMatch(text)) {
    final value = _integer(text);
    return read.epoch(
      text.replaceFirst('-', '').length == 10 ? value * 1000 : value,
    );
  }
  final match = _isoClock.firstMatch(text);
  if (match != null) {
    final wall = _isoWall(match);
    final zone = match[8];
    if (zone == null) return read.floating(wall);
    final offset = _zoneOffset(zone.toUpperCase());
    if (offset == null) {
      throw const FormatException(
        'Invalid UTC offset in the source timestamp.',
      );
    }
    return _atWall(wall, offset);
  }
  final time = date == null ? null : _timeOnly(text);
  if (date != null && time != null) {
    return read.floating(
      _wall(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
        time.second,
      ),
    );
  }
  throw const FormatException('Unrecognized date or time.');
}

final _ownerHeader = RegExp(
  r'(^|[\s_-])(owners?|participants?|persons?|people|profiles?|users?|subject)(id|name|email|identifier)?($|[\s_-])',
);
bool _ownerField(String name) => _ownerHeader.hasMatch(_key(name));

void _table(List<List<String>> rows, _Read read) {
  if (rows.isEmpty) throw const FormatException('The spreadsheet has no rows.');
  final headers = rows.first.map(_key).toList();
  final startDateColumn = headers.indexWhere(
    (label) => const {'start date', 'start_date', 'sleep date'}.contains(label),
  );
  final endDateColumn = headers.indexWhere(
    (label) => const {'end date', 'end_date', 'wake date'}.contains(label),
  );
  var startColumn = headers.indexWhere(
    (label) => RegExp(
      r'^(?:sleep(?: time| start| onset)?|start(?:[ _]?time)?|begin(?:ning| time)?)$',
    ).hasMatch(label),
  );
  var endColumn = headers.indexWhere(
    (label) =>
        RegExp(r'^(?:wake(?:[ _]?time)?|end(?:[ _]?time)?|stop(?: time)?)$')
            .hasMatch(label),
  );
  if (startColumn < 0) startColumn = startDateColumn;
  if (endColumn < 0) endColumn = endDateColumn;
  if (startColumn < 0 || endColumn < 0) {
    throw const FormatException(
      'No supported diary header found. A table needs named start and end columns.',
    );
  }
  if (headers.any(_ownerField)) {
    throw const FormatException(
      'This table identifies source owners. Split it into separate diaries before importing.',
    );
  }
  final statusColumn = headers.indexWhere(
    (label) => const {'status', 'state', 'event', 'activity'}.contains(label),
  );
  final dateColumn = headers.indexWhere(
    (label) => const {'date', 'day'}.contains(label),
  );
  final comments = <int>[
    for (final (index, label) in headers.indexed)
      if (label.isEmpty || RegExp(r'comment|note').hasMatch(label)) index,
  ];
  final standard =
      read.format == SleepFileFormat.standard ||
      (headers.contains('start_timezone') && headers.contains('end_timezone'));
  if (statusColumn < 0 &&
      read.format == SleepFileFormat.auto &&
      !headers[startColumn].startsWith('sleep') &&
      !headers[endColumn].startsWith('wake')) {
    throw const FormatException(
      'This table does not identify sleep records. If it is a sleep diary, select Spreadsheet table and preview again.',
    );
  }
  read.recognize(
    standard ? SleepFileFormat.standard : SleepFileFormat.spreadsheetTable,
  );
  if (statusColumn < 0) {
    read.warnings.add(
      'This is a sleep table without a status column. Its rows are interpreted as sleep entries.',
    );
  }
  for (final row in rows.skip(1)) {
    read.row(() {
      String cell(int i) =>
          row.elementAtOrNull(i < 0 ? row.length : i)?.trim() ?? '';
      DateTime? day(int index) {
        final value = cell(index);
        if (value.isEmpty) return null;
        final match = _isoClock.firstMatch(value);
        if (match == null) {
          throw const FormatException(
            'A table date column needs a valid calendar date.',
          );
        }
        return _wall(
          int.parse(match[1]!),
          int.parse(match[2]!),
          int.parse(match[3]!),
        );
      }

      final date =
          (startDateColumn != startColumn ? day(startDateColumn) : null) ??
          day(dateColumn);
      final start = _timestamp(cell(startColumn), read, date: date);
      final rawEnd = cell(endColumn);
      final endTime = rawEnd.isEmpty ? null : _timeOnly(rawEnd);
      Instant? end;
      if (rawEnd.isNotEmpty) {
        final explicitEndDate = endDateColumn == endColumn
            ? null
            : day(endDateColumn);
        end = _timestamp(
          rawEnd,
          read,
          date: explicitEndDate ?? date ?? start.local,
        );
        if (explicitEndDate == null &&
            endTime != null &&
            end.utc.isBefore(start.utc)) {
          end = _timestamp(
            rawEnd,
            read,
            date: (date ?? start.local).add(const Duration(days: 1)),
          );
        }
      }
      final kind = statusColumn < 0
          ? SleepRecordKind.asleep
          : _status(cell(statusColumn));
      final details = <String, Object?>{};
      for (final (i, value) in row.indexed) {
        if (value.isNotEmpty) {
          details['${headers.elementAtOrNull(i) ?? 'column'} (${i + 1})'] =
              value;
        }
      }
      return SleepImportRecord(
        kind: kind,
        start: start,
        end: end,
        note: comments.map(cell).where((value) => value.isNotEmpty).join('\n'),
        details: details,
      );
    });
  }
}
