import 'dart:typed_data';

import 'package:circalog/data/sleep_import/reader.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/sleep_import_files.dart';

String _csvRow(List<String> cells) => cells
    .map(
      (value) => value.contains(RegExp(r'[",\r\n]'))
          ? '"${value.replaceAll('"', '""')}"'
          : value,
    )
    .join(',');

String _holes(int count) =>
    [for (var i = 0; i < count; i++) '${i * 2}-${i * 2 + 1}'].join('|');

String _sleepmeterSource(String holes, {int records = 1}) {
  final lines = <String>[
    'wake,sleep,bedtime,holes,type,dreams,aid,hindrances,tags,quality,notes',
    for (var i = 0; i < records; i++)
      _csvRow([
        '2024-10-27T00:00:00+0200',
        '2024-10-26T00:00:00+0200',
        '2024-10-26T00:00:00+0200',
        holes,
        '',
        '',
        '',
        '',
        '',
        '8',
        'Synthetic',
      ]),
  ];
  return '${lines.join('\n')}\n';
}

String _androidSource(int gaps, {int records = 1}) {
  final header = [
    ...androidSleepHeader.split(','),
    for (var i = 0; i < gaps; i++) ...['Event', 'Event'],
  ];
  const baseMillis = 1729985400000;
  final lines = <String>[];
  for (var record = 0; record < records; record++) {
    final cells = <String>[
      '$baseMillis',
      'UTC',
      '26. 10. 2024 23:30',
      '27. 10. 2024 23:30',
      '',
      '24',
      '4',
      'Synthetic',
      '',
      '',
      '',
      '',
      '',
      '',
      '',
    ];
    for (var i = 0; i < gaps; i++) {
      final start = baseMillis + i * 120000;
      cells
        ..add('AWAKE_START-$start')
        ..add('AWAKE_END-${start + 60000}');
    }
    lines
      ..add(_csvRow(header))
      ..add(_csvRow(cells));
  }
  return '${lines.join('\r\n')}\r\n';
}

