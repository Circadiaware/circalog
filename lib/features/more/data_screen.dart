import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/csv_export.dart';
import '../../data/export_service.dart';
import '../../data/import_service.dart';
import '../../data/legacy_import.dart';
import '../../data/pairing/pairing_runtime.dart';
import '../../data/reset_service.dart';
import '../../data/sleep_import/import.dart';
import '../../data/sleep_import/reader.dart';
import '../../data/sqlite_store.dart';
import '../../domain/clock.dart';
import '../../domain/graph_model.dart';
import '../../domain/ids.dart';
import '../../domain/person.dart';
import '../../platform/exchange_files.dart';
import '../log/log_controller.dart';
import 'conflict_screen.dart';
import 'legacy_screen.dart';
import 'pairing_screen.dart';

class DataScreen extends StatefulWidget {
  const DataScreen({
    super.key,
    required this.store,
    required this.controller,
    required this.files,
    this.pairingRuntime,
    this.onResetPairingCustody,
    this.onReset,
  });
  final SqliteStore store;
  final LogController controller;
  final ExchangeFiles files;
  final PairingRuntime? pairingRuntime;
  final Future<void> Function()? onResetPairingCustody;
  final VoidCallback? onReset;
  @override
  State<DataScreen> createState() => _DataScreenState();
}

enum _Step { home, write, owners, sleepOwner, preview, reset, differences }

