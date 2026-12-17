part of 'reader.dart';

const _sleepmeterHeader =
    'wake,sleep,bedtime,holes,type,dreams,aid,hindrances,tags,quality,notes';
const _fitbitHeader =
    'start time,end time,minutes asleep,minutes awake,number of awakenings,time in bed,minutes rem sleep,minutes light sleep,minutes deep sleep';
const _androidFields = {'id', 'tz', 'from', 'to', 'hours', 'rating', 'comment'};

bool _androidHeader(List<String> cells) =>
    cells.isNotEmpty &&
    _key(cells.first) == 'id' &&
    cells.map(_key).toSet().containsAll(_androidFields);

void _readRows(List<List<String>> rows, _Read read) {
  if (rows.isEmpty) throw const FormatException('The diary has no rows.');
  final first = rows.first.map(_key).join(',');
  if (_androidHeader(rows.first)) {
    read.recognize(SleepFileFormat.sleepAsAndroid);
    _android(rows, read);
  } else if (first == 'sleep' || first == _fitbitHeader) {
    read.recognize(SleepFileFormat.fitbit);
    _fitbit(rows, read);
  } else if (first == 'sid,start,stop,rating') {
    read.recognize(SleepFileFormat.pleesTracker);
    _plees(rows, read);
  } else if (rows.any((row) => row.map(_key).join(',') == _sleepmeterHeader)) {
    read.recognize(SleepFileFormat.sleepmeter);
    _sleepmeter(rows, read);
  } else if (rows.any(
    (row) => _activityHeaders.contains(row.map(_key).join(',')),
  )) {
    read.recognize(SleepFileFormat.activityLog);
    _activity(rows, read);
  } else {
    _table(rows, read);
  }
}

void _android(List<List<String>> rows, _Read read) {
  if (rows.isEmpty || !_androidHeader(rows.first)) {
    throw const FormatException(
      'The sleep export is missing its record header.',
    );
  }
  read.warnings.add(
    'Tracking start and end are recording boundaries. Explicit manual sleep entries are separate. Device stage labels, samples and ratings remain source details.',
  );
  for (var index = 0; index < rows.length;) {
    final header = rows[index++];
    if (!_androidHeader(header) || index == rows.length) {
      read.skip('Missing or incomplete recording header.');
      continue;
    }
    if (_androidHeader(rows[index])) {
      read.skip('This recording is missing its values.');
      continue;
    }
    final cells = rows[index++];
    final noise = index < rows.length && !_androidHeader(rows[index])
        ? rows[index++]
        : const <String>[];
    read.row(() => _androidRecord(header, cells, noise, read));
  }
}

final _androidDate = RegExp(
  r'^(\d{1,2})\.\s*(\d{1,2})\.\s*(\d{4})\s+(\d{1,2}):(\d{2})$',
);
final _androidEvent = RegExp(r'^([A-Z][A-Z0-9_]*)-(-?\d{9,15})(?:-(.*))?$');
final _sampleClock = RegExp(r'^\d{1,2}:\d{2}(?::\d{2})?$');
final _tagPattern = RegExp(r'(?:^|\s)#([^\s#]+)');

