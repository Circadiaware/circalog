import 'dart:convert';
import 'dart:typed_data';

import 'export_service.dart';
import 'schema.dart';

/// One rectangular analysis file. Common columns stay directly sortable; details retain exact names, references and typed fields as JSON. This is not a restore format.
Uint8List analysisCsv(PortableSnapshot file) => file.read((db) {
  const columns = [
    'record',
    'id',
    'name',
    'person_id',
    'type_id',
    'start_utc',
    'start_offset_minutes',
    'start_zone',
    'end_utc',
    'end_offset_minutes',
    'end_zone',
    'note',
    'deleted_at_utc',
    'event_id',
    'details',
  ];
  final out = StringBuffer('${columns.join(',')}\r\n');
  final types = {
    for (final row in db.select('SELECT id,name FROM event_types'))
      row['id']: row['name'],
  };
  for (final table in [
    ...definitionTables,
    'persons',
    ...entryDetails,
    'event_session_links',
    'light_observations',
    'events',
  ]) {
    final order = table == 'events' ? ' ORDER BY start_utc DESC,id' : '';
    for (final row in db.select('SELECT * FROM $table$order')) {
      final values = {
        ...row,
        'record': table,
        'name':
            row['name'] ??
            row['prompt'] ??
            row['display_name'] ??
            types[row['type_id']],
        'details': jsonEncode(row),
      };
      out.write('${columns.map((key) => _field(values[key])).join(',')}\r\n');
    }
  }
  return utf8.encode(out.toString());
});

String _field(Object? value) {
  var text = value?.toString() ?? '';
  // Keep spreadsheet readers from evaluating diary text as a formula; the original is still present in details.
  if (value is String && RegExp(r'^\s*[=+@-]|^[\t\r\n]').hasMatch(text)) {
    text = "'$text";
  }
  if (!text.contains(RegExp('[",\r\n]'))) return text;
  return '"${text.replaceAll('"', '""')}"';
}