class _DataScreenState extends State<DataScreen> {
  final _confirm = FocusNode();
  final _scroll = ScrollController();
  _Step _step = _Step.home;
  bool _busy = false;
  String? _notice;
  PortableSnapshot? _out;
  bool _csv = false;
  bool _hasEarlierLabels = false;
  bool _approveSharing = false;
  bool _approveRetention = false;
  ResetReview? _reset;
  final _approved = <DefinitionKey>{};
  StagedImport? _stage;
  final _owners = <PersonId, PersonId?>{};
  ImportPreview? _plan;
  LegacyReview? _legacy;
  SleepImportReview? _sleepReview;
  Uint8List? _sleepBytes;
  List<Person> _sleepPeople = const [];
  Person? _sleepDestination;
  bool _separateSleep = false;
  bool _sleepNeedsOffset = false;
  SleepFileFormat _sleepFormat = SleepFileFormat.auto;
  String _sleepName = '';
  String _sleepOffset = '';
  List<Difference> _differences = [];
  bool _hasRecovery = false;
  List<String> _records = const [];
  String _definitions = '';
  String _participants = '';
  SqliteStore get store => widget.store;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    _differences = store.imports.conflicts;
    _hasRecovery = store.imports.hasRecovery;
  }

  @override
  void dispose() {
    _plan?.cancel();
    _confirm.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _show(_Step step, [String? message]) {
    if (!mounted) return;
    if (step == _Step.write || step == _Step.preview) {
      _describe(
        step == _Step.write ? _out! : _plan!.stage.file,
        step == _Step.preview,
      );
    }
    setState(() {
      _step = step;
      _notice = message;
      if (step == _Step.home) {
        _records = const [];
        _definitions = _participants = '';
        _out = null;
        _reset = null;
        _approved.clear();
        _plan?.cancel();
        _plan = null;
        _stage = null;
        _legacy = null;
        _sleepReview = null;
        _sleepBytes = null;
        _sleepPeople = const [];
        _sleepDestination = null;
        _separateSleep = _sleepNeedsOffset = false;
        _sleepFormat = SleepFileFormat.auto;
        _sleepName = _sleepOffset = '';
        _owners.clear();
      }
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _back() {
    if (_busy) return;
    if (_step == _Step.home) {
      Navigator.of(context).pop();
    } else if (_step == _Step.differences) {
      _show(_Step.home);
    } else if (_step == _Step.write && _reset != null) {
      _out = null;
      _show(_Step.reset);
    } else {
      _show(_Step.home, 'Cancelled. No changes were made.');
    }
  }

  Future<void> _run(Future<void> Function() task) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      await task();
    } on ReviewRequired catch (error) {
      _show(_step == _Step.owners ? _Step.owners : _Step.home, error.message);
    } on FormatException catch (error) {
      _show(_Step.home, error.message);
    } on MissingPluginException {
      _show(
        _Step.home,
        'File selection is unavailable here. Try another installation.',
      );
    } catch (_) {
      if (_step == _Step.write) {
        _show(
          _Step.write,
          'Save could not be verified. Check the destination and choose a new local file.',
        );
      } else {
        _show(
          _Step.home,
          'Could not complete the request. Check the diary and storage, then review again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _export(ExportScope scope, {bool csv = false}) => _run(() async {
    _csv = csv;
    _out = store.exports.exportSnapshot(
      scope,
      preview: true,
      personId: scope == ExportScope.person
          ? widget.controller.person!.id
          : null,
    );
    _show(_Step.write);
  });

  void _write() => _run(() async {
    final snapshot = _out!;
    final path = await widget.files.save(
      _csv ? 'csv' : 'sqlite',
      _csv ? analysisCsv(snapshot) : snapshot.bytes,
    );
    if (!mounted) return;
    if (path == null) {
      _show(_Step.write, 'Save cancelled. Choose a destination to try again.');
      return;
    }
    if (!_csv && snapshot.scope != ExportScope.definitions) {
      final review = _reset;
      if (review == null) {
        store.exports.recordIssued(snapshot);
      } else {
        review.recordBackup(snapshot);
      }
    }
    _out = null;
    _show(
      _reset == null ? _Step.home : _Step.reset,
      'Verified ${_csv ? 'CSV' : 'backup'}: $path',
    );
  });

  void _open({bool recovery = false}) => _run(() async {
    final bytes = recovery
        ? store.imports.recovery?.bytes
        : await widget.files.open();
    if (!mounted) return;
    if (bytes == null) {
      _show(_Step.home, 'Open cancelled. No changes were made.');
      return;
    }
    _stage = store.imports.stage(bytes);
    _owners.clear();
    if (_stage!.owners.isEmpty) {
      _preview();
    } else {
      _show(_Step.owners);
    }
  });

  void _preview() {
    _plan = _stage!.importPreview(_owners);
    _show(_Step.preview);
  }

  void _openSleep() => _run(() async {
    final bytes = await widget.files.open();
    if (!mounted) return;
    if (bytes == null) {
      _show(_Step.home, 'Open cancelled. No changes were made.');
      return;
    }
    if (bytes.isEmpty || bytes.length > maxSleepImportBytes) {
      throw const FormatException(
        'Choose a non-empty sleep file up to 16 MiB.',
      );
    }
    final owners = await store.people();
    if (!mounted) return;
    _sleepBytes = bytes;
    _sleepPeople = owners;
    _show(_Step.sleepOwner);
  });

  void _previewSleep() => _run(() async {
    try {
      final destination = _separateSleep
          ? Person(id: PersonId(newId()), displayName: _sleepName.trim())
          : _sleepDestination!;
      final offset = _sleepNeedsOffset ? _parseOffset(_sleepOffset) : null;
      final diary = await compute(_decodeSleep, (
        bytes: _sleepBytes!,
        format: _sleepFormat,
        offset: offset,
      ), debugLabel: 'sleep-file-reader');
      if (!mounted) return;
      final review = store.sleepImport.preview(
        diary,
        destination,
        newPerson: _separateSleep,
      );
      _sleepDestination = destination;
      _sleepReview = review;
      _plan = review.plan;
      _stage = review.plan.stage;
      _show(_Step.preview);
    } on SleepOffsetRequired {
      if (!mounted) return;
      _sleepNeedsOffset = true;
      _show(
        _Step.sleepOwner,
        'The source records clock times without an offset. Enter the offset used when they were recorded.',
      );
    } on FormatException catch (error) {
      _show(_Step.sleepOwner, error.message);
    } on ReviewRequired catch (error) {
      _show(_Step.sleepOwner, error.message);
    }
  });

  void _apply() => _run(() async {
    final counts = _plan!.counts;
    final destination = _sleepReview == null ? null : _sleepDestination;
    _plan!.importApply();
    _show(
      _Step.home,
      counts.hasChanges
          ? '${destination == null ? 'Imported' : 'Imported into ${destination.displayName}'}. ${counts.conflicts} new conflicts for review.'
          : 'Already present. No changes were made.',
    );
    if (counts.hasChanges) {
      _reload();
      await widget.controller.refreshAfterExchange();
    }
  });

  void _request(ResetRequest request) => _run(() async {
    _reset = store.reset.review(request);
    _approved.clear();
    _approveRetention = false;
    _show(_Step.reset);
  });

  void _erase() => _run(() async {
    final review = _reset!;
    review.confirm(approved: _approved, approveHistory: _approveRetention);
    final request = review.request;
    var message =
        'Local reset complete. Other devices and saved files are unchanged.';
    if (!store.pairing.hasActiveApprovals) {
      try {
        final runtime = widget.pairingRuntime;
        if (runtime != null) {
          await runtime.clearLocalReset();
        } else if (widget.onResetPairingCustody != null) {
          await widget.onResetPairingCustody!();
        }
      } catch (_) {
        message = 'Local reset complete, but the protected pairing identity could not be removed. Protected key storage should be checked before pairing again.';
      }
    }
    _show(_Step.home, message);
    _reload();
    await widget.controller.refreshAfterExchange(reset: request);
    if (mounted) widget.onReset?.call();
  });

  Future<void> _convert() async {
    final report = await Navigator.of(context).push<LegacyReview>(
      MaterialPageRoute(
        builder: (_) =>
            LegacyScreen(store: store, person: widget.controller.person!),
      ),
    );
    if (!mounted || report == null) return;
    _legacy = report;
    _plan = report.importPlan;
    _stage = _plan!.stage;
    _show(_Step.preview);
  }

  @override
  Widget build(BuildContext context) {
    final title = switch (_step) {
      _Step.home => 'Data & devices',
      _Step.write => _csv ? 'Review CSV' : 'Review backup',
      _Step.owners => 'Choose each owner',
      _Step.sleepOwner => 'Import a sleep diary',
      _Step.preview => 'Review import',
      _Step.reset => 'Review local reset',
      _Step.differences => 'Review conflicts',
    };
    return PopScope(
      canPop: !_busy && _step == _Step.home,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _back();
      },
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): _back},
        child: Focus(
          autofocus: true,
          child: Scaffold(
            appBar: AppBar(
              leading: BackButton(onPressed: _back),
              title: Text(title),
            ),
            body: SafeArea(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: SingleChildScrollView(
                    controller: _scroll,
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_notice != null)
                          Semantics(
                            liveRegion: true,
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 16),
                              child: Text(
                                _notice!,
                                key: const Key('data-status'),
                              ),
                            ),
                          ),
                        if (_busy) const LinearProgressIndicator(),
                        ...switch (_step) {
                          _Step.home => _home(),
                          _Step.write => _writeReview(),
                          _Step.owners => _ownerReview(),
                          _Step.sleepOwner => _sleepOwnerReview(),
                          _Step.preview => _importReview(),
                          _Step.reset => _resetReview(),
                          _Step.differences => _versions(_differences),
                        },
                        if (_step != _Step.home)
                          _action(
                            'cancel-review',
                            _step == _Step.differences ? 'Done' : 'Cancel',
                            _back,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _heading(String label) => Semantics(
    header: true,
    child: Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 8),
      child: Text(label, style: Theme.of(context).textTheme.titleMedium),
    ),
  );

  Widget _action(
    String key,
    String label,
    VoidCallback? onTap, {
    bool primary = false,
    bool chosen = false,
  }) {
    final enabled = _busy ? null : onTap;
    final child = Text(label, textAlign: TextAlign.center);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: primary
          ? FilledButton(
              key: Key(key),
              focusNode: _confirm,
              onPressed: enabled,
              child: child,
            )
          : OutlinedButton(
              key: Key(key),
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: enabled,
              child: chosen
                  ? Text('✓ $label', textAlign: TextAlign.center)
                  : child,
            ),
    );
  }

  List<Widget> _home() {
    final person = widget.controller.person;
    return [
      if (person != null) _heading('Current diary: ${_name(person)}'),
      const Text(
        'Choose local storage. Anyone with the file can read it. No device connection is needed.',
      ),
      _heading('Pair devices'),
      _action(
        'data-pairing',
        'Pair a device',
        () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => PairingScreen(
              store: store,
              controller: widget.controller,
              runtime: widget.pairingRuntime,
            ),
          ),
        ),
      ),
      const Text(
        'Pair another open app on the same local network to exchange encrypted changes.',
      ),
      _heading('Back up or share'),
      if (person != null)
        _action(
          'export-person',
          'Back up ${person.displayName} only',
          () => _export(ExportScope.person),
        ),
      _action(
        'export-household',
        'Back up whole household',
        () => _export(ExportScope.household),
      ),
      _action(
        'export-definitions',
        'Share definitions only',
        () => _export(ExportScope.definitions),
      ),
      _heading('Import and recovery'),
      _action('open-file', 'Open a Circalog file', _open),
      _action('open-sleep-file', 'Import a sleep diary', _openSleep),
      if (_hasRecovery) ...[
        const Text(
          'The latest pre-import snapshot can be saved separately or reviewed for merging. It does not undo later edits.',
        ),
        _action(
          'review-recovery',
          'Review recovery copy',
          () => _open(recovery: true),
        ),
        _action(
          'save-recovery',
          'Save recovery copy',
          () => _run(() async {
            _out = store.imports.recovery!;
            _csv = false;
            _show(_Step.write);
          }),
        ),
      ],
      if (_differences.isNotEmpty)
        _action(
          'differences',
          'Review ${_differences.length} ${_differences.length == 1 ? 'conflict' : 'conflicts'}',
          () => _show(_Step.differences),
        ),
      if (person != null)
        _action('convert-legacy', 'Convert a legacy entry', _convert),
      _heading('Analysis'),
      const Text('CSV includes definitions. Use a backup to restore a diary.'),
      if (person != null)
        _action(
          'csv-person',
          'CSV for ${person.displayName} only',
          () => _export(ExportScope.person, csv: true),
        ),
      _action(
        'csv-household',
        'CSV for whole household',
        () => _export(ExportScope.household, csv: true),
      ),
      _heading('Reset on this device'),
      if (person != null)
        _action(
          'reset-person',
          'Reset this participant on this device: ${person.displayName}',
          () => _request(ResetPersonOnDevice(person.id)),
        ),
      _action(
        'reset-all',
        'Full local reset',
        () => _request(const FullLocalReset()),
      ),
    ];
  }

  String _name(Person person) => '${person.displayName} · ${person.id.value}';

  // Read once per review, never once per frame. Earlier names can themselves contain personal information.
  void _describe(PortableSnapshot file, bool preview) {
    file.read((db) {
      _participants = db
          .select('SELECT * FROM persons')
          .map((p) => '${p['display_name']} · ${p['id']}')
          .join('\n');
      final labels = <String>{};
      _hasEarlierLabels = false;
      _approveSharing = false;
      for (final row in db.select(
        'SELECT state,snapshot_json FROM definition_revisions WHERE snapshot_json IS NOT NULL',
      )) {
        if (!preview && _csv && row['state'] != 'head') continue;
        if (row['state'] != 'head') _hasEarlierLabels = true;
        labels.add(revisionLabel(row));
      }
      _definitions = labels.isEmpty ? 'No definitions' : labels.join(' · ');
      if (!preview) return;
      _records = db
          .select('''
        SELECT e.*,t.name,t.kind,p.display_name FROM events e
        JOIN event_types t ON t.id=e.type_id JOIN persons p ON p.id=e.person_id
        ORDER BY e.start_utc DESC, e.id
      ''')
          .map((row) {
            final offset = row['start_offset_minutes'] as int;
            final local = DateTime.parse(row['start_utc'] as String)
                .add(Duration(minutes: offset));
            final state = row['deleted_at_utc'] != null
                ? ' · deleted'
                : row['end_utc'] == null && row['kind'] == 'interval'
                ? ' · open'
                : '';
            final action = _plan!.restored.contains(row['id'])
                ? ' · Restore deleted entry'
                : '';
            return '${row['display_name']} · ${row['person_id']} · ${row['name']} · ${local.toIso8601String().substring(0, 16).replaceFirst('T', ' ')} (UTC${offset < 0 ? '-' : '+'}${offset.abs() ~/ 60}:${(offset.abs() % 60).toString().padLeft(2, '0')})$state$action';
          })
          .toList();
    });
  }

  List<Widget> _writeReview() {
    final file = _out!;
    return [
      _heading(switch (file.scope) {
        ExportScope.household => 'Whole household',
        ExportScope.person => 'One person',
        ExportScope.definitions => 'Definitions only',
      }),
      if (_participants.isNotEmpty) Text(_participants),
      Text(
        '${file.counts['events']} entries · ${file.counts['light_observations']} light observations',
      ),
      _heading('Check these shared definitions'),
      Text(_definitions),
      Text(
        _csv ? 'Analysis only. Includes notes, answers and deleted entries.' : 'Includes relevant revision history, earlier labels and deleted entries.',
      ),
      const Text(
        'Continue only if this information is approved for the destination. Choose a local folder or a new document.',
      ),
      if (_hasEarlierLabels)
        CheckboxListTile(
          key: const Key('approve-sharing'),
          title: const Text(
            'I approve sharing the earlier and alternative labels shown above.',
          ),
          value: _approveSharing,
          onChanged: _busy
              ? null
              : (value) => setState(() => _approveSharing = value!),
        ),
      _action(
        'write-file',
        'Choose destination and save',
        _hasEarlierLabels && !_approveSharing ? null : _write,
        primary: true,
      ),
    ];
  }

  List<Widget> _ownerReview() {
    final stage = _stage!;
    return [
      const Text('Check the name and ID. Profiles are never combined by name.'),
      for (final owner in stage.owners) ...[
        _heading('From file: ${_name(owner)}'),
        if (!stage.localPeople.any((p) => p.id == owner.id))
          _action(
            'separate-${owner.id.value}',
            'Keep separate as ${owner.displayName}',
            () => setState(() => _owners[owner.id] = null),
            chosen: _owners.containsKey(owner.id) && _owners[owner.id] == null,
          ),
        for (final person in stage.localPeople)
          _action(
            'map-${owner.id.value}-${person.id.value}',
            'Use ${_name(person)}',
            () => setState(() => _owners[owner.id] = person.id),
            chosen: _owners[owner.id] == person.id,
          ),
      ],
      _action(
        'preview-import',
        'Preview changes',
        _owners.length == stage.owners.length
            ? () => _run(() async => _preview())
            : null,
        primary: true,
      ),
    ];
  }

  List<Widget> _sleepOwnerReview() => [
    const Text(
      'Choose whose records are in this file. Import one person per file. '
      'The file is read on this device.',
    ),
    _heading('Destination diary'),
    for (final person in _sleepPeople)
      _action(
        'sleep-owner-${person.id.value}',
        'Use ${_name(person)}',
        () => setState(() {
          _sleepDestination = person;
          _separateSleep = false;
        }),
        chosen: !_separateSleep && _sleepDestination?.id == person.id,
      ),
    _action(
      'sleep-owner-separate',
      'Create a separate diary',
      () => setState(() => _separateSleep = true),
      chosen: _separateSleep,
    ),
    if (_separateSleep)
      TextFormField(
        initialValue: _sleepName,
        enabled: !_busy,
        maxLength: 120,
        onChanged: (value) => setState(() => _sleepName = value),
        decoration: const InputDecoration(labelText: 'Name for the new diary'),
      ),
    const SizedBox(height: 12),
    DropdownButtonFormField<SleepFileFormat>(
      initialValue: _sleepFormat,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'File format'),
      items: [
        for (final format in SleepFileFormat.values)
          DropdownMenuItem(value: format, child: Text(format.label)),
      ],
      onChanged: _busy
          ? null
          : (format) => setState(() {
              _sleepFormat = format!;
              _sleepNeedsOffset = false;
              _sleepOffset = '';
            }),
    ),
    if (_sleepNeedsOffset)
      TextFormField(
        key: const Key('sleep-source-offset'),
        initialValue: _sleepOffset,
        enabled: !_busy,
        autocorrect: false,
        onChanged: (value) => setState(() => _sleepOffset = value),
        decoration: const InputDecoration(
          labelText: 'Source UTC offset',
          hintText: '+02:00 or -05:00',
        ),
      ),
    _action(
      'preview-sleep-import',
      'Preview sleep import',
      (_separateSleep
                  ? _sleepName.trim().isNotEmpty
                  : _sleepDestination != null) &&
              (!_sleepNeedsOffset || _sleepOffset.trim().isNotEmpty)
          ? _previewSleep
          : null,
      primary: true,
    ),
  ];

  List<Widget> _importReview() {
    final plan = _plan!, c = plan.counts, stage = plan.stage;
    return [
      if (_sleepReview case final review?) ...[
        _heading(review.format.label),
        Text(
          '${stage.file.counts['events']} entries ready to review · '
          '${review.skipped} skipped · ${review.repeatedInFile} repeated within this file.',
        ),
        const Text(
          'Source details include original tags, ratings and any supported source measurements. '
          'They stay with the entry. Entries from different sources are kept separate.',
        ),
        for (final warning in review.warnings) Text(warning),
      ] else
        Text(
          'Verified file v${stage.file.fileVersion} · ${stage.file.counts['events']} entries',
        ),
      for (final owner in stage.owners)
        Text(
          '${_name(owner)} → ${stage.localPeople.where((p) => p.id.value == plan.mapping[owner.id.value]).map(_name).firstOrNull ?? 'separate new profile'}',
        ),
      _heading('Definitions in the file'),
      Text(_definitions),
      if (_records.isNotEmpty) ...[
        _heading('Entries in the file'),
        if (_records.length <= 5)
          for (final record in _records) Text(record)
        else
          SizedBox(
            height: 210,
            child: ListView.builder(
              primary: false,
              itemCount: _records.length,
              itemBuilder: (_, index) => ListTile(title: Text(_records[index])),
            ),
          ),
      ],
      if (_legacy case final report?) ...[
        _heading('Conversion'),
        Text(
          '${report.matched} matched · ${report.uncertain} uncertain · ${report.lost} skipped entries',
        ),
        for (final gap in report.placements) Text(gap),
        for (final issue in report.issues) Text(issue),
      ],
      _heading('Changes on this device'),
      if (plan.restored.isNotEmpty)
        Text(
          'Previously deleted entries to restore: ${plan.restored.length}. The file contains a decision to keep them.',
        ),
      if (c.newQuestionLinks > 0)
        Text('${c.newQuestionLinks} new shared question links'),
      Text(
        'People: ${c.newOwners} new\nEntries: ${c.newEvents} new · ${c.updatedEvents} updated\nDefinitions: ${c.newDefinitions} new · ${c.updatedDefinitions} updated\nLight readings: ${c.newObservations} new · Session links: ${c.newLinks} new\n${c.newVersions} new revisions · ${c.newOperations} operation receipts\n${c.conflicts} new conflicts',
      ),
      for (final warning in stage.warnings) Text(warning),
      ..._versions(plan.differences),
      if (c.hasChanges) ...[
        const Text(
          'A recovery copy will replace the previous pre-import copy. Existing conflicts stay separate.',
        ),
        _action('confirm-import', 'Confirm import', _apply, primary: true),
      ] else ...[
        const Text('Already present. No changes needed.'),
        _action('confirm-import', 'Done', _apply, primary: true),
      ],
    ];
  }

  void _compare(Difference item) => _run(() async {
    final review = store.imports.review(item);
    final start = review.localEvent?.start;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ConflictScreen(
          review: review,
          zone: start == null || widget.controller.clock is SystemClock
              ? null
              : GraphZone(
                  offsetMinutes: start.offsetMinutes,
                  zoneName: start.zoneName,
                ),
        ),
      ),
    );
    if (!mounted) return;
    _reload();
    if (saved == true) {
      _show(
        _differences.isEmpty ? _Step.home : _Step.differences,
        'Resolution saved. Both versions remain in history.',
      );
      await widget.controller.refreshAfterExchange();
    } else {
      _show(_differences.isEmpty ? _Step.home : _Step.differences);
    }
  });

  List<Widget> _versions(List<Difference> items) => [
    if (items.isNotEmpty)
      Text(
        _step == _Step.differences
            ? 'Select a conflict to compare both versions. Disputed entries are excluded from settled totals.'
            : 'Import keeps both versions. Review conflicts after importing to choose which to keep.',
      ),
    for (final item in items)
      if (_step == _Step.differences)
        ListTile(
          key: ValueKey(item.incomingId),
          title: Text(item.title),
          subtitle: Text(conflictSummary(item)),
          trailing: const Icon(Icons.chevron_right),
          onTap: _busy ? null : () => _compare(item),
        )
      else
        ExpansionTile(
          title: Text(item.title),
          children: [
            _heading('On this device'),
            SelectableText(item.local),
            _heading('From file'),
            SelectableText(item.incoming),
          ],
        ),
  ];

  List<Widget> _resetReview() {
    final review = _reset!, person = review.person;
    final full = person == null;
    return [
      _heading(
        full
            ? 'Remove everyone from this device?'
            : 'Reset ${_name(person)} on this device?',
      ),
      if (full)
        for (final p in review.people) Text(_name(p)),
      Text(
        full
            ? 'Removes every diary, custom definition, local setting, pairing and recovery copy. A new diary starts with the standard buttons.'
            : 'Removes this person’s entries, drafts, saved views, retry queue, pairing links and recovery data. Starts a fresh profile. Other diaries and definitions they use remain.',
      ),
      const Text(
        'Any unsent changes will be lost. This cannot be undone. It does not erase other devices or previously shared files.',
      ),
      _action(
        'reset-backup',
        'Save a separate backup first',
        () => _run(() async {
          _out = review.backup();
          _csv = false;
          _show(_Step.write);
        }),
      ),
      if (review.retained.isNotEmpty || review.historical.isNotEmpty) ...[
        _heading('Shared definitions that will stay'),
        const Text(
          'Other diaries or their recovery copy need these definitions. Confirm only if the labels are safe to keep on this device. Otherwise cancel the reset.',
        ),
        Text([...review.retained, ...review.historical].join('\n')),
        if (review.historical.isNotEmpty)
          CheckboxListTile(
            key: const Key('approve-retention'),
            title: const Text(
              'I approve keeping the earlier and alternative labels shown above.',
            ),
            value: _approveRetention,
            onChanged: _busy
                ? null
                : (value) => setState(() => _approveRetention = value!),
          ),
      ],
      if (review.optional.isNotEmpty) ...[
        _heading('Keep approved, non-personal definitions'),
        const Text('Unchecked custom definitions below will be removed.'),
        for (final entry in review.optional.entries)
          CheckboxListTile(
            title: Text(entry.value),
            value: _approved.contains(entry.key),
            onChanged: _busy
                ? null
                : (value) => setState(() {
                    if (value == true) {
                      _approved.add(entry.key);
                    } else {
                      _approved.remove(entry.key);
                    }
                  }),
          ),
      ],
      _action(
        'confirm-reset',
        full
            ? 'Confirm full local reset'
            : 'Confirm reset for ${_name(person)}',
        review.historical.isNotEmpty && !_approveRetention ? null : _erase,
        primary: true,
      ),
    ];
  }
}

typedef _SleepBytes = ({Uint8List bytes, SleepFileFormat format, int? offset});

SleepDiaryRead _decodeSleep(_SleepBytes input) => readSleepDiary(
  input.bytes,
  format: input.format,
  offsetMinutes: input.offset,
);

int _parseOffset(String input) {
  final match = RegExp(r'^([+-])(\d{2}):(\d{2})$').firstMatch(input.trim());
  if (match != null) {
    final hour = int.parse(match[2]!);
    final minute = int.parse(match[3]!);
    final total = hour * 60 + minute;
    if (minute < 60 && total <= 840) return match[1] == '-' ? -total : total;
  }
  throw const FormatException(
    'Enter a UTC offset such as +02:00, -05:00 or +00:00.',
  );
}