SleepImportRecord _androidRecord(
  List<String> header,
  List<String> cells,
  List<String> noise,
  _Read read,
) {
  final named = {
    for (final (i, label) in header.indexed)
      if (i < cells.length &&
          _key(label) != 'event' &&
          !_sampleClock.hasMatch(label))
        _key(label): cells[i],
  };
  if (!named.keys.toSet().containsAll(_androidFields)) {
    throw const FormatException('Recording values are incomplete.');
  }
  final millis = _integer(named['id']!);
  final hours = _number(named['hours']!);
  if (hours <= 0 || hours > 24 * 31) {
    throw const FormatException('Recording length is not supported.');
  }
  final zone = named['tz']!.trim();
  final endMillis = millis + (hours * Duration.millisecondsPerHour).round();
  int? offset(String field, int epoch) {
    final match = _androidDate.firstMatch(named[field]!);
    if (match == null) return _zoneOffset(zone);
    try {
      final wall = _wall(
        int.parse(match[3]!),
        int.parse(match[2]!),
        int.parse(match[1]!),
        int.parse(match[4]!),
        int.parse(match[5]!),
      );
      // These text fields are minute-resolution. Using the source epoch and
      // elapsed Hours avoids choosing either occurrence of a repeated hour.
      final fixed = _zoneOffset(zone);
      if (fixed != null) return fixed;
      final difference = wall.millisecondsSinceEpoch - epoch;
      final offset = (difference / (15 * 60000)).round() * 15;
      // Modern civil offsets are multiples of 15 minutes. A disagreement
      // bigger than the wall-clock/Hours rounding error is not an offset.
      final tolerance = field == 'to' ? 63000 : 59999;
      return offset.abs() <= 840 &&
              (difference - offset * 60000).abs() <= tolerance
          ? offset
          : null;
    } on FormatException {
      return _zoneOffset(zone);
    }
  }

  final startOffset = offset('from', millis);
  final endOffset = offset('to', endMillis);
  final start = read.epoch(
    millis,
    zone: zone.isEmpty ? null : zone,
    minutes: startOffset,
  );
  final end = read.epoch(
    endMillis,
    zone: zone.isEmpty ? null : zone,
    minutes: endOffset,
  );
  final note = named['comment']!.replaceAll(r' \n ', '\n');
  final tags = [
    for (final match in _tagPattern.allMatches('${named['tags'] ?? ''} $note'))
      match[1]!,
  ];
  final labels = <({String label, int millis, String? value})>[];
  final samples = <Map<String, Object?>>[];
  final unmapped = <String>[];
  // The upstream CSV and workbook writers pad the third row with 13 empty
  // fields. Match noise by bin only when its remaining length is consistent.
  const noisePrefix = 13;
  final noiseValues =
      noise.length > noisePrefix &&
          noise.take(noisePrefix).every((value) => value.isEmpty)
      ? noise.sublist(noisePrefix)
      : noise;
  final expectedBins = header.where(_sampleClock.hasMatch).length;
  final noiseMatches = noiseValues.length == expectedBins;
  var sample = 0;
  final width = header.length > cells.length ? header.length : cells.length;
  for (var index = 0; index < width; index++) {
    final cell = cells.elementAtOrNull(index) ?? '';
    final column = header.elementAtOrNull(index) ?? '';
    final event = _androidEvent.firstMatch(cell);
    final isSample = _sampleClock.hasMatch(column);
    final isEvent =
        event != null &&
        (column.isEmpty || _key(column) == 'event' || isSample);
    if (isSample) {
      samples.add({
        'clock': column,
        if (cell.isNotEmpty && !isEvent) 'movement': cell,
        if (noiseMatches && noiseValues[sample].isNotEmpty)
          'noise': noiseValues[sample],
      });
      sample++;
    }
    if (isEvent) {
      if (event[1] == 'DEVICE') {
        read.warnings.add(
          'Device identifiers and location tokens are skipped.',
        );
      } else {
        labels.add((
          label: event[1]!,
          millis: int.parse(event[2]!),
          value: event[3],
        ));
      }
    } else if (column.isEmpty || _key(column) == 'event') {
      if (cell.isNotEmpty) unmapped.add(cell);
    }
  }
  if (!noiseMatches && noiseValues.isNotEmpty) {
    read.warnings.add(
      'Some noise samples lack matching time columns and are retained unplaced.',
    );
  }
  if ((named['geo'] ?? '').isNotEmpty) {
    read.warnings.add('Device identifiers and location tokens are skipped.');
  }
  if (unmapped.isNotEmpty) {
    read.warnings.add(
      'Some recording fields have no reliable time or event label; they are retained unplaced.',
    );
  }
  labels.sort((a, b) => a.millis.compareTo(b.millis));
  final pending = <String, int?>{};
  final gaps = <SleepImportGap>[];
  final phases = <Map<String, Object?>>[];
  const starts = {
    'AWAKE_START': 'awake',
    'TRACKING_PAUSED': 'pause',
    'LIGHT_START': 'LIGHT',
    'DEEP_START': 'DEEP',
    'REM_START': 'REM',
  };
  const ends = {
    'AWAKE_END': 'awake',
    'TRACKING_RESUMED': 'pause',
    'LIGHT_END': 'LIGHT',
    'DEEP_END': 'DEEP',
    'REM_END': 'REM',
  };
  for (final item in labels) {
    final key = starts[item.label];
    if (key != null) {
      pending[key] = pending.containsKey(key) ? null : item.millis;
      continue;
    }
    final closing = ends[item.label];
    if (closing == null) continue;
    final from = pending.remove(closing);
    if (from != null &&
        millis <= from &&
        from < item.millis &&
        item.millis <= endMillis) {
      if (closing != 'awake' && closing != 'pause') {
        phases.add({'stage': closing, 'start_ms': from, 'end_ms': item.millis});
        continue;
      }
      if (gaps.length >= maxSleepImportGapsPerRecord) {
        throw const SleepImportLimitException(_recordGapLimitMessage);
      }
      // At a clock change, the raw UTC labels have no local endpoint offset.
      final minutes = startOffset == endOffset ? startOffset : null;
      gaps.add((
        start: read.epoch(from, minutes: minutes),
        end: read.epoch(item.millis, minutes: minutes),
        minutes: null,
      ));
    }
  }
  final rating = double.tryParse(named['rating']!);
  final ratingSupported =
      rating != null && rating.isFinite && rating >= 0 && rating <= 5;
  if (!ratingSupported) {
    read.warnings.add(
      'A rating outside the documented scale was retained as source text.',
    );
  }
  return SleepImportRecord(
    kind:
        named['cycles'] == '-1' &&
            named['lenadjust'] == '-1.0' &&
            labels.isEmpty
        ? SleepRecordKind.asleep
        : SleepRecordKind.recording,
    sourceId: '$millis',
    start: start,
    end: end,
    note: note,
    gaps: gaps,
    details: {
      'recording end': 'Start epoch + source Hours',
      for (final item in named.entries)
        if (!const {
          'id',
          'rating',
          'comment',
          'tags',
          'geo',
        }.contains(item.key))
          item.key: item.value,
      'rating': ratingSupported
          ? {'value': rating, 'maximum': 5}
          : named['rating'],
      if (tags.isNotEmpty) 'tags': tags,
      if (labels.isNotEmpty)
        'markers': [
          for (final item in labels)
            {
              'label': item.label,
              'timestamp_ms': item.millis,
              if (item.value != null) 'value': item.value,
            },
        ],
      if (phases.isNotEmpty) 'device stage intervals': phases,
      if (samples.isNotEmpty) 'samples': samples,
      if (!noiseMatches && noiseValues.isNotEmpty)
        'unplaced noise samples': noiseValues,
      if (unmapped.isNotEmpty) 'unplaced values': unmapped,
    },
  );
}

