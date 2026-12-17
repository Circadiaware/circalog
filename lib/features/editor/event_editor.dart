import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/format.dart';
import '../../app/semantics.dart';
import '../../app/strings.dart';
import '../../domain/question.dart';
import '../../domain/stage.dart';
import '../light/light_capture.dart';
import 'editor_controller.dart';

/// The shared editor. The start is editable with a fixed end; tags, note,
/// links and ordered answers are saved after the entry itself. Save and Cancel
/// stay in the bottom bar above the keyboard.
class EventEditor extends StatefulWidget {
  const EventEditor({
    super.key,
    required this.controller,
    this.onSave,
    this.onSaved,
    this.onCancelled,
  });

  final EditorController controller;

  /// Optional embedded callbacks used by Graphs. When [onCancelled] is null
  /// the editor pops its route (the shared History and Log path). When [onSave]
  /// is null the editor calls the controller's own save.
  final Future<bool> Function()? onSave;
  final VoidCallback? onSaved;
  final VoidCallback? onCancelled;

  @override
  State<EventEditor> createState() => _EventEditorState();
}

class _EventEditorState extends State<EventEditor> {
  late final TextEditingController _startField;
  late final TextEditingController _startDateField;
  late final TextEditingController _startTimeField;
  late final TextEditingController _tagSearch;
  final FocusNode _startFocus = FocusNode(debugLabel: 'editor-start');
  final FocusNode _startDateFocus = FocusNode(debugLabel: 'editor-start-date');
  final FocusNode _startTimeFocus = FocusNode(debugLabel: 'editor-start-time');
  final FocusNode _cancelFocus = FocusNode(debugLabel: 'editor-cancel');
  final FocusNode _saveFocus = FocusNode(debugLabel: 'editor-save');
  String _tagQuery = '';

  /// True when the start field holds text that does not parse into the draft
  /// model. It is still an unsaved change, so Back must protect it.
  bool _startTextTouched = false;

  bool get _hasDraft => widget.controller.changed || _startTextTouched;

  @override
  void initState() {
    super.initState();
    _startField = TextEditingController(
      text: dateTimeLabel(widget.controller.start),
    );
    _startDateField = TextEditingController(
      text: dateOnlyLabel(widget.controller.start),
    );
    _startTimeField = TextEditingController(
      text: timeOnlyLabel(widget.controller.start),
    );
    _tagSearch = TextEditingController();
    widget.controller.addListener(_onControllerChanged);
    unawaited(widget.controller.loadDetails());
  }

  @override
  void didUpdateWidget(covariant EventEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _startTextTouched = false;
      _tagQuery = '';
      _tagSearch.clear();
      _syncStartField(force: true);
      // The wide Graphs editor keeps this widget mounted while replacing its
      // controller. The replacement starts with empty details; load its tags,
      // links, questions, stages and dated gaps before it can be saved.
      unawaited(widget.controller.loadDetails());
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _startField.dispose();
    _startDateField.dispose();
    _startTimeField.dispose();
    _tagSearch.dispose();
    _startFocus.dispose();
    _startDateFocus.dispose();
    _startTimeFocus.dispose();
    _cancelFocus.dispose();
    _saveFocus.dispose();
    super.dispose();
  }

  /// Keeps the visible start fields in step with external draft changes such as
  /// a graph nudge or editor Undo/Redo, while leaving a focused field alone so
  /// incomplete typing is never overwritten.
  void _syncStartField({bool force = false}) {
    if (!mounted) {
      return;
    }
    final start = widget.controller.start;
    final combined = dateTimeLabel(start);
    final dateText = dateOnlyLabel(start);
    final timeText = timeOnlyLabel(start);
    if (force || !_startFocus.hasFocus) {
      if (_startField.text != combined) {
        _startField.text = combined;
      }
    }
    if (force || !_startDateFocus.hasFocus) {
      if (_startDateField.text != dateText) {
        _startDateField.text = dateText;
      }
    }
    if (force || !_startTimeFocus.hasFocus) {
      if (_startTimeField.text != timeText) {
        _startTimeField.text = timeText;
      }
    }
  }

