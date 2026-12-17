import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:xml/xml.dart';

import '../../domain/instant.dart';

part 'table_formats.dart';
part 'text_formats.dart';
part 'workbook.dart';
part 'zip_reader.dart';

enum SleepFileFormat {
  auto('Detect format'),
  sleepAsAndroid('Sleep as Android'),
  fitbit('Fitbit'),
  pleesTracker('Plees Tracker'),
  sleepmeter('Sleepmeter'),
  sleepChart('SleepChart 1.0 (.tim)'),
  activityLog('Activity Log'),
  spreadsheetTable('Spreadsheet table'),
  spreadsheetGraph('Spreadsheet graph'),
  standard('Sleep Diary Standard');

  const SleepFileFormat(this.label);
  final String label;
}

enum SleepRecordKind { asleep, awake, inBed, recording, activity, inactivity }

typedef SleepImportGap = ({Instant? start, Instant? end, int? minutes});

final class SleepImportRecord {
  const SleepImportRecord({
    required this.kind,
    required this.start,
    this.end,
    this.inBed,
    this.sourceId,
    this.note = '',
    this.gaps = const [],
    this.details = const {},
  });

  final SleepRecordKind kind;
  final Instant start;
  final Instant? end, inBed;
  final String? sourceId;
  final String note;
  final List<SleepImportGap> gaps;
  final Map<String, Object?> details;
}

final class SleepDiaryRead {
  SleepDiaryRead._(_Read read)
    : format = read.format,
      records = List.unmodifiable(read.records),
      warnings = List.unmodifiable([
        ...read.warnings,
        for (final entry in read.problems.entries)
          '${entry.value} skipped: ${entry.key}',
      ]),
      skipped = read.skipped;

  final SleepFileFormat format;
  final List<SleepImportRecord> records;
  final List<String> warnings;
  final int skipped;
}

final class SleepOffsetRequired implements Exception {
  const SleepOffsetRequired();
}

const maxSleepImportBytes = 16 * 1024 * 1024;
const maxSleepImportGapsPerRecord = 512;
const maxSleepImportGaps = 10000;
const _recordLimit = 10000;
const _cellLimit = 250000;
const _maxCellLength = 65536;
const _recordGapLimitMessage =
    'A record has more than $maxSleepImportGapsPerRecord interruptions. Split the source file.';
const _fileGapLimitMessage =
    'This file has more than 10,000 interruptions. Split the source file.';

/// A file-level source limit that must abort the whole read rather than be
/// reported as one skipped malformed row or warning.
final class SleepImportLimitException extends FormatException {
  const SleepImportLimitException(super.message);
}

/// Read files without a database, the current host timezone, or a network. An
/// offset is only applied to otherwise floating source clock dates/times.
SleepDiaryRead readSleepDiary(
  Uint8List bytes, {
  SleepFileFormat format = SleepFileFormat.auto,
  int? offsetMinutes,
}) {
  if (bytes.isEmpty || bytes.length > maxSleepImportBytes) {
    throw const FormatException('Choose a non-empty sleep file up to 16 MiB.');
  }
  if (offsetMinutes != null && offsetMinutes.abs() > 14 * 60) {
    throw const FormatException(
      'UTC offset must be between −14:00 and +14:00.',
    );
  }
  final read = _Read(format, offsetMinutes);
  if (format == SleepFileFormat.sleepChart) {
    _sleepChart(bytes, read);
  } else if (bytes.length >= 4 &&
      ByteData.sublistView(bytes).getUint32(0, Endian.little) == 0x04034b50) {
    _readArchive(_SleepZip(bytes), read);
  } else {
    final text = _text(bytes);
    if (text.startsWith('{') &&
        (format == SleepFileFormat.auto ||
            format == SleepFileFormat.standard)) {
      _standardJson(text, read);
    } else {
      final rows = _csv(text, looseQuotes: text.contains(_sleepmeterHeader));
      _readRows(rows, read);
    }
  }
  if (read.records.isEmpty) {
    final reasons = read.problems.entries
        .map((entry) => '${entry.value} skipped: ${entry.key}')
        .join(' ');
    throw FormatException('No usable sleep or wake records. $reasons'.trim());
  }
  return SleepDiaryRead._(read);
}

final class _Read {
  _Read(this.format, this.offset);

  SleepFileFormat format;
  final int? offset;
  final records = <SleepImportRecord>[];
  final warnings = <String>{};
  final problems = <String, int>{};
  int skipped = 0;
  int _gapCount = 0;

  void recognize(SleepFileFormat expected) {
    if (format != SleepFileFormat.auto && format != expected) {
      throw const FormatException(
        'The file does not match the selected format.',
      );
    }
    format = expected;
  }

  void skip(String reason) {
    skipped++;
    problems.update(reason, (count) => count + 1, ifAbsent: () => 1);
  }

  void row(SleepImportRecord Function() parse) {
    SleepImportRecord record;
    try {
      record = parse();
      if (record.end?.utc.isBefore(record.start.utc) ?? false) {
        throw const FormatException('The recorded end precedes the start.');
      }
    } on SleepImportLimitException {
      // File-level size limits are fatal and never downgraded to a skipped row.
      rethrow;
    } on FormatException catch (error) {
      // Parsers use fixed messages; source data never enters diagnostic text.
      skip(error.message);
      return;
    }
    if (records.length == _recordLimit) {
      throw const FormatException(
        'This file has more than 10,000 records. Split the source file.',
      );
    }
    if (record.gaps.length > maxSleepImportGapsPerRecord) {
      throw const SleepImportLimitException(_recordGapLimitMessage);
    }
    if (_gapCount + record.gaps.length > maxSleepImportGaps) {
      throw const SleepImportLimitException(_fileGapLimitMessage);
    }
    _gapCount += record.gaps.length;
    records.add(record);
  }

