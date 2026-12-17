part of 'reader.dart';

typedef _Cell = ({String text, int fill, bool formula});
typedef _Position = (int, int);
typedef _Axis = List<({int index, DateTime time})>;

const _graphAxisError =
    'A diary graph needs contiguous, increasing explicit dates on one axis and at least two increasing clock times on the other.';
const _emptyCell = (text: '', fill: 0, formula: false);
final _cellAddress = RegExp(r'^([A-Z]{1,3})([1-9]\d{0,6})$');

void _workbook(_SleepZip zip, _Read read) {
  final book = _xml(zip, 'xl/workbook.xml');
  final relationships = _xml(zip, 'xl/_rels/workbook.xml.rels');
  final links = {
    for (final relation in relationships.named('Relationship'))
      if (relation.getAttribute('TargetMode') != 'External' &&
          (relation.getAttribute('Type') ?? '').endsWith('/worksheet'))
        relation.getAttribute('Id'): relation.getAttribute('Target'),
  };
  final sheets = <(String, String)>[];
  for (final sheet in book.named('sheet')) {
    final id = sheet.attributes
        .where((a) => a.name.local == 'id')
        .firstOrNull
        ?.value;
    final location = links[id];
    if (location == null) continue;
    final path = location.startsWith('/xl/')
        ? location.substring(1)
        : 'xl/$location';
    if (!RegExp(r'^xl/worksheets/[a-zA-Z0-9._/-]+\.xml$').hasMatch(path) ||
        path.split('/').contains('..')) {
      throw const FormatException(
        'The workbook contains an unsupported worksheet path.',
      );
    }
    sheets.add((sheet.getAttribute('name') ?? '', path));
  }
  if (sheets.isEmpty) {
    throw const FormatException(
      'The workbook has no readable local worksheet.',
    );
  }
  final date1904 = const {
    '1',
    'true',
  }.contains(book.named('workbookPr').firstOrNull?.getAttribute('date1904'));
  final shared = zip.has('xl/sharedStrings.xml')
      ? _xml(zip, 'xl/sharedStrings.xml').named('si').map(_richText).toList()
      : const <String>[];
  final styles = _WorkbookStyles(zip);
  Map<_Position, _Cell> readSheet(String path) {
    final sheet = _xml(zip, path);
    final cells = <_Position, _Cell>{};
    for (final xml in sheet.named('c')) {
      final address = _cellAddress.firstMatch(xml.getAttribute('r') ?? '');
      if (address == null) {
        throw const FormatException('Invalid workbook cell reference.');
      }
      final row = int.parse(address[2]!);
      var column = 0;
      for (final letter in address[1]!.codeUnits) {
        column = column * 26 + letter - 64;
      }
      if (row > 1048576 || column > 16384 || cells.length >= _cellLimit) {
        throw const FormatException(
          'There are too many workbook cells to import.',
        );
      }
      final raw = xml.named('v').firstOrNull?.innerText ?? '';
      final style = int.tryParse(xml.getAttribute('s') ?? '') ?? 0;
      final isFormula = xml.named('f').isNotEmpty;
      final value = switch (xml.getAttribute('t')) {
        'inlineStr' => _richText(xml),
        's' =>
          shared.elementAtOrNull(int.tryParse(raw) ?? shared.length) ??
              (throw const FormatException(
                'An invalid shared string is referenced.',
              )),
        'e' => '',
        'str' || 'b' || 'd' => raw,
        _ => styles.represent(raw, style, date1904),
      };
      if (value.length > _maxCellLength) {
        throw const FormatException('A workbook cell is too long.');
      }
      if (cells.containsKey((row, column))) {
        throw const FormatException('Duplicate workbook cell reference.');
      }
      cells[(row, column)] = (
        text: value,
        fill: styles.fill(style),
        formula: isFormula,
      );
    }
    return cells;
  }

  final selected = read.format == SleepFileFormat.spreadsheetGraph
      ? sheets.first
      : sheets.where((sheet) => sheet.$1 == 'Records').firstOrNull ??
            sheets.first;
  final body = readSheet(selected.$2);
  if (body.isEmpty) {
    throw const FormatException('The diary worksheet is empty.');
  }
  final first = body.entries.where((entry) => entry.key.$1 == 1).toList()
    ..sort((a, b) => a.key.$2.compareTo(b.key.$2));
  final header = first.map((entry) => _key(entry.value.text)).toList();
  final tabular = header.any(
    (text) => const {
      'start',
      'start time',
      'sleep start',
      'sleep',
      'begin',
      'beginning',
      'start date',
      'sleep onset',
      'id',
      'wake',
      'activitystart',
      'activity started',
      'sid',
      'status',
    }.contains(text),
  );
  if (read.format == SleepFileFormat.spreadsheetGraph ||
      (read.format == SleepFileFormat.auto && !tabular)) {
    read.recognize(SleepFileFormat.spreadsheetGraph);
    if (sheets.length > 1) {
      read.warnings.add('Only the first worksheet of a graph is read.');
    }
    _graph(body, read);
    return;
  }

  final rows = _sheetRows(body, read);
  final used = <String>{selected.$1};
  List<List<String>> secondary(String name) {
    final sheet = sheets.where((sheet) => sheet.$1 == name).firstOrNull;
    if (sheet == null) return const [];
    used.add(name);
    return _sheetRows(readSheet(sheet.$2), read);
  }

  if (header.contains('start_offset') &&
      header.contains('sleep_offset') &&
      header.contains('end_offset')) {
    read.recognize(SleepFileFormat.sleepmeter);
    _sleepmeter([
      ...secondary('Custom Aids'),
      ...secondary('Custom Hindrances'),
      ...secondary('Custom Tags'),
      _sleepmeterHeader.split(','),
      for (final row in rows.skip(1)) _sleepmeterWorkbookRow(rows.first, row),
    ], read);
  } else if (header.contains('start_timezone') &&
      header.contains('end_timezone')) {
    read.recognize(SleepFileFormat.standard);
    _standardWorkbook(rows, read);
  } else if (header.join(',') == 'sid,start,stop,rating') {
    read.recognize(SleepFileFormat.pleesTracker);
    _plees([
      rows.first,
      for (final row in rows.skip(1))
        if (row.length == 4)
          [
            row[0],
            _workbookEpoch(row[1])?.toString() ?? row[1],
            _workbookEpoch(row[2])?.toString() ?? row[2],
            row[3],
          ]
        else
          row,
    ], read);
  } else if (_activityHeaders.contains(header.join(','))) {
    read.recognize(SleepFileFormat.activityLog);
    _activity([
      ...secondary('Settings'),
      rows.first,
      for (final row in rows.skip(1))
        [for (final field in row) _workbookEpoch(field)?.toString() ?? field],
    ], read);
  } else if (_androidHeader(rows.first)) {
    read.recognize(SleepFileFormat.sleepAsAndroid);
    read.warnings.add(
      'The workbook’s recording dates do not carry the original wall times. Named zones are retained; only fixed offsets can be verified.',
    );
    _android(rows, read);
  } else {
    _readRows(rows, read);
  }
  if (used.length < sheets.length) {
    read.warnings.add(
      'Non-diary worksheets and unused workbook settings were skipped.',
    );
  }
}

