import 'dart:typed_data';

import 'package:circalog/data/sleep_import/reader.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/sleep_import_files.dart';

String label(String cell, String text, {int? style}) =>
    '<c r="$cell" t="inlineStr"${style == null ? '' : ' s="$style"'}><is><t>$text</t></is></c>';
String number(String cell, num value, {required int style}) =>
    '<c r="$cell" s="$style"><v>$value</v></c>';
String fill(String cell, int style) => '<c r="$cell" s="$style"/>';
String row(int index, List<String> cells) =>
    '<row r="$index">${cells.join()}</row>';

String headings(List<String> labels) => row(1, [
  for (final (i, text) in labels.indexed)
    label('${String.fromCharCode(65 + i)}1', text),
]);

Map<String, String> workbook(
  String rows, {
  bool date1904 = false,
  String? worksheet,
}) => {
  '[Content_Types].xml': '<Types/>',
  'xl/workbook.xml':
      '<workbook xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
      '<workbookPr date1904="${date1904 ? 1 : 0}"/><sheets><sheet name="Diary" sheetId="1" r:id="rId3"/></sheets></workbook>',
  'xl/_rels/workbook.xml.rels': '<Relationships><Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/diary.xml"/></Relationships>',
  'xl/styles.xml':
      '<styleSheet><numFmts><numFmt numFmtId="164" formatCode="[h]:mm"/></numFmts>'
      '<cellXfs><xf numFmtId="0" fillId="0"/><xf numFmtId="14" fillId="0"/>'
      '<xf numFmtId="20" fillId="0"/><xf numFmtId="0" fillId="2"/>'
      '<xf numFmtId="0" fillId="3"/><xf numFmtId="0" fillId="4"/>'
      '<xf numFmtId="164" fillId="0"/></cellXfs></styleSheet>',
  'xl/worksheets/diary.xml':
      worksheet ?? '<worksheet><sheetData>$rows</sheetData></worksheet>',
};