final _fitbitDate = RegExp(
  r'^(\d{2,4})-(\d{2})-(\d{2,4})\s+(\d{1,2}):(\d{2})\s*(am|pm)$',
  caseSensitive: false,
);

void _fitbit(List<List<String>> rows, _Read read) {
  final index = _key(rows.first.first) == 'sleep' ? 1 : 0;
  if (rows.length <= index ||
      rows[index].map(_key).join(',') != _fitbitHeader) {
    throw const FormatException('The Fitbit sleep CSV header does not match.');
  }
  DateTime clock(String text) {
    final match = _fitbitDate.firstMatch(text.trim());
    if (match == null || match[1]!.length == match[3]!.length) {
      throw const FormatException('Unrecognized Fitbit date.');
    }
    final usesYearFirst = match[1]!.length == 4;
    final hour = int.parse(match[4]!);
    if (hour < 1 || hour > 12) {
      throw const FormatException('Invalid 12-hour clock time.');
    }
    return _wall(
      int.parse(match[usesYearFirst ? 1 : 3]!),
      int.parse(match[2]!),
      int.parse(match[usesYearFirst ? 3 : 1]!),
      hour % 12 + (_key(match[6]!) == 'pm' ? 12 : 0),
      int.parse(match[5]!),
    );
  }

  for (final row in rows.skip(index + 1)) {
    read.row(() {
      if (row.length < 4 || row.length > 9) {
        throw const FormatException(
          'Fitbit rows need their two boundaries and sleep and awake totals.',
        );
      }
      Instant instant(String value) => _fitbitDate.hasMatch(value.trim())
          ? read.floating(clock(value))
          : _timestamp(value, read);
      final start = instant(row[0]);
      final end = instant(row[1]);
      final asleep = _integer(row[2].replaceAll(',', ''));
      final awake = _integer(row[3].replaceAll(',', ''));
      const maxMinutes = 31 * 24 * 60;
      if (asleep < 0 ||
          awake < 0 ||
          asleep > maxMinutes ||
          awake > maxMinutes) {
        throw const FormatException(
          'Sleep or wake total is outside the supported range.',
        );
      }
      final agrees =
          end.utc.difference(start.utc) == Duration(minutes: asleep + awake);
      if (!agrees) {
        read.warnings.add(
          'Some Fitbit totals disagree with the recorded clock times. Those intervals are retained as recordings and excluded from sleep analysis.',
        );
      }
      return SleepImportRecord(
        kind: agrees && asleep > 0
            ? SleepRecordKind.asleep
            : SleepRecordKind.recording,
        start: start,
        end: end,
        gaps: agrees && awake > 0
            ? [(start: null, end: null, minutes: awake)]
            : const [],
        details: {
          for (final (i, name) in rows[index].indexed)
            name: row.elementAtOrNull(i),
        },
      );
    });
  }
}