extension on XmlNode {
  Iterable<XmlElement> named(String name) =>
      descendantElements.where((element) => element.name.local == name);
}

XmlDocument _xml(_SleepZip zip, String path) {
  final bytes = zip.read(path);
  if (bytes.length > 10 * 1024 * 1024) {
    throw const FormatException('A workbook XML member is too large.');
  }
  final text = _text(bytes);
  if (text.contains('<!DOCTYPE') || text.contains('<!ENTITY')) {
    throw const FormatException(
      'Workbook XML declarations may not define external entities.',
    );
  }
  try {
    return XmlDocument.parse(text);
  } on XmlException {
    throw const FormatException('Malformed workbook XML.');
  }
}

String _richText(XmlElement cell) =>
    cell.named('t').map((part) => part.innerText).join();

final class _WorkbookStyles {
  _WorkbookStyles(_SleepZip zip) {
    if (!zip.has('xl/styles.xml')) return;
    final xml = _xml(zip, 'xl/styles.xml');
    final formats = {
      for (final element in xml.named('numFmt'))
        int.tryParse(element.getAttribute('numFmtId') ?? ''):
            element.getAttribute('formatCode') ?? '',
    };
    final cells = xml.named('cellXfs').firstOrNull;
    if (cells == null) return;
    for (final cell in cells.childElements) {
      final format = int.tryParse(cell.getAttribute('numFmtId') ?? '') ?? 0;
      final rawCode = (formats[format] ?? '').toLowerCase();
      final duration =
          format == 46 || RegExp(r'\[(h+|m+|s+)\]').hasMatch(rawCode);
      final code = rawCode.replaceAll(RegExp(r'"[^"]*"|\\.|\[[^\]]+\]'), '');
      _styles.add((
        fill: int.tryParse(cell.getAttribute('fillId') ?? '') ?? 0,
        duration: duration,
        clock:
            format >= 14 && format <= 22 ||
            const {45, 46, 47}.contains(format) ||
            RegExp(r'yy|dd|hh|mm').hasMatch(code),
      ));
    }
  }