void main() {
  test('recording workbook separates clock-formatted bins, movement and padded noise', () {
    final columns = [...androidSleepHeader.split(',')..insert(8, 'Tags')];
    final header = headings(columns).replaceFirst(
      '</row>',
      '${number('Q1', 0.125, style: 6)}${label('R1', 'Event')}</row>',
    );
    final bytes = sleepZip(
      workbook(
        header +
            row(2, [
              label('A2', '1729985400000'),
              label('B2', 'Etc/GMT-2'),
              label('C2', '2024-10-26T23:30:00'),
              label('D2', '2024-10-27T02:30:00'),
              label('E2', '2024-10-27T06:00:00'),
              number('F2', 3, style: 0),
              number('G2', 4, style: 0),
              label('H2', 'Synthetic'),
              label('I2', '#tag'),
              number('Q2', 0.2, style: 0),
              label('R2', 'REM_START-1729992600000'),
            ]) +
            row(3, [number('N3', 0.4, style: 0)]),
      ),
    );
    final diary = readSleepDiary(bytes);
    expect(diary.format, SleepFileFormat.sleepAsAndroid);
    expect(diary.records.single.details['samples'], [
      {'clock': '3:00', 'movement': '0.2', 'noise': '0.4'},
    ]);
    expect(diary.records.single.details['tags'], ['tag']);
  });

  test(
    'Standard workbook duration is elapsed time, not an Excel calendar date',
    () {
      final bytes = sleepZip(
        workbook(
          headings([
                'status',
                'start',
                'end',
                'start_timezone',
                'end_timezone',
                'duration',
                'comments',
              ]) +
              row(2, [
                label('A2', 'asleep'),
                label('B2', '2024-06-03T22:00:00'),
                label('C2', '2024-06-05T05:00:00'),
                label('D2', 'UTC'),
                label('E2', 'UTC'),
                number('F2', 1.25, style: 6),
                label('G2', 'TIME=1717452000000 Synthetic'),
              ]),
        ),
      );
      final diary = readSleepDiary(bytes);
      expect(diary.format, SleepFileFormat.standard);
      expect(diary.records.single.gaps.single.minutes, 60);
      expect(diary.records.single.note, 'Synthetic');
    },
  );

  test('tracker workbook times are absolute source epochs', () {
    final bytes = sleepZip(
      workbook(
        headings(['sid', 'start', 'stop', 'rating']) +
            row(2, [
              number('A2', 7, style: 0),
              label('B2', '2024-06-03T22:00:00'),
              label('C2', '2024-06-04T06:00:00'),
              number('D2', 4, style: 0),
            ]),
      ),
    );
    final diary = readSleepDiary(bytes);
    expect(diary.format, SleepFileFormat.pleesTracker);
    expect(diary.records.single.start.utc, DateTime.utc(2024, 6, 3, 22));
    expect(diary.records.single.details['rating'], {'value': 4, 'maximum': 5});
  });

  test(
    'activity workbook records timestamp pairs without claiming observed sleep',
    () {
      final bytes = sleepZip(
        workbook(
          headings(['ActivityStart', 'ActivityEnd']) +
              row(2, [
                label('A2', '2024-06-04T06:00:00'),
                label('B2', '2024-06-04T06:30:00'),
              ]),
        ),
      );
      final diary = readSleepDiary(bytes);
      expect(diary.format, SleepFileFormat.activityLog);
      expect(diary.records.single.kind, SleepRecordKind.activity);
      expect(diary.records.single.start.utc, DateTime.utc(2024, 6, 4, 6));
    },
  );

  test(
    'Sleepmeter workbook uses numeric endpoint offsets from the upstream sheet',
    () {
      final headers = [
        'start',
        'start_offset',
        'end',
        'end_offset',
        'duration',
        'sleep',
        'sleep_offset',
        'holes',
        'type',
        'dreams',
        'aids',
        'hindrances',
        'tags',
        'quality',
        'notes',
      ];
      final bytes = sleepZip(
        workbook(
          row(1, [
                for (final (i, header) in headers.indexed)
                  label('${String.fromCharCode(65 + i)}1', header),
              ]) +
              row(2, [
                label('A2', '2024-10-26T22:45:00'),
                number('B2', 120, style: 0),
                label('C2', '2024-10-27T02:00:00'),
                number('D2', 60, style: 0),
                label('F2', '2024-10-26T23:00:00'),
                number('G2', 120, style: 0),
                label('H2', '30-40'),
                label('I2', 'NIGHT_SLEEP'),
                label('M2', 'SCHOOL_NIGHT'),
                number('N2', 8, style: 0),
                label('O2', 'Synthetic'),
              ]),
        ),
      );
      final diary = readSleepDiary(bytes);
      expect(diary.format, SleepFileFormat.sleepmeter);
      expect(diary.records.single.inBed!.offsetMinutes, 120);
      expect(diary.records.single.end!.offsetMinutes, 60);
      expect(
        diary.records.single.gaps.single.start!.utc,
        DateTime.utc(2024, 10, 26, 23, 30),
      );
      expect(diary.records.single.note, 'Synthetic');
    },
  );

  test('Fitbit workbook date cells and blank optional cells remain usable', () {
    const labels = [
      'Start Time',
      'End Time',
      'Minutes Asleep',
      'Minutes Awake',
      'Number of Awakenings',
      'Time in Bed',
      'Minutes REM Sleep',
      'Minutes Light Sleep',
      'Minutes Deep Sleep',
    ];
    final bytes = sleepZip(
      workbook(
        row(1, [
              for (final (i, text) in labels.indexed)
                label('${String.fromCharCode(65 + i)}1', text),
            ]) +
            row(2, [
              number('A2', 2, style: 1),
              number('B2', 2.25, style: 1),
              number('C2', 350, style: 0),
              number('D2', 10, style: 0),
            ]),
      ),
    );
    final diary = readSleepDiary(bytes, offsetMinutes: 60);
    expect(diary.format, SleepFileFormat.fitbit);
    expect(diary.records.single.start.utc, DateTime.utc(1900, 1, 1, 23));
    expect(diary.records.single.gaps.single.minutes, 10);
    expect(diary.records.single.details['Minutes Deep Sleep'], isNull);
  });

  test('workbook table honors the 1904 date system and keeps comments', () {
    final bytes = sleepZip(
      workbook(
        row(1, [
              label('A1', 'Start'),
              label('B1', 'End'),
              label('C1', 'Notes'),
            ]) +
            row(2, [
              number('A2', 1.25, style: 1),
              number('B2', 1.5, style: 1),
              label('C2', 'synthetic &amp; portable'),
            ]),
        date1904: true,
      ),
    );
    final diary = readSleepDiary(
      bytes,
      format: SleepFileFormat.spreadsheetTable,
      offsetMinutes: 60,
    );
    expect(diary.format, SleepFileFormat.spreadsheetTable);
    expect(diary.records.single.start.utc, DateTime.utc(1904, 1, 2, 5));
    expect(diary.records.single.end!.utc, DateTime.utc(1904, 1, 2, 11));
    expect(diary.records.single.note, 'synthetic & portable');
  });

  test('graph honors explicitly keyed styles and skips unknown styles', () {
    final bytes = sleepZip(
      workbook(
        row(1, [
              label('B1', '00:00'),
              label('C1', '01:00'),
              label('D1', '02:00'),
              label('E1', '03:00'),
            ]) +
            row(2, [
              label('A2', '2024-06-03'),
              fill('B2', 3),
              fill('C2', 3),
              fill('D2', 4),
              fill('E2', 5),
            ]) +
            row(5, [fill('A5', 3), label('B5', 'Asleep')]) +
            row(6, [fill('A6', 4), label('B6', 'Awake')]),
      ),
    );
    final diary = readSleepDiary(bytes, offsetMinutes: -240);
    expect(diary.format, SleepFileFormat.spreadsheetGraph);
    expect(diary.records.map((r) => r.kind), [
      SleepRecordKind.asleep,
      SleepRecordKind.awake,
    ]);
    expect(diary.records.first.start.utc, DateTime.utc(2024, 6, 3, 4));
    expect(diary.records.first.end!.utc, DateTime.utc(2024, 6, 3, 6));
    expect(diary.records.last.end!.utc, DateTime.utc(2024, 6, 3, 7));
    expect(diary.skipped, 1);
  });

  test('transposed graph never infers a missing historical day', () {
    final bytes = sleepZip(
      workbook(
        row(1, [label('B1', '2024-06-03'), label('C1', '2024-06-05')]) +
            row(2, [number('A2', 0, style: 2), fill('B2', 3), fill('C2', 3)]) +
            row(3, [
              number('A3', 0.5, style: 2),
              fill('B3', 3),
              fill('C3', 3),
            ]) +
            row(6, [label('A6', 'Asleep', style: 3)]),
      ),
    );
    final diary = readSleepDiary(
      bytes,
      format: SleepFileFormat.spreadsheetGraph,
      offsetMinutes: 0,
    );
    expect(diary.records.map((r) => r.start.utc), [
      DateTime.utc(2024, 6, 3),
      DateTime.utc(2024, 6, 5),
    ]);
    expect(diary.records.map((r) => r.end!.utc), [
      DateTime.utc(2024, 6, 4),
      DateTime.utc(2024, 6, 6),
    ]);
  });

  test('graph reads a full day of upstream clock headers through the next midnight', () {
    final labels = [
      'midnight',
      for (var hour = 1; hour <= 11; hour++) '${hour}am',
      '12 noon',
      '1pm',
      '2pm',
      '3p m',
      for (var hour = 4; hour <= 11; hour++) '${hour}pm',
    ];
    expect(labels, hasLength(24));
    int styleAt(int hour) {
      if (hour <= 5) return 3; // asleep
      if (hour == 6) return 4; // awake
      if (hour <= 11) return 3;
      if (hour == 12) return 4;
      if (hour <= 14) return 3;
      if (hour == 15) return 4;
      if (hour <= 18) return 3;
      if (hour <= 21) return 4;
      if (hour == 22) return 3;
      return 4;
    }

    final bytes = sleepZip(
      workbook(
        row(1, [
              label('A1', 'Synthetic sleep diary'),
              for (final (index, text) in labels.indexed)
                label('${String.fromCharCode(66 + index)}1', text),
            ]) +
            row(2, [
              label('A2', '2024-06-03'),
              for (var hour = 0; hour < 24; hour++)
                fill('${String.fromCharCode(66 + hour)}2', styleAt(hour)),
            ]) +
            row(5, [fill('A5', 3), label('B5', 'Asleep')]) +
            row(6, [fill('A6', 4), label('B6', 'Awake')]),
      ),
    );
    final diary = readSleepDiary(bytes, offsetMinutes: 0);
    expect(diary.records, hasLength(10));
    expect(
      diary.records.map(
        (record) =>
            (record.kind, record.start.local.hour, record.end!.local.hour),
      ),
      [
        (SleepRecordKind.asleep, 0, 6),
        (SleepRecordKind.awake, 6, 7),
        (SleepRecordKind.asleep, 7, 12),
        (SleepRecordKind.awake, 12, 13),
        (SleepRecordKind.asleep, 13, 15),
        (SleepRecordKind.awake, 15, 16),
        (SleepRecordKind.asleep, 16, 19),
        (SleepRecordKind.awake, 19, 22),
        (SleepRecordKind.asleep, 22, 23),
        (SleepRecordKind.awake, 23, 0),
      ],
    );
    expect(diary.records.last.end!.utc, DateTime.utc(2024, 6, 4));
    expect(
      diary.records.map((record) => record.start.local),
      everyElement(isA<DateTime>()),
    );
  });

  test(
    'graph headers accept case, spacing and twelve-prefixed clock labels',
    () {
      final bytes = sleepZip(
        workbook(
          row(1, [
                label('B1', ' 12   MIDNIGHT '),
                label('C1', '12:00 NOON'),
                label('D1', '3 P M'),
              ]) +
              row(2, [
                label('A2', '2024-06-03'),
                fill('B2', 3),
                fill('C2', 4),
                fill('D2', 3),
              ]) +
              row(5, [fill('A5', 3), label('B5', 'Asleep')]) +
              row(6, [fill('A6', 4), label('B6', 'Awake')]),
        ),
      );
      final diary = readSleepDiary(bytes, offsetMinutes: 0);
      expect(
        diary.records.map(
          (record) =>
              (record.kind, record.start.local.hour, record.end!.local.hour),
        ),
        [(SleepRecordKind.asleep, 0, 12), (SleepRecordKind.awake, 12, 15)],
      );
    },
  );

  test('graph accepts upstream-style shaded headers in both orientations', () {
    // Upstream exports shade header cells with a nonzero fill.
    final direct = sleepZip(
      workbook(
        row(1, [
              for (final (index, text) in [
                'midnight',
                '6am',
                '12 noon',
                '6pm',
              ].indexed)
                label('${String.fromCharCode(66 + index)}1', text, style: 3),
            ]) +
            row(2, [
              label('A2', '2024-06-03', style: 3),
              fill('B2', 3),
              fill('C2', 3),
              fill('D2', 4),
              fill('E2', 4),
            ]) +
            row(5, [fill('A5', 3), label('B5', 'Asleep')]) +
            row(6, [fill('A6', 4), label('B6', 'Awake')]),
      ),
    );
    final directDiary = readSleepDiary(direct, offsetMinutes: 0);
    expect(directDiary.format, SleepFileFormat.spreadsheetGraph);
    expect(
      directDiary.records.map(
        (record) =>
            (record.kind, record.start.local.hour, record.end!.local.hour),
      ),
      [(SleepRecordKind.asleep, 0, 12), (SleepRecordKind.awake, 12, 0)],
    );
    expect(directDiary.records.last.end!.utc, DateTime.utc(2024, 6, 4));

    final transposed = sleepZip(
      workbook(
        row(1, [
              label('B1', '2024-06-03', style: 3),
              label('C1', '2024-06-05', style: 3),
            ]) +
            row(2, [
              label('A2', '00:00', style: 3),
              fill('B2', 3),
              fill('C2', 3),
            ]) +
            row(3, [
              label('A3', '12:00', style: 3),
              fill('B3', 3),
              fill('C3', 3),
            ]) +
            row(6, [label('A6', 'Asleep', style: 3)]),
      ),
    );
    final transposedDiary = readSleepDiary(transposed, offsetMinutes: 0);
    expect(transposedDiary.format, SleepFileFormat.spreadsheetGraph);
    expect(
      transposedDiary.records.map((record) => record.kind),
      everyElement(SleepRecordKind.asleep),
    );
    expect(transposedDiary.records.map((record) => record.start.utc), [
      DateTime.utc(2024, 6, 3),
      DateTime.utc(2024, 6, 5),
    ]);
    expect(transposedDiary.records.map((record) => record.end!.utc), [
      DateTime.utc(2024, 6, 4),
      DateTime.utc(2024, 6, 6),
    ]);
  });

  test('graph rejects malformed shaded headers in both orientations', () {
    Object? capture(Uint8List bytes) {
      try {
        readSleepDiary(bytes, offsetMinutes: 0);
      } on FormatException catch (caught) {
        return caught;
      }
      return null;
    }

    final direct = sleepZip(
      workbook(
        row(1, [
              label('B1', 'midnight'),
              label('C1', '1am'),
              label('D1', 'not a clock', style: 3),
            ]) +
            row(2, [
              label('A2', '2024-06-03'),
              fill('B2', 3),
              fill('C2', 3),
              fill('D2', 3),
            ]) +
            row(5, [fill('A5', 3), label('B5', 'Asleep')]) +
            row(6, [fill('A6', 4), label('B6', 'Awake')]),
      ),
    );
    final directError = capture(direct);
    expect(directError, isA<FormatException>());
    expect(
      (directError! as FormatException).message.toString(),
      isNot(contains('not a clock')),
    );

    final transposed = sleepZip(
      workbook(
        row(1, [
              label('B1', '2024-06-03'),
              label('C1', '2024-06-04'),
              label('D1', 'not a date', style: 3),
            ]) +
            row(2, [
              label('A2', '00:00'),
              fill('B2', 3),
              fill('C2', 3),
              fill('D2', 3),
            ]) +
            row(3, [
              label('A3', '12:00'),
              fill('B3', 3),
              fill('C3', 3),
              fill('D3', 3),
            ]) +
            row(6, [label('A6', 'Asleep', style: 3)]),
      ),
    );
    final transposedError = capture(transposed);
    expect(transposedError, isA<FormatException>());
    expect(
      (transposedError! as FormatException).message.toString(),
      isNot(contains('not a date')),
    );
  });

  test('graph rejects malformed, gapped or decreasing headers without source text', () {
    final messages = <String>{};
    for (final headers in [
      // Malformed after valid labels used to stop the axis and drop later bands.
      label('B1', 'midnight') +
          label('C1', '1am') +
          label('D1', 'not a clock') +
          label('E1', '3am'),
      // Only A1 is a corner; a malformed leading header is not skipped.
      label('B1', 'not a clock') +
          label('C1', '1am') +
          label('D1', '2am') +
          label('E1', '3am'),
      // A gap in the header is rejected rather than ending the axis.
      label('B1', 'midnight') + label('C1', '1am') + label('E1', '3am'),
      // Clock labels must increase.
      label('B1', 'midnight') + label('C1', '1am') + label('D1', '12 am'),
      // Strict 12-hour validation rejects hours outside 1..12.
      label('B1', '12 midnight') + label('C1', '13 pm') + label('D1', '2 am'),
      // The upstream sample's context-dependent "11-midnight" alias stays refused.
      label('B1', 'midnight') +
          label('C1', '10pm') +
          label('D1', '11-midnight'),
    ]) {
      final bytes = sleepZip(
        workbook(
          '<row r="1">$headers</row>'
          '${row(2, [label('A2', '2024-06-03'), fill('B2', 3), fill('C2', 4), fill('D2', 3), fill('E2', 4)])}'
          '${row(5, [fill('A5', 3), label('B5', 'Asleep')])}'
          '${row(6, [fill('A6', 4), label('B6', 'Awake')])}',
        ),
      );
      Object? error;
      try {
        readSleepDiary(bytes, offsetMinutes: 0);
      } on FormatException catch (caught) {
        error = caught;
      }
      expect(error, isA<FormatException>());
      final message = (error! as FormatException).message.toString();
      expect(message, isNot(contains('not a clock')));
      expect(message, isNot(contains('13 pm')));
      expect(message, isNot(contains('11-midnight')));
      messages.add(message);
    }
    expect(messages, hasLength(1));

    // Date headers follow the same contiguity and ordering rules.
    final dateFixtures = [
      row(1, [
            label('B1', '00:00'),
            label('C1', '01:00'),
            label('D1', '02:00'),
          ]) +
          row(2, [
            label('A2', '2024-06-03'),
            fill('B2', 3),
            fill('C2', 3),
            fill('D2', 3),
          ]) +
          row(4, [
            label('A4', '2024-06-05'),
            fill('B4', 3),
            fill('C4', 3),
            fill('D4', 3),
          ]) +
          row(6, [fill('A6', 3), label('B6', 'Asleep')]),
      row(1, [
            label('B1', '00:00'),
            label('C1', '01:00'),
            label('D1', '02:00'),
          ]) +
          row(2, [
            label('A2', '2024-06-03'),
            fill('B2', 3),
            fill('C2', 3),
            fill('D2', 3),
          ]) +
          row(3, [
            label('A3', '2024-06-01'),
            fill('B3', 3),
            fill('C3', 3),
            fill('D3', 3),
          ]) +
          row(6, [fill('A6', 3), label('B6', 'Asleep')]),
    ];
    for (final rows in dateFixtures) {
      expect(
        () => readSleepDiary(sleepZip(workbook(rows)), offsetMinutes: 0),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message.toString(),
            'message',
            messages.single,
          ),
        ),
      );
    }
  });

  test(
    'workbook does not follow external XML or evaluate formula-only cells',
    () {
      final unsafe = sleepZip(
        workbook(
          '',
          worksheet: '<!DOCTYPE worksheet SYSTEM "https://example.invalid/synthetic"><worksheet/>',
        ),
      );
      expect(
        () => readSleepDiary(unsafe, offsetMinutes: 0),
        throwsFormatException,
      );
      final formula = sleepZip(
        workbook(
          row(1, [label('A1', 'Start'), label('B1', 'End')]) +
              row(2, [
                label('A2', '2024-06-03T22:00:00Z'),
                '<c r="B2"><f>NOW()</f></c>',
              ]),
        ),
      );
      expect(
        () => readSleepDiary(formula, offsetMinutes: 0),
        throwsFormatException,
      );
    },
  );
}