void _plees(List<List<String>> rows, _Read read) {
  for (final row in rows.skip(1)) {
    read.row(() {
      if (row.length != 4) {
        throw const FormatException('Plees Tracker rows need four columns.');
      }
      final id = _integer(row[0]);
      final start = _integer(row[1]);
      final end = _integer(row[2]);
      if (id < 1 || end <= start) {
        throw const FormatException('Missing ID or invalid tracking interval.');
      }
      final rating = int.tryParse(row[3], radix: 10);
      if (rating == null || rating < 0 || rating > 5) {
        read.warnings.add(
          'A rating outside the documented scale was retained as source text.',
        );
      }
      return SleepImportRecord(
        kind: SleepRecordKind.asleep,
        // The small counter can restart on another installation.
        sourceId: '$id:$start',
        start: read.epoch(start),
        end: read.epoch(end),
        details: {
          'sid': id,
          'rating': rating != null && rating >= 0 && rating <= 5
              ? {'value': rating, 'maximum': 5}
              : row[3],
        },
      );
    });
  }
}

void _sleepmeter(List<List<String>> rows, _Read read) {
  final labels = <String, Map<String, String>>{};
  String? section;
  final index = rows.indexWhere(
    (row) => row.map(_key).join(',') == _sleepmeterHeader,
  );
  for (final row in rows.take(index)) {
    final first = _key(row.first);
    if (const {
      'custom_aid_id',
      'custom_hindrance_id',
      'custom_tag_id',
    }.contains(first)) {
      section = first;
      labels[section] = {};
    } else if (section != null &&
        row.length >= 2 &&
        first.startsWith('custom_')) {
      labels[section]![row.first] = row.last;
    } else {
      read.warnings.add('Unrecognized Sleepmeter definitions were skipped.');
    }
  }
  List<String> expand(String source, String family) => [
    for (final label in source.split('|'))
      if (label.isNotEmpty && label != 'NONE') labels[family]?[label] ?? label,
  ];

  for (final row in rows.skip(index + 1)) {
    read.row(() {
      if (row.length < 11) {
        throw const FormatException('A Sleepmeter row is incomplete.');
      }
      final wake = _timestamp(row[0], read);
      final sleep = _timestamp(row[1], read);
      final bed = _timestamp(row[2], read);
      if (sleep.utc.isBefore(bed.utc) || wake.utc.isBefore(sleep.utc)) {
        throw const FormatException(
          'Bedtime, sleep and wake are out of order.',
        );
      }
      final gaps = <SleepImportGap>[];
      final unplaced = <String>[];
      for (final gap in row[3].split('|').where((part) => part.isNotEmpty)) {
        final match = RegExp(r'^(\d+)-(\d+)$').firstMatch(gap);
        final from = match == null ? null : int.tryParse(match[1]!);
        final to = match == null ? null : int.tryParse(match[2]!);
        if (from == null ||
            to == null ||
            from >= to ||
            to > wake.utc.difference(sleep.utc).inMinutes) {
          unplaced.add(gap);
          continue;
        }
        if (gaps.length >= maxSleepImportGapsPerRecord) {
          throw const SleepImportLimitException(_recordGapLimitMessage);
        }
        Instant at(int minute) => read.epoch(
          sleep.utc.millisecondsSinceEpoch +
              minute * Duration.millisecondsPerMinute,
          minutes: sleep.offsetMinutes == wake.offsetMinutes
              ? sleep.offsetMinutes
              : null,
        );
        gaps.add((start: at(from), end: at(to), minutes: null));
      }
      if (unplaced.isNotEmpty) {
        read.warnings.add(
          'Some Sleepmeter gaps are out of range; the source values are retained without a placed gap.',
        );
      }
      final quality = int.tryParse(row[9], radix: 10);
      final slept = wake.utc.isAfter(sleep.utc);
      return SleepImportRecord(
        kind: slept ? SleepRecordKind.asleep : SleepRecordKind.inBed,
        start: slept ? sleep : bed,
        end: wake,
        inBed: bed,
        note: row[10],
        gaps: gaps,
        details: {
          'type': row[4],
          'dreams': row[5],
          'aids': expand(row[6], 'custom_aid_id'),
          'hindrances': expand(row[7], 'custom_hindrance_id'),
          'tags': expand(row[8], 'custom_tag_id'),
          'source tag IDs': row[8],
          'quality': quality != null && quality >= 0 && quality <= 10
              ? {'value': quality, 'maximum': 10}
              : row[9],
          if (!slept) 'reported sleep minutes': 0,
          if (unplaced.isNotEmpty) 'unplaced holes': unplaced,
          if (row.length > 11) 'extra fields': row.sublist(11),
        },
      );
    });
  }
}