  /// Listener wrapper for controller notifications; [_syncStartField] takes
  /// optional named arguments and cannot be registered directly as a
  /// VoidCallback.
  void _onControllerChanged() {
    _syncStartField();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final controller = widget.controller;
        final end = controller.end;
        return PopScope(
          // System Back and the Escape shortcut share one guard: a changed
          // draft is never discarded without an explicit answer.
          canPop: !_hasDraft && !controller.saving,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) {
              unawaited(_requestClose());
            }
          },
          child: CallbackShortcuts(
            bindings: <ShortcutActivator, VoidCallback>{
              const SingleActivator(LogicalKeyboardKey.escape): () {
                unawaited(_requestClose());
              },
            },
            child: Scaffold(
          appBar: AppBar(title: const Text(CircalogStrings.editEntry)),
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: KeyedSubtree(
              key: ValueKey<String>(
                'editor-body-${controller.current.id.value}',
              ),
              child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
              Text(
                CircalogStrings.personLabel(controller.person.displayName),
                key: const Key('editor-person'),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: <Widget>[
                  OutlinedButton(
                    key: const Key('editor-undo'),
                    onPressed: controller.canUndo
                        ? () {
                            controller.undo();
                            _syncStartField(force: true);
                          }
                        : null,
                    child: const Text(CircalogStrings.undo),
                  ),
                  OutlinedButton(
                    key: const Key('editor-redo'),
                    onPressed: controller.canRedo
                        ? () {
                            controller.redo();
                            _syncStartField(force: true);
                          }
                        : null,
                    child: const Text(CircalogStrings.redo),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('editor-start'),
                controller: _startField,
                focusNode: _startFocus,
                decoration: const InputDecoration(
                  labelText: CircalogStrings.start,
                  border: OutlineInputBorder(),
                  helperText: CircalogStrings.draftFormat,
                ),
                onChanged: (value) {
                  _startTextTouched = true;
                  final parsed = _parseWallClock(value);
                  if (parsed == null) {
                    controller.setParseIssue(CircalogStrings.draftFormat);
                  } else {
                    controller.setStartWallClock(parsed);
                  }
                },
              ),
              const SizedBox(height: 12),
              Text(
                CircalogStrings.dateAndTime,
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: <Widget>[
                  SizedBox(
                    width: 220,
                    child: TextField(
                      key: const Key('editor-start-date'),
                      controller: _startDateField,
                      focusNode: _startDateFocus,
                      decoration: InputDecoration(
                        labelText: CircalogStrings.startDate,
                        border: const OutlineInputBorder(),
                        helperText: CircalogStrings.invalidDate,
                        suffixIcon: IconButton(
                          key: const Key('editor-start-date-now'),
                          tooltip: CircalogStrings.now,
                          icon: const Icon(Icons.today),
                          onPressed: () {
                            controller.nowDateField();
                            _syncStartField(force: true);
                          },
                        ),
                      ),
                      onChanged: (value) {
                        _startTextTouched = true;
                        final parsed = parseDateOnly(value);
                        if (parsed == null) {
                          controller.setParseIssue(CircalogStrings.invalidDate);
                        } else {
                          controller.setStartWallDate(parsed);
                        }
                      },
                    ),
                  ),
                  SizedBox(
                    width: 180,
                    child: TextField(
                      key: const Key('editor-start-time'),
                      controller: _startTimeField,
                      focusNode: _startTimeFocus,
                      decoration: InputDecoration(
                        labelText: CircalogStrings.startTime,
                        border: const OutlineInputBorder(),
                        helperText: CircalogStrings.invalidTime,
                        suffixIcon: IconButton(
                          key: const Key('editor-start-time-now'),
                          tooltip: CircalogStrings.now,
                          icon: const Icon(Icons.schedule),
                          onPressed: () {
                            controller.nowTimeField();
                            _syncStartField(force: true);
                          },
                        ),
                      ),
                      onChanged: (value) {
                        _startTextTouched = true;
                        final parsed = parseTimeOnly(value);
                        if (parsed == null) {
                          controller.setParseIssue(CircalogStrings.invalidTime);
                        } else {
                          controller.setStartWallTime(parsed.hour, parsed.minute);
                        }
                      },
                    ),
                  ),
                ],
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
                color: Theme.of(context).colorScheme.surface,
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
              if (controller.observations.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(CircalogStrings.lightObservations, style: Theme.of(context).textTheme.titleSmall),
                for (final observation in controller.observations)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(lightDetails(observation)),
                  ),
              ],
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
              if (controller.pendingStartOccurrences.length > 1) ...<Widget>[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: <Widget>[
                    FilledButton(
                      key: const Key('editor-occurrence-first'),
                      onPressed: () {
                        controller.chooseStartOccurrence(0);
                        _syncStartField(force: true);
                      },
                      child: const Text(CircalogStrings.firstOccurrence),
                    ),
                    OutlinedButton(
                      key: const Key('editor-occurrence-second'),
                      onPressed: () {
                        controller.chooseStartOccurrence(1);
                        _syncStartField(force: true);
                      },
                      child: const Text(CircalogStrings.secondOccurrence),
                    ),
                  ],
                ),
              ],
              if (controller.correctionFlags.isNotEmpty) ...<Widget>[
                const SizedBox(height: 12),
                Card(
                  key: const Key('editor-correction-flags'),
                  elevation: 0,
                  color: Theme.of(
                    context,
                  ).colorScheme.secondaryContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text(CircalogStrings.gapFlagsTitle),
                        for (final flag in controller.correctionFlags)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(flag.message),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
              if (widget.controller.type.isInterval) ...<Widget>[
                const SizedBox(height: 24),
                _stagesSection(context, controller),
              ],
              if (controller.detailsLoading) ...<Widget>[
                const SizedBox(height: 16),
                const LinearProgressIndicator(),
              ] else ...<Widget>[
                const SizedBox(height: 24),
                TextFormField(
                  key: const Key('editor-note'),
                  initialValue: controller.note,
                  minLines: 2,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: CircalogStrings.note,
                    border: OutlineInputBorder(),
                  ),
                  onChanged: controller.setNote,
                ),
                if (controller.importedSource case final source?) ...[
                  const SizedBox(height: 12),
                  _ImportedSource(source),
                ],
                const SizedBox(height: 24),
                _tagsSection(context, controller),
                const SizedBox(height: 24),
                _linksSection(context, controller),
                if (controller.questions.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 24),
                  Text(
                    CircalogStrings.questions,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  for (final question in controller.questions)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: _questionField(context, controller, question),
                    ),
                  if (controller.hasMissingRequired) ...<Widget>[
                    const SizedBox(height: 12),
                    Card(
                      key: const Key('editor-incomplete'),
                      elevation: 0,
                      color: Theme.of(
                        context,
                      ).colorScheme.secondaryContainer,
                      child: const Padding(
                        padding: EdgeInsets.all(12),
                        child: Text(CircalogStrings.incompleteWarning),
                      ),
                    ),
                  ],
                ],
                if (controller.detailsError != null) ...<Widget>[
                  const SizedBox(height: 12),
                  Text(controller.detailsError!),
                ],
              ],
              ],
              ),
            ),
          ),
          bottomNavigationBar: SafeArea(
            minimum: const EdgeInsets.all(16),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: VisibleFocus(
                    node: _cancelFocus,
                    ringKey: const Key('focus-ring-editor-cancel'),
                    child: OutlinedButton(
                      key: const Key('editor-cancel'),
                      focusNode: _cancelFocus,
                      onPressed: controller.saving
                          ? null
                          : () => unawaited(_requestClose()),
                      child: const Text(CircalogStrings.cancel),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: VisibleFocus(
                    node: _saveFocus,
                    ringKey: const Key('focus-ring-editor-save'),
                    child: FilledButton(
                      key: const Key('editor-save'),
                      focusNode: _saveFocus,
                      onPressed: controller.canSave ? _save : null,
                      child: const Text(CircalogStrings.save),
                    ),
                  ),
                ),
              ],
            ),
          ),
            ),
          ),
        );
      },
    );
  }

  /// Asks before discarding a changed draft. Both the visible Cancel action,
  /// Escape and the system Back route converge here.
  Future<void> _requestClose() async {
    if (widget.controller.saving) {
      return;
    }
    if (!_hasDraft) {
      if (widget.onCancelled != null) {
        widget.onCancelled!();
      } else {
        Navigator.of(context).pop(false);
      }
      return;
    }
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('discard-draft'),
        title: const Text(CircalogStrings.discardDraftTitle),
        content: const Text(CircalogStrings.discardDraftBody),
        actions: <Widget>[
          TextButton(
            key: const Key('discard-keep'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text(CircalogStrings.keepEditing),
          ),
          FilledButton(
            key: const Key('discard-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text(CircalogStrings.discard),
          ),
        ],
      ),
    );
    if (discard == true && mounted) {
      if (widget.onCancelled != null) {
        widget.onCancelled!();
      } else {
        Navigator.of(context).pop(false);
      }
    }
  }

  Widget _stagesSection(BuildContext context, EditorController controller) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          CircalogStrings.sleepStages,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        Text(
          CircalogStrings.sleepStagesHelp,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        for (final kind in StageKind.values)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: _StageField(controller: controller, kind: kind),
          ),
      ],
    );
  }

  Widget _tagsSection(BuildContext context, EditorController controller) {
    final selected = controller.selectedTags;
    final query = _tagQuery.trim().toLowerCase();
    final suggestions = <Tag>[];
    final names = <String>{};
    final duplicate = <String>{};
    for (final tag in controller.allTags) {
      final key = tag.name.toLowerCase();
      if (!names.add(key)) duplicate.add(key);
    }
    String label(Tag tag) => duplicate.contains(tag.name.toLowerCase())
        ? '${tag.name} · ${tag.id.value}'
        : tag.name;
    for (final tag in controller.allTags) {
      if (controller.selectedTagIds.contains(tag.id)) {
        continue;
      }
      if (query.isNotEmpty && !tag.name.toLowerCase().contains(query)) {
        continue;
      }
      suggestions.add(tag);
      if (suggestions.length >= 8) {
        break;
      }
    }
    final canAdd = query.isNotEmpty &&
        !controller.allTags.any((tag) => tag.name.toLowerCase() == query);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          CircalogStrings.tags,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        if (selected.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final tag in selected)
                InputChip(
                  key: Key('editor-tag-${tag.id.value}'),
                  label: Text(label(tag)),
                  onDeleted: () => controller.toggleTag(tag.id),
                ),
            ],
          ),
        TextField(
          key: const Key('editor-tag-search'),
          controller: _tagSearch,
          decoration: const InputDecoration(
            labelText: CircalogStrings.searchTags,
            prefixIcon: Icon(Icons.search),
          ),
          onChanged: (value) {
            setState(() {
              _tagQuery = value;
            });
          },
        ),
        if (suggestions.isNotEmpty || canAdd)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                if (canAdd)
                  ActionChip(
                    key: const Key('editor-add-tag'),
                    avatar: const Icon(Icons.add, size: 16),
                    label: Text('${CircalogStrings.addTag}: $_tagQuery'),
                    onPressed: () => controller.addTag(_tagQuery),
                  ),
                for (final tag in suggestions)
                  ActionChip(
                    label: Text(label(tag)),
                    onPressed: () => controller.toggleTag(tag.id),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _linksSection(BuildContext context, EditorController controller) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          CircalogStrings.links,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        for (var index = 0; index < controller.links.length; index++)
          ListTile(
            key: Key('editor-link-$index'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.link),
            title: Text(controller.links[index].label),
            subtitle: Text(controller.links[index].url),
            trailing: IconButton(
              tooltip: CircalogStrings.removeLink,
              onPressed: () => controller.removeLink(index),
              icon: const Icon(Icons.close),
            ),
          ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const Key('editor-add-link'),
            onPressed: () => _addLink(context, controller),
            icon: const Icon(Icons.add_link),
            label: const Text(CircalogStrings.addLink),
          ),
        ),
      ],
    );
  }

  Widget _questionField(
    BuildContext context,
    EditorController controller,
    Question question,
  ) {
    final answer = controller.answers[question.id];
    final label = question.required
        ? '${question.prompt} · ${CircalogStrings.required}'
        : question.prompt;
    final field = switch (question.kind) {
      QuestionKind.rating => Wrap(
        spacing: 8,
        children: <Widget>[
          for (var rating = 1; rating <= 5; rating++)
            ChoiceChip(
              key: Key('answer-${question.id.value}-$rating'),
              label: Text('$rating'),
              selected: answer == '$rating',
              onSelected: (selected) {
                controller.setAnswer(
                  question.id,
                  selected ? '$rating' : null,
                );
              },
            ),
        ],
      ),
      QuestionKind.yesNo => SegmentedButton<String>(
        key: Key('answer-${question.id.value}'),
        segments: const <ButtonSegment<String>>[
          ButtonSegment<String>(value: 'yes', label: Text('Yes')),
          ButtonSegment<String>(value: 'no', label: Text('No')),
        ],
        selected: <String>{?answer},
        emptySelectionAllowed: true,
        onSelectionChanged: (selection) {
          controller.setAnswer(
            question.id,
            selection.isEmpty ? null : selection.first,
          );
        },
      ),
      QuestionKind.text => TextFormField(
        key: Key('answer-${question.id.value}'),
        initialValue: answer ?? '',
        decoration: const InputDecoration(border: OutlineInputBorder()),
        onChanged: (value) => controller.setAnswer(question.id, value),
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(label, style: Theme.of(context).textTheme.bodyLarge),
        const SizedBox(height: 8),
        field,
      ],
    );
  }

  Future<void> _addLink(
    BuildContext context,
    EditorController controller,
  ) async {
    final draft = await showDialog<EventLinkDraft>(
      context: context,
      builder: (context) => const _LinkDialog(),
    );
    if (draft != null) {
      controller.addLink(draft);
    }
  }

  Future<void> _save() async {
    final saved = await (widget.onSave ?? widget.controller.save)();
    if (saved && mounted) {
      if (widget.onSaved != null) {
        widget.onSaved!();
      } else if (widget.onCancelled == null) {
        // Route-based editors pop on save; the embedded Graphs editor stays
        // mounted even when its host supplied no refresh callback.
        Navigator.of(context).pop(true);
      }
    }
  }

  /// Parses YYYY-MM-DD HH:MM as a local wall-clock reading and rejects values
  /// that would be normalized silently, such as month 13.
  DateTime? _parseWallClock(String text) {
    return parseWallClock(text);
  }
}

