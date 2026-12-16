import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/format.dart';
import '../../app/strings.dart';
import '../../data/import_service.dart';
import '../../data/mapping.dart';
import '../../domain/correction.dart';
import '../../domain/event.dart';
import '../../domain/graph_model.dart';
import '../../domain/instant.dart';

String conflictSummary(Difference item) {
  if (item.start == null) return 'Shared by everyone · ${item.recordId}';
  return '${dateTimeLabel(item.start!)} / ${dateTimeLabel(item.otherStart!)}\nDiary: ${item.owner}';
}

/// File provenance identifies the two sides, not the physical devices that made the edits.
class ConflictScreen extends StatefulWidget {
  const ConflictScreen({
    super.key,
    required this.review,
    this.zone,
    this.localLabel = 'This device',
    this.incomingLabel = 'File',
  });

  final ConflictReview review;
  final GraphZone? zone;
  final String localLabel, incomingLabel;

  @override
  State<ConflictScreen> createState() => _ConflictScreenState();
}

class _ConflictScreenState extends State<ConflictScreen> {
  ConflictReview get review => widget.review;
  late final local = review.localEvent, incoming = review.incomingEvent;
  late final base = local!.isDeleted
      ? VersionChoice.incoming
      : VersionChoice.local;
  late final entry = base == VersionChoice.local ? local! : incoming!;
  late final draft = TextEditingController(
    text: review.draft ?? (local == null ? '' : dateTimeLabel(entry.start)),
  );
  late bool editing = review.draft != null;
  bool approved = false, committed = false;
  int? occurrence;
  String? message;
  String? draftError;
  LocalTimeResolution? time;
  final scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    if (editing) {
      _preview();
      // An occurrence is an instant, not a radio-button position. Ask again if the zone changed since the draft was saved.
      final index = time?.occurrences.indexWhere(
        (candidate) => candidate.utc == review.draftOccurrence,
      );
      if (index != null && index >= 0) occurrence = index;
    }
  }

  @override
  void dispose() {
    draft.dispose();
    scroll.dispose();
    super.dispose();
  }

  void _preview() {
    occurrence = null;
    final wall = parseWallClock(draft.text);
    // Resolve against the date being entered, even if it is in another year. The recorded offset is still shown on each unedited version.
    time = wall == null
        ? null
        : resolveLocalWallClock(
            wall,
            widget.zone ?? platformLocalZone(aroundUtc: wall),
          );
  }

  void _changed(String value, {int? selected, bool retry = false}) {
    setState(() {
      message = null;
      if (selected == null) {
        _preview();
      } else {
        occurrence = selected;
      }
      try {
        review.saveDraft(
          value,
          occurrence: selected == null ? null : time!.occurrences[selected].utc,
          retry: retry,
        );
        draftError = null;
      } on ReviewRequired catch (error) {
        draftError = 'Draft not saved. ${error.message}';
      } catch (_) {
        draftError = 'Draft not saved. Check storage and retry before leaving.';
      }
    });
  }

  Future<void> _confirmDiscard() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text(CircalogStrings.discardDraftTitle),
        content: const Text(
          'The latest time was not saved. Leaving will discard your unsaved changes. Any saved draft will stay on this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text(CircalogStrings.keepEditing),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text(CircalogStrings.discard),
          ),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.pop(context);
  }

  void _resolve(VersionChoice choice, {Instant? start}) {
    if (committed) return;
    message = null;
    try {
      review.resolve(choice, start: start, approveShared: approved);
    } on ReviewRequired catch (error) {
      message = error.message;
    } catch (_) {
      message = 'Could not save this choice. Check storage and reopen the comparison. Both versions are still available.';
    }
    if (message != null) {
      setState(() {});
      scroll.jumpTo(0);
      return;
    }
    committed = true;
    Navigator.pop(context, true);
  }

  String get title {
    final a = local!, b = incoming!;
    if (a.isDeleted || b.isDeleted) return 'Review a deletion';
    if (a.start == b.start ||
        dateOnlyLabel(a.start) != dateOnlyLabel(b.start)) {
      return 'Compare both entries';
    }
    return 'Two starts for ${weekdayLabel(a.start)} · ${widget.localLabel} ${clockLabel(a.start)} / ${widget.incomingLabel} ${clockLabel(b.start)}'
        '${a.end == b.end && a.end != null ? ' · End ${clockLabel(a.end!)}' : ''}';
  }

  String _stamp(Instant at) =>
      '${dateTimeLabel(at)} ${GraphZone(offsetMinutes: at.offsetMinutes).label}${at.zoneName == null ? '' : ' · ${at.zoneName}'}';

  String _entry(EventRecord event, String? raw) {
    final end = event.end;
    final stages = raw == null ? [] : jsonDecode(raw)['event_stages'] as List;
    return [
      if (event.isDeleted) 'Deleted',
      'Start ${_stamp(event.start)}',
      if (end != null) 'End ${_stamp(end)}',
      for (final gap in review.interruptions(raw))
        if (gap.start == null)
          'Interruption · ${gap.durationMinutes ?? '?'} min · time unknown'
        else
          'Interruption ${dateLabel(gap.start!)} · ${clockLabel(gap.start!)}–${gap.end == null ? 'ongoing' : clockLabel(gap.end!)}',
      for (final stage in stages)
        '${stage['stage_kind']} · ${_stamp(instantFromRow(stage as Map<String, Object?>, 'at'))}',
      if (event.note.isNotEmpty) event.note,
      review.describeDetails(raw),
    ].join('\n');
  }

  String _definition(String? raw, [String? details]) {
    if (raw == null) return 'Deleted';
    final row = jsonDecode(raw) as Map<String, Object?>;
    return [
      if (details != null && details.endsWith('\n$raw'))
        details.substring(0, details.length - raw.length - 1),
      for (final field in row.entries)
        if (!{'id', 'created_at_utc', 'name_key'}.contains(field.key))
          '${field.key.replaceAll('_', ' ')}: ${field.value}',
    ].join('\n');
  }

  Widget _version(
    String label,
    String value, {
    VersionChoice? choice,
    bool deleted = false,
  }) {
    final enabled = review.item.family == null
        ? review.details(choice ?? base) != null
        : approved;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                label,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            const SizedBox(height: 4),
            SelectableText(value),
            if (choice != null) ...[
              const SizedBox(height: 8),
              OutlinedButton(
                key: Key('keep-${choice.name}'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48),
                ),
                onPressed: enabled && draftError == null
                    ? () => _resolve(choice)
                    : null,
                child: Text(
                  deleted ? 'Keep deletion · $label' : 'Keep $label',
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _edit() {
    final start = time?.resolve(occurrence: occurrence);
    final issue = time == null
        ? 'Use YYYY-MM-DD HH:MM.'
        : time!.nonexistent
        ? CircalogStrings.missingLocalTime
        : start == null
        ? CircalogStrings.chooseOccurrence
        : entry.end != null && !start.utc.isBefore(entry.end!.utc)
        ? 'The start must be before the fixed end.'
        : null;
    final preview = start == null
        ? null
        : planStartCorrection(
            event: entry,
            newStart: start,
            interruptions: review.interruptions(review.details(base)),
          );
    return [
      Text(
        'Keep the other details from ${base == VersionChoice.local ? widget.localLabel : widget.incomingLabel}. Interruptions stay at their recorded times.',
      ),
      const SizedBox(height: 12),
      TextField(
        key: const Key('conflict-start'),
        controller: draft,
        onChanged: _changed,
        decoration: const InputDecoration(
          labelText: 'Start in local time',
          hintText: 'YYYY-MM-DD HH:MM',
        ),
      ),
      if (issue != null) Semantics(liveRegion: true, child: Text(issue)),
      if (time?.ambiguous == true)
        for (final index in [0, 1])
          OutlinedButton(
            onPressed: () => _changed(draft.text, selected: index),
            child: Text(
              '${index == 0 ? CircalogStrings.firstOccurrence : CircalogStrings.secondOccurrence} · ${GraphZone(offsetMinutes: time!.occurrences[index].offsetMinutes).label}',
            ),
          ),
      if (start != null) Text('Start ${_stamp(start)}'),
      if (entry.end != null) Text('Fixed end ${_stamp(entry.end!)}'),
      if (preview != null)
        for (final flag in preview.flags) Text(flag.message),
      if (draftError != null) ...[
        Semantics(liveRegion: true, child: Text(draftError!)),
        OutlinedButton(
          onPressed: () =>
              _changed(draft.text, selected: occurrence, retry: true),
          child: const Text('Retry saving draft'),
        ),
      ] else if (message == null &&
          review.draft != null &&
          review.draft == draft.text)
        const Text('Draft saved on this device.'),
      if (message != null) Text(message!),
      const SizedBox(height: 8),
      FilledButton(
        key: const Key('save-start'),
        onPressed: issue == null ? () => _resolve(base, start: start) : null,
        child: const Text('Save new start'),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => PopScope<bool>(
    canPop: draftError == null,
    onPopInvokedWithResult: (popped, _) {
      if (!popped && draftError != null) _confirmDiscard();
    },
    child: _comparison(),
  );

  Widget _comparison() {
    final item = review.item;
    final previous = review.previousEvent;
    final shared = item.family != null;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.maybePop(context),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: AppBar(title: const Text('Compare versions')),
          body: SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: SingleChildScrollView(
                  controller: scroll,
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (message != null)
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            message!,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                      Text(
                        item.title,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      if (shared) ...[
                        const Text(
                          'Affects everyone using this definition. Keeping a deletion archives any answers.',
                        ),
                        CheckboxListTile(
                          key: const Key('approve-shared'),
                          value: approved,
                          onChanged: (value) =>
                              setState(() => approved = value!),
                          title: const Text(
                            'Apply my choice to all diaries on this device',
                          ),
                        ),
                      ] else ...[
                        Text('Diary: ${item.owner}'),
                        Text(
                          title,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const Text(
                          'Disputed entry · excluded from settled totals until resolved.',
                        ),
                      ],
                      if (review.previousId == null)
                        const Text('No known common previous version.')
                      else
                        _version(
                          previous == null
                              ? 'Previous'
                              : 'Previous ${clockLabel(previous.start)}',
                          shared
                              ? _definition(review.previous)
                              : _entry(previous!, review.previousDetails),
                        ),
                      for (final side in VersionChoice.values)
                        _version(
                          side == VersionChoice.local
                              ? widget.localLabel
                              : widget.incomingLabel,
                          shared
                              ? _definition(
                                  review.definition(side),
                                  side == VersionChoice.local
                                      ? item.local
                                      : item.incoming,
                                )
                              : _entry(
                                  side == VersionChoice.local
                                      ? local!
                                      : incoming!,
                                  review.details(side),
                                ),
                          choice: side,
                          deleted: shared
                              ? review.definition(side) == null
                              : (side == VersionChoice.local
                                        ? local!
                                        : incoming!)
                                    .isDeleted,
                        ),
                      if (!shared &&
                          !entry.isDeleted &&
                          review.details(base) != null)
                        if (editing)
                          ..._edit()
                        else
                          OutlinedButton(
                            key: const Key('another-start'),
                            onPressed: () => setState(() {
                              editing = true;
                              _preview();
                            }),
                            child: const Text('Enter another time'),
                          ),
                      TextButton(
                        onPressed: () => Navigator.maybePop(context),
                        child: const Text('Decide later'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