void _sleepChart(Uint8List bytes, _Read read) {
  const width = 12;
  if (bytes.length % width != 0 || bytes.length ~/ width > _recordLimit) {
    throw const FormatException(
      'SleepChart needs complete 12-byte records (up to 10,000).',
    );
  }
  final data = ByteData.sublistView(bytes);
  const epochMinutes = 15776640;
  var previous = 1.0;
  for (var offset = 0; offset < bytes.length; offset += width) {
    final start = data.getFloat32(offset, Endian.little);
    final end = data.getFloat32(offset + 4, Endian.little);
    if (!start.isFinite ||
        !end.isFinite ||
        start < previous ||
        end <= start ||
        end > 2921940) {
      throw const FormatException(
        'Invalid SleepChart dates or overlapping records.',
      );
    }
    previous = end;
    Instant time(double day) =>
        read.epoch((epochMinutes + day * 1440).round() * 60000);
    read.row(() {
      final from = time(start);
      final to = time(end);
      if (!to.utc.isAfter(from.utc)) {
        throw const FormatException(
          'SleepChart span rounds to less than one minute.',
        );
      }
      return SleepImportRecord(
        kind: SleepRecordKind.asleep,
        start: from,
        end: to,
        details: {
          'forced awakening': bytes[offset + 8] == 0,
          'delayed retirement': bytes[offset + 9] == 0,
          'reserved bytes': [bytes[offset + 10], bytes[offset + 11]],
        },
      );
    });
  }
}