  final _styles = <({int fill, bool clock, bool duration})>[];
  int fill(int id) => id >= 0 ? _styles.elementAtOrNull(id)?.fill ?? 0 : 0;

  String represent(String raw, int id, bool date1904) {
    final value = double.tryParse(raw);
    if (id < 0 ||
        value == null ||
        !value.isFinite ||
        value < 0 ||
        value > 2957000) {
      return raw;
    }
    final style = _styles.elementAtOrNull(id);
    if (style == null || (!style.clock && !style.duration)) return raw;
    final millis = (value * Duration.millisecondsPerDay).round();
    if (style.duration) {
      final seconds = (millis / 1000).round();
      final minute = (seconds ~/ 60 % 60).toString().padLeft(2, '0');
      final second = (seconds % 60).toString().padLeft(2, '0');
      final clock = '${seconds ~/ 3600}:$minute';
      return seconds % 60 == 0 ? clock : '$clock:$second';
    }
    if (value < 1) {
      return DateTime.fromMillisecondsSinceEpoch(
        millis,
        isUtc: true,
      ).toIso8601String().substring(11, 19);
    }
    if (!date1904 && value >= 60 && value < 61) return '';
    final base = date1904
        ? DateTime.utc(1904)
        : value < 60
        ? DateTime.utc(1899, 12, 31)
        : DateTime.utc(1899, 12, 30);
    return base
        .add(Duration(milliseconds: millis))
        .toIso8601String()
        .replaceFirst('Z', '');
  }
}

List<List<String>> _sheetRows(Map<_Position, _Cell> cells, _Read read) {
  final grouped = <int, Map<int, String>>{};
  for (final entry in cells.entries) {
    final (row, column) = entry.key;
    if (entry.value.formula) {
      throw const FormatException(
        'The diary worksheet contains formulas. Save its values as a plain table before importing.',
      );
    }
    if (entry.value.text.isNotEmpty) {
      (grouped[row] ??= {})[column] = entry.value.text;
    }
  }
  var total = 0;
  final rows = <List<String>>[];
  for (final n in grouped.keys.toList()..sort()) {
    final values = grouped[n]!;
    final width = values.keys.reduce((a, b) => a > b ? a : b);
    total += width;
    if (total > _cellLimit || width > 4096) {
      throw const FormatException(
        'The workbook table has too many columns or cells.',
      );
    }
    rows.add(List.generate(width, (i) => values[i + 1] ?? ''));
  }
  if (rows.isEmpty) {
    throw const FormatException('No readable rows in the diary worksheet.');
  }
  return rows;
}

int? _workbookEpoch(String value) {
  final match = _isoClock.firstMatch(value);
  if (match == null) return null;
  try {
    final wall = _isoWall(match);
    final rawOffset = match[8];
    final offset = rawOffset == null ? 0 : _zoneOffset(rawOffset.toUpperCase());
    if (offset == null) return null;
    return _atWall(wall, offset).utc.millisecondsSinceEpoch;
  } on FormatException {
    return null;
  }
}

List<String> _sleepmeterWorkbookRow(List<String> labels, List<String> values) {
  final fields = <String, String>{
    for (final (index, label) in labels.indexed)
      _key(label): values.elementAtOrNull(index) ?? '',
  };
  String local(String field) {
    final epoch = _workbookEpoch(fields[field] ?? '');
    final raw = fields['${field}_offset'] ?? '';
    final offset = _zoneOffset(raw) ?? int.tryParse(raw);
    if (epoch == null || offset == null || offset.abs() > 840) return '';
    final local = _epoch(epoch).add(Duration(minutes: offset));
    final date = local.toIso8601String().replaceFirst('Z', '');
    final hours = (offset.abs() ~/ 60).toString().padLeft(2, '0');
    final minutes = (offset.abs() % 60).toString().padLeft(2, '0');
    return '$date${offset < 0 ? '-' : '+'}$hours:$minutes';
  }

  return [
    local('end'),
    local('sleep'),
    local('start'),
    for (final field in [
      'holes',
      'type',
      'dreams',
      'aids',
      'hindrances',
      'tags',
      'quality',
      'notes',
    ])
      fields[field] ?? '',
  ];
}

