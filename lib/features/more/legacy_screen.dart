import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../data/legacy_import.dart';
import '../../data/sqlite_store.dart';
import '../../domain/ids.dart';
import '../../domain/instant.dart';
import '../../domain/person.dart';
import '../../domain/question.dart';

/// Manual field mapping is intentionally separate from opening a native backup: the available source describes relative endpoints, but not a legacy file grammar.
class LegacyScreen extends StatefulWidget {
  const LegacyScreen({super.key, required this.store, required this.person});
  final SqliteStore store;
  final Person person;
  @override
  State<LegacyScreen> createState() => _LegacyScreenState();
}

class _LegacyScreenState extends State<LegacyScreen> {
  final _fields = <String, String>{};
  final _tags = <TagId>{};
  late final Future<List<Tag>> _available = widget.store.tags();
  String? _error;

  Future<void> _discard() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Discard this conversion?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep editing'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.pop(context);
  }

  Instant? _instant(String key) {
    final text = _fields[key]?.trim() ?? '';
    if (text.isEmpty) return null;
    final parts = RegExp(
      r'^(\d{4})-(\d\d)-(\d\d)[ T](\d\d):(\d\d)([+-])(\d\d):(\d\d)$',
    ).firstMatch(text);
    if (parts == null) {
      throw const FormatException(
        'Include a date, time and original offset on each endpoint.',
      );
    }
    int number(int n) => int.parse(parts[n]!);
    final offset = (number(7) * 60 + number(8)) * (parts[6] == '-' ? -1 : 1);
    final time = DateTime.parse(text);
    final local = time.add(Duration(minutes: offset));
    if (number(8) >= 60 ||
        offset.abs() > 840 ||
        local.year != number(1) ||
        local.month != number(2) ||
        local.day != number(3) ||
        local.hour != number(4) ||
        local.minute != number(5)) {
      throw const FormatException('Check the calendar date, time and offset.');
    }
    return Instant(utc: time, offsetMinutes: offset);
  }

  void _preview() {
    try {
      final gaps = <(int?, int?)>[];
      final input = _fields['gaps']?.trim() ?? '';
      // The grammars do not overlap. Never guess a duration from a two-column pair or discard an invalid provenance flag.
      final tuples = input.contains(',') || input.contains('|');
      for (final line in const LineSplitter().convert(tuples ? '' : input)) {
        if (line.trim().isEmpty) continue;
        final pair = line.trim().split(RegExp(r'\s+'));
        if (pair.length != 2 ||
            pair.any((s) => s != '?' && int.tryParse(s) == null)) {
          throw const FormatException(
            'Enter two minute offsets on each line. Use ? for an unknown offset.',
          );
        }
        gaps.add((int.tryParse(pair[0]), int.tryParse(pair[1])));
      }
      final raw = _fields['extra']?.trim() ?? '';
      final extra = raw.isEmpty ? <String, Object?>{} : jsonDecode(raw);
      if (extra is! Map<String, Object?>) {
        throw const FormatException('Use a JSON object for extra fields.');
      }
      final entry = LegacyEntry(
        id: _fields['id']?.trim() ?? '',
        start: _instant('start'),
        end: _instant('end'),
        tagIds: [
          ..._tags,
          for (final line in const LineSplitter().convert(
            _fields['tag-ids'] ?? '',
          ))
            if (line.trim().isNotEmpty) TagId(line.trim()),
        ],
        gaps: gaps,
        holes: tuples ? input : '',
        note: _fields['note'] ?? '',
        additionalData: extra,
      );
      final report = widget.store.legacy.preview(widget.person.id, [entry]);
      if (report.importPlan == null) {
        setState(
          () =>
              _error = '1 skipped entry. Check the original ID, start and end.',
        );
        return;
      }
      Navigator.pop(context, report);
    } on FormatException catch (error) {
      setState(
        () => _error = error.source == null
            ? error.message
            : 'Check the format of the extra fields and times.',
      );
    } catch (_) {
      setState(
        () => _error = 'Cannot convert this entry. Check the source ID and the Sleep definition.',
      );
    }
  }

  Widget _field(String id, String label, {bool lines = false}) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: TextField(
      key: Key('legacy-$id'),
      maxLines: lines ? null : 1,
      onChanged: (value) => setState(() => _fields[id] = value),
      decoration: InputDecoration(labelText: label),
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _fields.isEmpty && _tags.isEmpty,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) _discard();
    },
    child: Scaffold(
      appBar: AppBar(title: const Text('Convert a legacy entry')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Sleep for ${widget.person.displayName} · ${widget.person.id.value}. Copy identified fields manually; external files are not parsed.',
              ),
              _field('id', 'Original entry ID'),
              const Text(
                'Enter each time with its original offset, for example 2026-10-25 01:30+02:00.',
              ),
              _field('start', 'Start'),
              _field('end', 'End (blank if still open)'),
              const Text(
                'Use one gap format. External offsets: start and end minutes from the original start, one pair per line. Example: 10 40 means a 30-minute gap.',
              ),
              const Text(
                'Circalog: start minute,duration in minutes,tapped (1 for tapped, 0 for manual). Separate gaps with |. Example: 10,30,1|60,5,0.',
              ),
              _field('gaps', 'Gaps', lines: true),
              _field('note', 'Note', lines: true),
              _field('extra', 'Extra fields (JSON object)', lines: true),
              const Text(
                'Enter one original tag ID per line or select an existing tag. Unknown IDs stay with the entry as extra data.',
              ),
              _field('tag-ids', 'Original tag IDs', lines: true),
              FutureBuilder(
                future: _available,
                builder: (_, snapshot) => Column(
                  children: [
                    for (final tag in snapshot.data ?? const <Tag>[])
                      CheckboxListTile(
                        title: Text(tag.name),
                        subtitle: Text(tag.id.value),
                        value: _tags.contains(tag.id),
                        onChanged: (value) => setState(() {
                          if (value == true) {
                            _tags.add(tag.id);
                          } else {
                            _tags.remove(tag.id);
                          }
                        }),
                      ),
                  ],
                ),
              ),
              if (_error != null)
                Semantics(liveRegion: true, child: Text(_error!)),
              FilledButton(
                key: const Key('preview-legacy'),
                onPressed: _preview,
                child: const Text('Preview conversion'),
              ),
              TextButton(
                onPressed: () => Navigator.maybePop(context),
                child: const Text('Cancel'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