const _activityHeaders = {
  'activitystart,activityend',
  'activity started,activity ended',
};

void _activity(List<List<String>> rows, _Read read) {
  final header = rows.indexWhere(
    (row) => _activityHeaders.contains(row.map(_key).join(',')),
  );
  if (header < 0) {
    throw const FormatException('Activity Log is missing its header.');
  }
  var maximumGap = const Duration(hours: 32);
  var maximumSeen = false;
  void setting(List<String> row) {
    final value = row.join('=').split('=');
    if (value.length == 2 && _key(value.first) == 'maximum_day_length_ms') {
      if (maximumSeen) {
        throw const FormatException(
          'Activity Log repeats the maximum day length.',
        );
      }
      maximumSeen = true;
      final length = _integer(value.last);
      if (length <= 0 || length > const Duration(days: 31).inMilliseconds) {
        throw const FormatException(
          'Activity Log maximum day length is out of range.',
        );
      }
      maximumGap = Duration(milliseconds: length);
    } else if (_key(value.first) != 'setting') {
      read.warnings.add('Unknown Activity Log settings were skipped.');
    }
  }

  Instant clock(String time) {
    final value = int.tryParse(time, radix: 10);
    if (value == null) return _timestamp(time, read);
    return read.epoch(
      value >= 1000000000 && value < 10000000000 ? value * 1000 : value,
    );
  }

  var readingSettings = true;
  for (final (index, row) in rows.indexed) {
    if (index == header) {
      readingSettings = false;
      continue;
    }
    if (row.length == 2 &&
        _key(row.first) == 'setting' &&
        _key(row.last) == 'value') {
      readingSettings = true;
      continue;
    }
    if (readingSettings) {
      setting(row);
      continue;
    }
    read.row(() {
      if (row.length != 2) {
        throw const FormatException('Activity records need two timestamps.');
      }
      return SleepImportRecord(
        kind: SleepRecordKind.activity,
        start: clock(row[0]),
        end: clock(row[1]),
      );
    });
  }
  read.warnings.add(
    'Activity Log contains activity times. Longer gaps are estimated inactivity, excluded from sleep and wake analysis.',
  );
  final sorted = [...read.records]
    ..sort((a, b) => a.start.utc.compareTo(b.start.utc));
  Instant? previousEnd;
  for (final record in sorted) {
    if (previousEnd != null) {
      final gap = record.start.utc.difference(previousEnd.utc);
      if (gap > const Duration(hours: 1) && gap < maximumGap) {
        final from = previousEnd;
        read.row(
          () => SleepImportRecord(
            kind: SleepRecordKind.inactivity,
            start: from,
            end: record.start,
            details: {
              'inference':
                  'Gap between recorded activities; may include waking time.',
            },
          ),
        );
      }
    }
    if (previousEnd == null || record.end!.utc.isAfter(previousEnd.utc)) {
      previousEnd = record.end;
    }
  }
}