void _standardWorkbook(List<List<String>> rows, _Read read) {
  final labels = rows.first.map(_key).toList();
  if (labels.any(_ownerField)) {
    throw const FormatException(
      'Split the workbook by source owner before importing.',
    );
  }
  final records = <Map<String, Object?>>[];
  for (final row in rows.skip(1)) {
    String cell(String label) {
      final index = labels.indexOf(label);
      return index < 0 ? '' : row.elementAtOrNull(index) ?? '';
    }

    final duration = cell('duration');
    final elapsed = _elapsedClock(duration);
    records.add({
      'status': cell('status'),
      'start': _workbookEpoch(cell('start')) ?? int.tryParse(cell('start')),
      'end': _workbookEpoch(cell('end')) ?? int.tryParse(cell('end')),
      'start_timezone': cell('start_timezone'),
      'end_timezone': cell('end_timezone'),
      'tags': cell('tags')
          .split(';')
          .map((tag) => tag.trim())
          .where((tag) => tag.isNotEmpty)
          .toList(),
      'comments': [
        for (final text in cell(
          'comments',
        ).split(';').where((part) => part.trim().isNotEmpty))
          if (RegExp(r'^TIME=(\d+) (.*)$').firstMatch(text.trim())
              case final timed?)
            {'time': int.tryParse(timed[1]!), 'text': timed[2]!}
          else
            text.trim(),
      ],
      if (elapsed != null)
        'duration': elapsed
      else if (duration.isNotEmpty)
        'duration': int.tryParse(duration) ?? duration,
    });
  }
  _standardJson(
    jsonEncode({'file_format': 'Standard', 'records': records}),
    read,
  );
}

int? _elapsedClock(String text) {
  final match = RegExp(r'^(\d{1,8}):(\d{2})(?::(\d{2}))?$').firstMatch(text);
  if (match == null) return null;
  final minutes = int.parse(match[2]!);
  final seconds = int.parse(match[3] ?? '0');
  if (minutes > 59 || seconds > 59) return null;
  return (int.parse(match[1]!) * 3600 + minutes * 60 + seconds) * 1000;
}