class _ImportedSource extends StatelessWidget {
  const _ImportedSource(this.source);
  final Map<String, Object?> source;

  @override
  Widget build(BuildContext context) => ExpansionTile(
    title: Text('Imported from ${source['format']}'),
    subtitle: const Text('Original source details'),
    childrenPadding: const EdgeInsets.all(12),
    expandedCrossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final field in source.entries)
        if (field.key != 'format' && field.key != 'values')
          _sourceField(field.key, field.value),
      if (source['values'] case final Map<String, Object?> values)
        for (final field in values.entries) _sourceField(field.key, field.value),
    ],
  );

  Widget _sourceField(String name, Object? value) {
    final display = switch (value) {
      List values when values.length > 12 => '${values.length} values retained from the source',
      String text => text,
      _ => jsonEncode(value),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: SelectableText('$name: $display'),
    );
  }
}

/// One optional stage field. A blank field keeps the recorded stage; the value
/// is parsed only when the person types a complete YYYY-MM-DD HH:MM reading.
class _StageField extends StatefulWidget {
  const _StageField({required this.controller, required this.kind});

  final EditorController controller;
  final StageKind kind;

  @override
  State<_StageField> createState() => _StageFieldState();
}

class _StageFieldState extends State<_StageField> {
  late final TextEditingController _field;
  bool _edited = false;

