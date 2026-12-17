part of 'reader.dart';

final _isoClock = RegExp(
  r'^(\d{4})-(\d{1,2})-(\d{1,2})(?:[Tt ](\d{1,2}):(\d{2})(?::(\d{2})(?:\.(\d{1,6}))?)?\s*([Zz]|[+-]\d{2}:?\d{2})?)?$',
);
final _plainClock = RegExp(
  r'^(\d{1,2}):(\d{2})(?::(\d{2}))?\s*(am|pm)?$',
  caseSensitive: false,
);

DateTime? _timeOnly(String input) {
  final text = _key(input);
  if (text == 'noon') return _wall(2000, 1, 1, 12);
  if (text == 'midnight') return _wall(2000, 1, 1);
  final short = RegExp(r'^(\d{1,2})\s*(am|pm)$').firstMatch(text);
  final match = _plainClock.firstMatch(
    short == null ? text : '${short[1]}:00${short[2]}',
  );
  if (match == null) return null;
  var hour = int.parse(match[1]!);
  final period = match[4];
  if (period != null) {
    if (hour < 1 || hour > 12)
      throw const FormatException('Invalid 12-hour clock time.');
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
    int number(int index) => int.parse(match[index] ?? '0');
    final wall = _wall(
      number(1),
      number(2),
      number(3),
      number(4),
      number(5),
      number(6),
      int.parse((match[7] ?? '').padRight(6, '0')),
    );
    final zone = match[8];
    if (zone == null) return read.floating(wall);
    final offset = _zoneOffset(zone.toUpperCase());
    if (offset == null)
      throw const FormatException(
        'Invalid UTC offset in the source timestamp.',
      );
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

bool _ownerField(String name) =>
    RegExp(r'(^|\b)(owner|participant|person|profile|user)(\b|[_-])')
        .hasMatch(_key(name));

void _table(List<List<String>> rows, _Read read) {
  if (rows.isEmpty) throw const FormatException('The spreadsheet has no rows.');
  final headers = rows.first.map(_key).toList();
  final startColumn = headers.indexWhere(
    (label) => RegExp(
      r'^(?:sleep(?: time| start| onset)?|start(?:[ _]?(?:date|time))?|begin(?:ning| time)?)$',
    ).hasMatch(label),
  );
  final endColumn = headers.indexWhere(
    (label) => RegExp(
      r'^(?:wake(?:[ _]?time)?|end(?:[ _]?(?:date|time))?|stop(?: time)?)$',
    ).hasMatch(label),
  );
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
      final dateMatch = _isoClock.firstMatch(cell(dateColumn));
      final date = dateMatch == null
          ? null
          : _wall(
              int.parse(dateMatch[1]!),
              int.parse(dateMatch[2]!),
              int.parse(dateMatch[3]!),
            );
      final start = _timestamp(cell(startColumn), read, date: date);
      final rawEnd = cell(endColumn);
      final endTime = rawEnd.isEmpty ? null : _timeOnly(rawEnd);
      Instant? end;
      if (rawEnd.isNotEmpty) {
        end = _timestamp(rawEnd, read, date: date ?? start.local);
        if (endTime != null && end.utc.isBefore(start.utc)) {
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
        if (value.isNotEmpty)
          details['${headers.elementAtOrNull(i) ?? 'column'} (${i + 1})'] =
              value;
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