  Instant floating(DateTime wall) {
    final minutes = offset;
    if (minutes == null) throw const SleepOffsetRequired();
    warnings.add(
      'Clock times without a zone use the selected fixed UTC offset. Daylight-saving changes are not inferred.',
    );
    return _atWall(wall, minutes);
  }

  Instant epoch(int millis, {String? zone, int? minutes}) {
    final time = _epoch(millis);
    final fixedMinutes = minutes ?? (zone == null ? null : _zoneOffset(zone));
    if (fixedMinutes == null) {
      warnings.add(
        'Some instants have no verified local offset and are shown in UTC.',
      );
    }
    return Instant(utc: time, offsetMinutes: fixedMinutes ?? 0, zoneName: zone);
  }
}

String _text(List<int> bytes) {
  try {
    final text = utf8.decode(bytes);
    if (text.contains('\x00')) throw const FormatException();
    return text.startsWith('\uFEFF') ? text.substring(1) : text;
  } on FormatException {
    throw const FormatException(
      'This is not a supported UTF-8 diary file. For a .tim file select SleepChart 1.0.',
    );
  }
}

DateTime _epoch(int millis) {
  if (millis < -62135596800000 || millis >= 253402300800000) {
    throw const FormatException('Timestamp is outside the supported calendar.');
  }
  return DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);
}

DateTime _wall(
  int year,
  int month,
  int day, [
  int hour = 0,
  int minute = 0,
  int second = 0,
  int micros = 0,
]) {
  final value = DateTime.utc(year, month, day, hour, minute, second, 0, micros);
  if (year < 1 ||
      year > 9999 ||
      value.year != year ||
      value.month != month ||
      value.day != day ||
      value.hour != hour ||
      value.minute != minute ||
      value.second != second) {
    throw const FormatException('Invalid date or clock time.');
  }
  return value;
}

Instant _atWall(DateTime wall, int offset) => Instant(
  utc: wall.subtract(Duration(minutes: offset)),
  offsetMinutes: offset,
);

int? _zoneOffset(String zone) {
  if (const ['Z', 'UTC', 'GMT', 'Etc/UTC', 'Etc/GMT'].contains(zone)) return 0;
  final etc = RegExp(r'^Etc/GMT([+-]\d{1,2})$').firstMatch(zone);
  if (etc != null) {
    final value = -int.parse(etc[1]!) * 60;
    return value.abs() <= 840 ? value : null;
  }
  final match = RegExp(r'^(?:UTC|GMT)?([+-])(\d{2}):?(\d{2})$')
      .firstMatch(zone);
  if (match == null) return null;
  final hours = int.parse(match[2]!);
  final minutes = int.parse(match[3]!);
  final value = hours * 60 + minutes;
  if (minutes >= 60 || value > 840) return null;
  return match[1] == '-' ? -value : value;
}

int _integer(String cell) =>
    int.tryParse(cell.trim(), radix: 10) ??
    (throw const FormatException('Expected an integer.'));

double _number(String cell) {
  final value = double.tryParse(cell.trim());
  if (value == null || !value.isFinite) {
    throw const FormatException('Expected a finite number.');
  }
  return value;
}

String _key(String value) => value.trim().toLowerCase();

List<List<String>> _csv(String text, {bool looseQuotes = false}) {
  final rows = <List<String>>[];
  var row = <String>[];
  final value = StringBuffer();
  var quoted = false, closed = false, cells = 0;

  void finishCell() {
    if (++cells > _cellLimit) {
      throw const FormatException(
        'This table is too large. Split the source file.',
      );
    }
    row.add(value.toString());
    value.clear();
    closed = false;
  }

  void finishRow() {
    finishCell();
    if (!row.every((field) => field.trim().isEmpty)) rows.add(row);
    row = <String>[];
  }

  for (var i = 0; i < text.length; i++) {
    final char = text[i];
    if (quoted) {
      if (char != '"') {
        value.write(char);
      } else {
        final next = i + 1 == text.length ? '\n' : text[i + 1];
        if (next == '"') {
          value.write('"');
          i++;
        } else if (looseQuotes && next != ',' && next != '\r' && next != '\n') {
          value.write('"');
        } else {
          quoted = false;
          closed = true;
        }
      }
    } else if (char == ',') {
      finishCell();
    } else if (char == '\r' || char == '\n') {
      if (char == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      finishRow();
    } else if (char == '"' && value.isEmpty && !closed) {
      quoted = true;
    } else if (closed || char == '"') {
      throw const FormatException('Malformed quoted CSV field.');
    } else {
      value.write(char);
    }
    if (value.length > _maxCellLength) {
      throw const FormatException('A diary field exceeds 65,536 characters.');
    }
  }
  if (quoted) {
    throw const FormatException('An open CSV quote has no closing quote.');
  }
  if (row.isNotEmpty || value.isNotEmpty || closed) finishRow();
  return rows;
}

void _readArchive(_SleepZip zip, _Read read) {
  if (zip.has('xl/workbook.xml')) {
    _workbook(zip, read);
    return;
  }
  if (zip.has('sleep-export.csv')) {
    read.recognize(SleepFileFormat.sleepAsAndroid);
    if (zip.entryCount > 1) {
      read.warnings.add(
        'Only sleep-export.csv is read. Alarms, preferences and other archive files are skipped.',
      );
    }
    _android(_csv(_text(zip.read('sleep-export.csv'))), read);
    return;
  }
  throw const FormatException(
    'This archive does not contain a supported sleep diary.',
  );
}