  @override
  void initState() {
    super.initState();
    _field = TextEditingController(text: _label());
  }

  @override
  void didUpdateWidget(covariant _StageField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _edited = false;
      final next = _label();
      if (_field.text != next) {
        _field.text = next;
      }
    } else if (!_edited) {
      final next = _label();
      if (_field.text != next) {
        _field.text = next;
      }
    }
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  String _label() {
    final instant = widget.controller.stageFor(widget.kind);
    return instant == null ? '' : dateTimeLabel(instant);
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      key: Key('stage-${widget.kind.name}'),
      controller: _field,
      decoration: InputDecoration(
        labelText: stageKindName(widget.kind),
        border: const OutlineInputBorder(),
        helperText: CircalogStrings.stageFormat,
      ),
      onChanged: (value) {
        _edited = true;
        if (value.trim().isEmpty) {
          return;
        }
        final parsed = parseWallClock(value);
        if (parsed == null) {
          widget.controller.setStageParseIssue(widget.kind);
        } else {
          widget.controller.setStageWallClock(widget.kind, parsed);
        }
      },
    );
  }
}

class _LinkDialog extends StatefulWidget {
  const _LinkDialog();

  @override
  State<_LinkDialog> createState() => _LinkDialogState();
}

class _LinkDialogState extends State<_LinkDialog> {
  final TextEditingController _label = TextEditingController();
  final TextEditingController _url = TextEditingController();

  @override
  void dispose() {
    _label.dispose();
    _url.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text(CircalogStrings.addLink),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          TextField(
            key: const Key('link-label'),
            controller: _label,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: CircalogStrings.linkLabel,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('link-url'),
            controller: _url,
            decoration: const InputDecoration(
              labelText: CircalogStrings.linkUrl,
            ),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text(CircalogStrings.cancel),
        ),
        FilledButton(
          key: const Key('link-save'),
          onPressed: () {
            final label = _label.text.trim();
            final url = _url.text.trim();
            if (label.isEmpty || url.isEmpty) {
              return;
            }
            Navigator.of(context).pop(
              EventLinkDraft(label: label, url: url),
            );
          },
          child: const Text(CircalogStrings.save),
        ),
      ],
    );
  }
}