void _graph(Map<_Position, _Cell> cells, _Read read) {
  _Cell cell(int row, int column) => cells[(row, column)] ?? _emptyCell;
  bool statusText(String text) {
    if (text.trim().isEmpty) return false;
    try {
      _status(text);
      return true;
    } on FormatException {
      return false;
    }
  }

  // A genuine legend label is a recognized sleep/wake status on a filled
  // swatch, or an unfilled status cell beside a filled swatch. Shaded header
  // cells carry clock/date labels instead, so fill alone never hides a header.
  bool legendCell(int row, int column, _Cell value) {
    final text = value.text.trim();
    if (!statusText(text)) return false;
    if (value.fill != 0) return true;
    for (final (r, c) in [
      (row - 1, column),
      (row, column + 1),
      (row + 1, column),
      (row, column - 1),
    ]) {
      if (r < 1 || c < 1) continue;
      if (cell(r, c).fill != 0) return true;
    }
    return false;
  }

  DateTime? headerTime(String value, bool dates) {
    try {
      if (dates) {
        final match = _isoClock.firstMatch(value.trim());
        if (match == null) return null;
        return _wall(
          int.parse(match[1]!),
          int.parse(match[2]!),
          int.parse(match[3]!),
        );
      }
      return _timeOnly(value);
    } on FormatException {
      // An invalid twelve-hour label is a header parse failure, not a
      // diagnostic that embeds source text.
      return null;
    }
  }

  _Axis? axis(bool horizontal, bool dates) {
    // Only A1 is a corner and is ignored in both axes. Header cells may be
    // shaded (upstream exports shade headers), so fill does not exclude them.
    final line = <int, _Cell>{};
    for (final entry in cells.entries) {
      final (row, column) = entry.key;
      if (row == 1 && column == 1) continue;
      if ((horizontal ? row : column) != 1) continue;
      if (entry.value.text.trim().isEmpty) continue;
      line[horizontal ? column : row] = entry.value;
    }
    final result = <({int index, DateTime time})>[];
    var expected = 2;
    var ended = false;
    for (final index in line.keys.toList()..sort()) {
      final value = line[index]!;
      final row = horizontal ? 1 : index;
      final column = horizontal ? index : 1;
      final legend = legendCell(row, column, value);
      if (!ended && index == expected) {
        // Headers start immediately after A1 and continue without gaps.
        if (result.isEmpty && legend) return null;
        if (result.isNotEmpty && legend) {
          ended = true;
          continue;
        }
        final time = headerTime(value.text, dates);
        if (time == null) return null;
        if (result.isNotEmpty && !time.isAfter(result.last.time)) {
          return null;
        }
        result.add((index: index, time: time));
        expected++;
        continue;
      }
      // Text outside the contiguous header run ends header parsing; only
      // genuine legend labels may be ignored, and later header labels are
      // rejected as non-contiguous.
      ended = true;
      if (legend) continue;
      return null;
    }
    return result;
  }

  bool valid(_Axis? dates, _Axis? times) =>
      dates != null &&
      times != null &&
      dates.isNotEmpty &&
      times.length >= 2 &&
      dates.length * times.length <= _cellLimit;

  // Try the ordinary orientation first without throwing so transposed graphs
  // remain detectable; reject only when the selected orientation is invalid.
  var dateAxis = axis(false, true);
  var timeAxis = axis(true, false);
  var transposed = false;
  if (!valid(dateAxis, timeAxis)) {
    final alternateDates = axis(true, true);
    final alternateTimes = axis(false, false);
    if (!valid(alternateDates, alternateTimes)) {
      throw const FormatException(_graphAxisError);
    }
    dateAxis = alternateDates;
    timeAxis = alternateTimes;
    transposed = true;
  }
  final dates = dateAxis!;
  final times = timeAxis!;

  _Position position(int date, int time) =>
      transposed ? (time, date) : (date, time);
  final (firstRow, firstColumn) = position(
    dates.first.index,
    times.first.index,
  );
  final (lastRow, lastColumn) = position(dates.last.index, times.last.index);
  final legend = <int, Set<SleepRecordKind>>{};
  for (final entry in cells.entries) {
    final (row, column) = entry.key;
    final value = entry.value;
    if (value.fill == 0 ||
        (row <= lastRow &&
            column <= lastColumn &&
            row >= firstRow - 1 &&
            column >= firstColumn - 1)) {
      continue;
    }
    for (final text in [
      value.text,
      cell(row, column + 1).text,
      cell(row + 1, column).text,
    ]) {
      if (text.isEmpty) continue;
      try {
        (legend[value.fill] ??= {}).add(_status(text));
        break;
      } on FormatException {
        // A legend may describe other activities; only sleep/wake is imported.
      }
    }
  }
  if (legend.isEmpty) {
    throw const FormatException(
      'No explicit sleep or wake style legend was found in the graph.',
    );
  }
  final step = times[1].time.difference(times[0].time);
  final complete =
      step * times.length == const Duration(days: 1) &&
      times.indexed.every(
        (item) => item.$2.time.difference(times.first.time) == step * item.$1,
      );
  SleepRecordKind? current;
  DateTime? from, until;
  final notes = <String>[];
  void finish() {
    final kind = current;
    if (kind == null) return;
    read.row(
      () => SleepImportRecord(
        kind: kind,
        start: read.floating(from!),
        end: read.floating(until!),
        note: notes.join('\n'),
        details: {'source': 'Labelled spreadsheet graph cells'},
      ),
    );
    current = null;
    notes.clear();
  }

  for (final date in dates) {
    for (final (i, time) in times.indexed) {
      final (row, column) = position(date.index, time.index);
      final value = cell(row, column);
      final matches = legend[value.fill];
      final next =
          times.elementAtOrNull(i + 1)?.time ??
          (complete ? time.time.add(step) : null);
      if (matches == null ||
          matches.length != 1 ||
          next == null ||
          value.formula) {
        finish();
        if (value.fill != 0 || value.text.isNotEmpty) {
          read.skip(
            'Graph cell has an unknown style, formula or no end boundary.',
          );
        }
        continue;
      }
      final start = date.time.add(time.time.difference(DateTime.utc(2000)));
      final end = date.time.add(next.difference(DateTime.utc(2000)));
      final kind = matches.single;
      if (current != kind || until != start) finish();
      if (current == null) from = start;
      current = kind;
      until = end;
      if (value.text.isNotEmpty) notes.add(value.text);
    }
  }
  finish();
}
