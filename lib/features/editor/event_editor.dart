import 'package:material_ui/material_ui.dart';

import '../../app/format.dart';
import '../../app/strings.dart';
import '../../app/theme.dart';
import 'editor_controller.dart';

/// A shared editor for a corrected start. The end is shown read-only in M1 and
/// Save never writes it. Save and Cancel stay in the bottom bar above the
/// keyboard.
class EventEditor extends StatefulWidget {
  const EventEditor({super.key, required this.controller});

  final EditorController controller;

  @override
  State<EventEditor> createState() => _EventEditorState();
}

class _EventEditorState extends State<EventEditor> {
  late final TextEditingController _startField;

  @override
  void initState() {
    super.initState();
    _startField = TextEditingController(
      text: dateTimeLabel(widget.controller.start),
    );
  }

  @override
  void dispose() {
    _startField.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final controller = widget.controller;
        final end = controller.end;
        return Scaffold(
          appBar: AppBar(title: const Text(CircalogStrings.editEntry)),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: <Widget>[
              TextField(
                key: const Key('editor-start'),
                controller: _startField,
                decoration: const InputDecoration(
                  labelText: CircalogStrings.start,
                  border: OutlineInputBorder(),
                  helperText: CircalogStrings.draftFormat,
                ),
                onChanged: (value) {
                  final parsed = _parseWallClock(value);
                  if (parsed == null) {
                    controller.setParseIssue(CircalogStrings.draftFormat);
                  } else {
                    controller.setStartWallClock(parsed);
                  }
                },
              ),
              const SizedBox(height: 16),
              TextFormField(
                key: const Key('editor-end'),
                initialValue: end == null
                    ? CircalogStrings.open
                    : dateTimeLabel(end),
                readOnly: true,
                decoration: const InputDecoration(
                  labelText: CircalogStrings.end,
                  border: OutlineInputBorder(),
                  helperText: CircalogStrings.endStaysFixed,
                ),
              ),
              const SizedBox(height: 16),
              Card(
                key: const Key('editor-preview'),
                elevation: 0,
                color: CircalogColors.paper,
                shape: RoundedRectangleBorder(
                  side: BorderSide(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    controller.previewText,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                ),
              ),
              if (controller.issue != null) ...<Widget>[
                const SizedBox(height: 12),
                Text(
                  controller.issue!.message,
                  key: const Key('editor-issue'),
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ],
            ],
          ),
          bottomNavigationBar: SafeArea(
            minimum: const EdgeInsets.all(16),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: OutlinedButton(
                    key: const Key('editor-cancel'),
                    onPressed: controller.saving
                        ? null
                        : () => Navigator.of(context).pop(false),
                    child: const Text(CircalogStrings.cancel),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    key: const Key('editor-save'),
                    onPressed: controller.canSave ? _save : null,
                    child: const Text(CircalogStrings.save),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _save() async {
    final saved = await widget.controller.save();
    if (saved && mounted) {
      Navigator.of(context).pop(true);
    }
  }

  /// Parses YYYY-MM-DD HH:MM as a local wall-clock reading and rejects values
  /// that would be normalized silently, such as month 13.
  DateTime? _parseWallClock(String text) {
    final match = RegExp(
      r'^(\d{4})-(\d{2})-(\d{2}) (\d{2}):(\d{2})$',
    ).firstMatch(text.trim());
    if (match == null) {
      return null;
    }
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final hour = int.parse(match.group(4)!);
    final minute = int.parse(match.group(5)!);
    final parsed = DateTime.utc(year, month, day, hour, minute);
    if (parsed.year != year ||
        parsed.month != month ||
        parsed.day != day ||
        parsed.hour != hour ||
        parsed.minute != minute) {
      return null;
    }
    return parsed;
  }
}