void main() {
  test('generic interval tables require explicit confirmation that they describe sleep', () {
    final input = sleepText(
      'Start,End\n2024-06-03T23:10:00Z,2024-06-04T06:35:00Z\n',
    );
    expect(() => readSleepDiary(input), throwsFormatException);
    final diary = readSleepDiary(
      input,
      format: SleepFileFormat.spreadsheetTable,
    );
    expect(diary.records.single.kind, SleepRecordKind.asleep);
    expect(diary.warnings.join(' '), contains('without a status column'));
  });

  test('manually entered sleep is distinguished from recording boundaries', () {
    final parsed = readSleepDiary(
      sleepText(
        '$androidSleepHeader\n'
        '"1729985400000","Europe/Paris","27. 10. 2024 1:30","27. 10. 2024 3:30",'
        '"27. 10. 2024 7:00","3.000","4.25","Synthetic manual night","10000",'
        '"-1","-1.0","-1","-1.0","-1.0",""\n',
      ),
    );
    expect(parsed.records.single.kind, SleepRecordKind.asleep);
    expect(parsed.records.single.start.utc, DateTime.utc(2024, 10, 26, 23, 30));
  });

  test(
    'mismatched source wall time does not manufacture an odd UTC offset',
    () {
      final diary = readSleepDiary(
        sleepText(
          androidSleepFixture.replaceFirst(
            '1:30","27. 10. 2024',
            '1:39","27. 10. 2024',
          ),
        ),
      );
      expect(diary.records.single.start.offsetMinutes, 0);
      expect(diary.records.single.start.zoneName, 'Europe/Paris');
      expect(diary.warnings.join(' '), contains('shown in UTC'));
    },
  );

  test(
    'paired stage epochs remain available as device labels, not sleep onsets',
    () {
      final staged = androidSleepFixture
          .replaceFirst(
            '"1:30","Event","Event"',
            '"1:30","Event","Event","Event","Event"',
          )
          .replaceFirst(
            '"AWAKE_END-1729993200000"',
            '"AWAKE_END-1729993200000","REM_START-1729993800000","REM_END-1729994400000"',
          );
      final record = readSleepDiary(sleepText(staged)).records.single;
      expect(record.kind, SleepRecordKind.recording);
      expect(record.details['device stage intervals'], [
        {'stage': 'REM', 'start_ms': 1729993800000, 'end_ms': 1729994400000},
      ]);
    },
  );

  test(
    'tabular start and end dates do not erase separately supplied times',
    () {
      final source = sleepText(
        'Start Date,Start Time,End Date,End Time,Note\n'
        '2024-10-26,23:10,2024-10-27,08:35,Exact clocks\n'
        '2024-10-26,23:10,2024-10-26,08:35,Invalid explicit end\n',
      );
      final diary = readSleepDiary(
        source,
        format: SleepFileFormat.spreadsheetTable,
        offsetMinutes: 60,
      );
      expect(
        diary.records.single.start.utc,
        DateTime.utc(2024, 10, 26, 22, 10),
      );
      expect(diary.records.single.end!.utc, DateTime.utc(2024, 10, 27, 7, 35));
      expect(diary.skipped, 1);
    },
  );

  test(
    'owner-bearing Standard files require separate review of the source people',
    () {
      final input = sleepText(
        '{"file_format":"Standard","records":['
        '{"status":"asleep","start":1717452000000,"end":1717480800000},'
        '{"status":"asleep","start":1717492000000,"end":1717500800000,"ownerId":"another"}]}',
      );
      expect(() => readSleepDiary(input), throwsFormatException);
    },
  );

  test('Activity Log settings after records are used exactly once', () {
    final tail = 'Setting,Value\nmaximum_day_length_ms,21600000\n';
    const body =
        'ActivityStart,ActivityEnd\n'
        '2024-06-03T22:00:00Z,2024-06-03T22:30:00Z\n'
        '2024-06-04T06:00:00Z,2024-06-04T06:30:00Z\n';
    final diary = readSleepDiary(sleepText('$body$tail'));
    expect(
      diary.records.map((r) => r.kind),
      everyElement(SleepRecordKind.activity),
    );
    expect(
      () => readSleepDiary(sleepText('$body$tail$tail')),
      throwsFormatException,
    );
  });

  test(
    'recording epoch and elapsed duration resolve both fall-back offsets',
    () {
      final result = readSleepDiary(sleepText(androidSleepFixture));
      final record = result.records.single;
      expect(result.format, SleepFileFormat.sleepAsAndroid);
      expect(record.kind, SleepRecordKind.recording);
      expect(record.start.utc, DateTime.utc(2024, 10, 26, 23, 30));
      expect(record.start.offsetMinutes, 120);
      expect(record.end!.utc, DateTime.utc(2024, 10, 27, 2, 30));
      expect(record.end!.offsetMinutes, 60);
      expect(record.note, 'Quiet, "synthetic" #test');
      expect(record.details['rating'], {'value': 3.25, 'maximum': 5});
      expect(record.details['tags'], ['test']);
      expect(record.details['samples'], [
        {'clock': '1:30', 'movement': '0.1', 'noise': '0.4'},
      ]);
      expect(record.details.values, isNot(contains('private-location-token')));
      expect(record.gaps.single.start!.utc, DateTime.utc(2024, 10, 27, 1, 30));
      expect(record.gaps.single.end!.utc, DateTime.utc(2024, 10, 27, 1, 40));
      expect(result.warnings.join(' '), contains('location'));
    },
  );

  test(
    'ZIP reads only the selected sleep member and validates its checksum',
    () {
      final zip = sleepZip({
        'sleep-export.csv': androidSleepFixture,
        'prefs.xml': '<fixture-private/>',
        'alarms.json': '[]',
      });
      final result = readSleepDiary(zip);
      expect(result.records.single.sourceId, '1729985400000');
      expect(result.warnings.join(' '), contains('preferences'));
      final central = ByteData.sublistView(
        zip,
        zip.length - 22,
      ).getUint32(16, Endian.little);
      zip[central + 16] ^= 1;
      expect(() => readSleepDiary(zip), throwsFormatException);
    },
  );

  test('ZIP rejects one member with an expansion beyond the declared size', () {
    final zip = sleepZip({
      'sleep-export.csv': '$androidSleepFixture${' ' * 50000}',
    });
    final central = ByteData.sublistView(
      zip,
      zip.length - 22,
    ).getUint32(16, Endian.little);
    final view = ByteData.sublistView(zip);
    view.setUint32(central + 24, 100, Endian.little);
    view.setUint32(22, 100, Endian.little);
    expect(() => readSleepDiary(zip), throwsFormatException);
  });

  test(
    'Fitbit dates require an explicit offset and leave awake minutes unplaced',
    () {
      final bytes = sleepText(
        'Sleep\r\n'
        'Start Time,End Time,Minutes Asleep,Minutes Awake,Number of Awakenings,Time in Bed,Minutes REM Sleep,Minutes Light Sleep,Minutes Deep Sleep\r\n'
        '"2024-06-03 11:10PM","04-06-2024 6:10 am","400","20","2","N/A","90","250","60"\r\n',
      );
      expect(() => readSleepDiary(bytes), throwsA(isA<SleepOffsetRequired>()));
      final record = readSleepDiary(bytes, offsetMinutes: -240).records.single;
      expect(record.start.utc, DateTime.utc(2024, 6, 4, 3, 10));
      expect(record.end!.utc, DateTime.utc(2024, 6, 4, 10, 10));
      expect(record.gaps.single.minutes, 20);
      expect(record.gaps.single.start, isNull);
      expect(record.details['Minutes REM Sleep'], '90');
    },
  );

  test(
    'Plees Tracker reads epoch milliseconds, zero rating and invalid rows',
    () {
      final result = readSleepDiary(
        sleepText(
          'sid,start,stop,rating\n'
          '1,1717452000000,1717480800000,0\n'
          '2,1717452000000,1717400000000,5\n',
        ),
      );
      expect(result.skipped, 1);
      final record = result.records.single;
      expect(record.start.utc, DateTime.utc(2024, 6, 3, 22));
      expect(record.details['rating'], {'value': 0, 'maximum': 5});
      expect(record.start.zoneName, isNull);
    },
  );

  test('Sleepmeter keeps endpoint offsets, bedtime, relative holes and custom labels', () {
    final result = readSleepDiary(
      sleepText(
        'custom_tag_id,name\n'
        'CUSTOM_0001,"Reading, with ""quotes"""\n\n'
        'wake,sleep,bedtime,holes,type,dreams,aid,hindrances,tags,quality,notes\n'
        '"2024-10-27 03:00+0100","2024-10-27 01:00+0200","2024-10-27 00:45+0200",'
        '30-40,NIGHT_SLEEP,NONE,NONE,NONE,CUSTOM_0001,8,"Synthetic note"\n',
      ),
    );
    final record = result.records.single;
    expect(record.inBed!.utc, DateTime.utc(2024, 10, 26, 22, 45));
    expect(record.end!.offsetMinutes, 60);
    expect(record.gaps.single.start!.utc, DateTime.utc(2024, 10, 26, 23, 30));
    expect(record.details['tags'], ['Reading, with "quotes"']);
    expect(record.note, 'Synthetic note');
  });

  test('SleepChart byte order and flags are only used when requested', () {
    final input = ByteData(12)
      ..setFloat32(0, 1, Endian.little)
      ..setFloat32(4, 1.25, Endian.little)
      ..setUint8(9, 255);
    final bytes = input.buffer.asUint8List();
    expect(() => readSleepDiary(bytes), throwsFormatException);
    final record = readSleepDiary(
      bytes,
      format: SleepFileFormat.sleepChart,
    ).records.single;
    expect(record.start.utc, DateTime.utc(2000, 1, 1));
    expect(record.end!.utc, DateTime.utc(2000, 1, 1, 6));
    expect(record.details['forced awakening'], true);
    expect(record.details['delayed retirement'], false);
  });

  test('Activity Log does not report elapsed inactivity as observed sleep', () {
    final parsed = readSleepDiary(
      sleepText(
        'maximum_day_length_ms=115200000\n'
        'ActivityStart,ActivityEnd\n'
        '2024-06-03T22:00:00Z,2024-06-03T22:30:00Z\n'
        '2024-06-04T06:00:00Z,2024-06-04T06:30:00Z\n',
      ),
    );
    expect(parsed.format, SleepFileFormat.activityLog);
    expect(
      parsed.records.where((r) => r.kind == SleepRecordKind.asleep),
      isEmpty,
    );
    final gap = parsed.records.singleWhere(
      (r) => r.kind == SleepRecordKind.inactivity,
    );
    expect(gap.start.utc, DateTime.utc(2024, 6, 3, 22, 30));
    expect(gap.end!.utc, DateTime.utc(2024, 6, 4, 6));
  });

  test('Standard JSON preserves awake intervals and timed notes', () {
    final result = readSleepDiary(
      sleepText(
        '{"file_format":"Standard","records":[{"status":"awake","start":1717452000000,'
        '"end":1717455600000,"comments":[{"time":1717452000100,"text":"Read"}],'
        '"start_timezone":"Etc/GMT-2"},{"status":"meal","start":1717452000000}]}',
      ),
    );
    final record = result.records.single;
    expect(record.kind, SleepRecordKind.awake);
    expect(record.start.offsetMinutes, 120);
    expect(record.note, 'Read');
    expect(record.details['comments'], [
      {'time': 1717452000100, 'text': 'Read'},
    ]);
    expect(result.skipped, 1);
  });

  test('table with separate dates and times crosses midnight without moving a dated end', () {
    final result = readSleepDiary(
      sleepText(
        'Date,Start,End,Status,Note\n'
        '2024-06-03,23:10,06:35,asleep,Across midnight\n'
        '2024-06-04,23:10,2024-06-04T06:35:00Z,asleep,Wrong date\n',
      ),
      offsetMinutes: 0,
    );
    expect(result.format, SleepFileFormat.spreadsheetTable);
    expect(result.records.single.end!.utc, DateTime.utc(2024, 6, 4, 6, 35));
    expect(result.skipped, 1);
  });

  test(
    'table clock labels accept named, twelve-prefixed and spaced period forms',
    () {
      final labels = <String, int>{
        '12 noon': 12,
        '12 NOON': 12,
        '12:00 noon': 12,
        '12:00 NOON': 12,
        '12 midday': 12,
        'midday': 12,
        'noon': 12,
        '12 midnight': 0,
        '12 MIDNIGHT': 0,
        '12:00 midnight': 0,
        'midnight': 0,
        '3p m': 15,
        '3 P M': 15,
        '3 pm': 15,
        '3 PM': 15,
        '3:00pm': 15,
        '3:00 P M': 15,
      };
      final rows = [
        'Sleep,Wake',
        for (final label in labels.keys) '2024-06-02T22:00:00Z,"$label"',
      ].join('\n');
      final diary = readSleepDiary(sleepText(rows), offsetMinutes: 0);
      expect(diary.records, hasLength(labels.length));
      for (final (index, entry) in labels.entries.indexed) {
        expect(
          diary.records[index].end!.utc,
          DateTime.utc(2024, 6, 3, entry.value),
          reason: entry.key,
        );
      }
    },
  );

  test('strict twelve-hour labels reject out-of-range hours', () {
    final diary = readSleepDiary(
      sleepText(
        'Sleep,Wake\n'
        '2024-06-02T22:00:00Z,12 noon\n'
        '2024-06-02T22:00:00Z,13 pm\n'
        '2024-06-02T22:00:00Z,0:30 am\n',
      ),
      offsetMinutes: 0,
    );
    expect(diary.records, hasLength(1));
    expect(diary.skipped, 2);
    expect(diary.records.single.end!.utc, DateTime.utc(2024, 6, 3, 12));
  });

  test(
    'Sleepmeter and Sleep as Android reject over 512 interruptions per record',
    () {
      for (final entry in {
        'Sleepmeter': _sleepmeterSource(_holes(513)),
        'Sleep as Android': _androidSource(513),
      }.entries) {
        Object? error;
        try {
          readSleepDiary(sleepText(entry.value));
        } on FormatException catch (caught) {
          error = caught;
        }
        expect(error, isA<SleepImportLimitException>(), reason: entry.key);
        expect(error, isA<FormatException>(), reason: entry.key);
        expect(
          (error! as FormatException).message,
          contains('512'),
          reason: entry.key,
        );
      }
      for (final entry in {
        'Sleepmeter': _sleepmeterSource(_holes(512)),
        'Sleep as Android': _androidSource(512),
      }.entries) {
        final diary = readSleepDiary(sleepText(entry.value));
        expect(diary.records, hasLength(1), reason: entry.key);
        expect(diary.records.single.gaps, hasLength(512), reason: entry.key);
      }
    },
  );

  test('Sleepmeter and Sleep as Android reject over 10,000 interruptions across records', () {
    for (final entry in {
      'Sleepmeter': _sleepmeterSource(_holes(500), records: 21),
      'Sleep as Android': _androidSource(500, records: 21),
    }.entries) {
      Object? error;
      try {
        readSleepDiary(sleepText(entry.value));
      } on FormatException catch (caught) {
        error = caught;
      }
      expect(error, isA<SleepImportLimitException>(), reason: entry.key);
      expect(
        (error! as FormatException).message,
        contains('10,000'),
        reason: entry.key,
      );
    }
  });

  test(
    'invalid calendar dates, malformed CSV and unrelated CSV are rejected',
    () {
      for (final source in [
        'Start,End\n2024-02-31T23:00:00Z,2024-03-03T08:00:00Z',
        'sid,start,stop,rating\n"unterminated',
        'Item,Value\nsynthetic,3',
      ]) {
        expect(() => readSleepDiary(sleepText(source)), throwsFormatException);
      }
    },
  );
}