void _standardJson(String text, _Read read) {
  read.recognize(SleepFileFormat.standard);
  // Keep the JSON decoder's recursion bounded even for otherwise valid input.
  var depth = 0, quoted = false, escaped = false;
  for (final char in text.codeUnits) {
    if (quoted) {
      if (escaped) {
        escaped = false;
      } else if (char == 92) {
        escaped = true;
      } else if (char == 34) {
        quoted = false;
      }
    } else if (char == 34) {
      quoted = true;
    } else if (char == 123 || char == 91) {
      if (++depth > 32) {
        throw const FormatException('The JSON diary is nested too deeply.');
      }
    } else if (char == 125 || char == 93) {
      depth--;
    }
  }
  final Object? root;
  try {
    root = jsonDecode(text);
  } on FormatException {
    throw const FormatException('Malformed sleep diary JSON.');
  }
  if (root is! Map<String, Object?> ||
      root['file_format'] != 'Standard' ||
      root['records'] is! List) {
    throw const FormatException('Expected Sleep Diary Standard JSON.');
  }
  final records = root['records'] as List;
  if (records.length > _recordLimit) {
    throw const FormatException(
      'This file has more than 10,000 records. Split the source file.',
    );
  }
  if (root.keys.any(_ownerField) ||
      records.any(
        (row) => row is Map<String, Object?> && row.keys.any(_ownerField),
      )) {
    throw const FormatException(
      'This file identifies source owners. Split it into separate diaries before importing.',
    );
  }
  read.warnings.add(
    'Standard JSON stores source tags, timed comments and duration. File settings and inferred day statistics are skipped.',
  );
  for (final item in records) {
    read.row(() {
      if (item is! Map<String, Object?> || item['start'] is! int) {
        throw const FormatException('A Standard entry has no start epoch.');
      }
      final kind = _status(
        item['status'] is String ? item['status']! as String : '',
      );
      final start = read.epoch(
        item['start']! as int,
        zone: _zone(item['start_timezone']),
      );
      final rawEnd = item['end'];
      if (rawEnd != null && rawEnd is! int) {
        throw const FormatException('Invalid end epoch.');
      }
      final end = rawEnd == null
          ? null
          : read.epoch(rawEnd as int, zone: _zone(item['end_timezone']));
      final comments = item['comments'] is List
          ? item['comments']! as List
          : const [];
      final note = [
        for (final comment in comments)
          if (comment is String)
            comment
          else if (comment is Map && comment['text'] is String)
            comment['text'] as String,
      ].join('\n');
      final duration = item['duration'];
      final gaps = <SleepImportGap>[];
      if (kind == SleepRecordKind.asleep &&
          duration is int &&
          end != null &&
          duration >= 0) {
        final missing = end.utc.difference(start.utc).inMilliseconds - duration;
        if (missing > 0 && missing % 60000 == 0) {
          gaps.add((start: null, end: null, minutes: missing ~/ 60000));
        } else if (missing != 0) {
          read.warnings.add(
            'Some Standard durations are incompatible with the endpoints or cannot be expressed as whole-minute gaps. They are retained as source details.',
          );
        }
      }
      const retained = {
        'status',
        'start',
        'end',
        'start_timezone',
        'end_timezone',
        'duration',
        'comments',
        'tags',
      };
      if (item.keys.any((key) => !retained.contains(key))) {
        read.warnings.add('Additional Standard record fields are skipped.');
      }
      final details = {
        for (final entry in item.entries)
          if (retained.contains(entry.key)) entry.key: entry.value,
      };
      if (!_finiteJson(details)) {
        throw const FormatException('A Standard entry has a non-finite value.');
      }
      final uncertainDuration =
          kind == SleepRecordKind.asleep &&
          end != null &&
          duration is int &&
          duration != end.utc.difference(start.utc).inMilliseconds &&
          gaps.isEmpty;
      return SleepImportRecord(
        kind: uncertainDuration ? SleepRecordKind.recording : kind,
        start: start,
        end: end,
        note: note,
        gaps: gaps,
        details: details,
      );
    });
  }
}

String? _zone(Object? raw) => raw is String && raw.isNotEmpty ? raw : null;

bool _finiteJson(Object? value) => switch (value) {
  num number => number.isFinite,
  Map map => map.values.every(_finiteJson),
  List list => list.every(_finiteJson),
  _ => true,
};

SleepRecordKind _status(String status) => switch (_key(status)) {
  'asleep' || 'sleep' || 'sleeping' || 'nap' => SleepRecordKind.asleep,
  'awake' || 'wake' || 'woke up' || 'out of bed' => SleepRecordKind.awake,
  'in bed' || 'bedtime' => SleepRecordKind.inBed,
  _ => throw const FormatException('Status is not sleep, wake or in bed.'),
};
