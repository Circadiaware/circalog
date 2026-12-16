import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

import '../../data/export_service.dart';
import '../../data/pairing/native_pairing.dart';
import '../../data/pairing/native_pairing_runtime.dart';
import '../../data/pairing/pairing_qr.dart';
import '../../data/pairing/pairing_runtime.dart';
import '../../data/sqlite_store.dart';
import '../../domain/ids.dart';
import '../../platform/path_provider_adapter.dart';
import '../log/log_controller.dart';
import 'conflict_screen.dart';

enum _Stage { idle, hosting, connecting, approval, linked }

/// Reachable from More → Data & devices. Enrollment is always a live native
/// Noise session followed by explicit local and peer approval before any diary
/// snapshot is queued or sent.
class PairingScreen extends StatefulWidget {
  const PairingScreen({
    super.key,
    required this.store,
    required this.controller,
    this.runtime,
  });

  final SqliteStore store;
  final LogController controller;
  final PairingRuntime? runtime;

  @override
  State<PairingScreen> createState() => _PairingScreenState();
}

class _PairingScreenState extends State<PairingScreen>
    with WidgetsBindingObserver {
  final _address = TextEditingController();
  PairingRuntime? _runtime;
  bool _opening = true;
  bool _busy = false;
  bool _confirmed = false;
  bool _hostSide = false;
  int _flow = 0;
  _Stage _stage = _Stage.idle;
  String? _offer;
  String? _error;
  String? _notice;
  String? _approvalId;
  String? _remoteOwner;
  String? _localName;
  PersonId? _localPerson;
  PairingUiSession? _session;
  List<PairingApprovalSummary> _approvals = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final injected = widget.runtime;
    if (injected != null) {
      _runtime = injected;
      _opening = false;
      _reloadApprovals();
    } else {
      unawaited(_openNativeRuntime());
    }
  }

  Future<void> _openNativeRuntime() async {
    try {
      final vault = NativePairingVault.open(await defaultPairingVaultPath());
      if (!mounted) return;
      setState(() {
        _runtime = NativePairingRuntime(store: widget.store, vault: vault);
        _opening = false;
        _reloadApprovals();
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _opening = false;
        _error = 'Pairing is unavailable here. Protected key storage or the native pairing library could not be opened.';
      });
    }
  }

  void _reloadApprovals() {
    _approvals = _runtime?.approvals() ?? const [];
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _flow++;
    _session?.close();
    unawaited(_runtime?.cancel());
    _address.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) return;
    if (_session == null && _stage == _Stage.idle) return;
    unawaited(_stop(background: true));
  }

  Future<void> _stop({required bool background}) async {
    _flow++;
    final session = _session;
    _session = null;
    session?.close();
    await _runtime?.cancel();
    if (!mounted) return;
    setState(() {
      _stage = _Stage.idle;
      _busy = false;
      _confirmed = false;
      _offer = null;
      _error = null;
      _approvalId = null;
      _localPerson = null;
      _localName = null;
      _remoteOwner = null;
      _reloadApprovals();
      _notice = background
          ? 'Pairing stopped because the app left the foreground. No diary was sent.'
          : 'Pairing cancelled. No diary was sent.';
    });
  }

  String? _currentPersonId() {
    final person = widget.controller.person;
    return person?.id.value;
  }

  Future<void> _startHost() async {
    final runtime = _runtime;
    if (runtime == null || _busy) return;
    if (_currentPersonId() == null) {
      setState(() => _error = 'Choose or create a person before pairing.');
      return;
    }
    final flow = ++_flow;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
      _offer = null;
      _stage = _Stage.hosting;
    });
    try {
      final offer = await runtime.startHosting();
      if (!mounted || flow != _flow) return;
      setState(() => _offer = '${offer.host}:${offer.port}');
      final session = await runtime.acceptHost();
      if (!mounted || flow != _flow) {
        session.close();
        return;
      }
      await _afterHandshake(session, true, flow);
    } catch (_) {
      if (!mounted || flow != _flow) return;
      setState(() {
        _busy = false;
        _stage = _Stage.idle;
        _offer = null;
        _error = 'Could not connect to the other device. No diary was sent.';
      });
    }
  }

  ({String host, int port})? _parseAddress(String raw) {
    final text = raw.trim();
    final split = text.lastIndexOf(':');
    if (split <= 0 || split == text.length - 1) return null;
    final host = text.substring(0, split);
    final port = int.tryParse(text.substring(split + 1));
    if (port == null || port < 1 || port > 65535) return null;
    return (host: host, port: port);
  }

  Future<void> _connect() async {
    final runtime = _runtime;
    if (runtime == null || _busy) return;
    final endpoint = _parseAddress(_address.text);
    if (endpoint == null) {
      setState(() => _error = 'Enter the other device address as host:port.');
      return;
    }
    if (_currentPersonId() == null) {
      setState(() => _error = 'Choose or create a person before pairing.');
      return;
    }
    final flow = ++_flow;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
      _stage = _Stage.connecting;
    });
    try {
      final session = await runtime.join(endpoint.host, endpoint.port);
      if (!mounted || flow != _flow) {
        session.close();
        return;
      }
      await _afterHandshake(session, false, flow);
    } catch (_) {
      if (!mounted || flow != _flow) return;
      setState(() {
        _busy = false;
        _stage = _Stage.idle;
        _error = 'Could not connect to the other device. No diary was sent.';
      });
    }
  }

  Future<void> _afterHandshake(
    PairingUiSession session,
    bool host,
    int flow,
  ) async {
    final person = widget.controller.person;
    if (person == null) {
      session.close();
      throw StateError('No local person is selected.');
    }
    try {
      final remoteOwner = await session.exchangeProfile(person.id.value);
      if (!mounted || flow != _flow) {
        session.close();
        return;
      }
      setState(() {
        _session = session;
        _hostSide = host;
        _localPerson = person.id;
        _localName = person.displayName;
        _remoteOwner = remoteOwner;
        _confirmed = false;
        _approvalId = null;
        _stage = _Stage.approval;
        _busy = false;
        _offer = null;
      });
    } catch (_) {
      session.close();
      rethrow;
    }
  }

  Future<void> _approve() async {
    final runtime = _runtime;
    final session = _session;
    final localPerson = _localPerson;
    final remoteOwner = _remoteOwner;
    if (runtime == null ||
        session == null ||
        localPerson == null ||
        remoteOwner == null ||
        !_confirmed ||
        _busy) {
      return;
    }
    final flow = _flow;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final approvalId = await runtime.approve(
        session,
        localPerson,
        remoteOwner,
      );
      if (!mounted || flow != _flow) return;
      setState(() {
        _busy = false;
        _approvalId = approvalId;
        _stage = _Stage.linked;
        _confirmed = false;
        _reloadApprovals();
        _notice = 'Paired. Changes stay waiting until the intended recipient confirms its durable save.';
      });
    } catch (_) {
      if (!mounted || flow != _flow) return;
      session.close();
      setState(() {
        _busy = false;
        _session = null;
        _stage = _Stage.idle;
        _approvalId = null;
        _error =
            'Approval did not complete on both devices. No diary was sent.';
      });
    }
  }

  Future<void> _sync() async {
    final runtime = _runtime;
    final session = _session;
    final approvalId = _approvalId;
    final localPerson = _localPerson;
    if (runtime == null ||
        session == null ||
        approvalId == null ||
        localPerson == null ||
        _busy) {
      return;
    }
    final flow = _flow;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final snapshot = widget.store.exports.exportSnapshot(
        ExportScope.person,
        personId: localPerson,
      );
      final acknowledged = await runtime.syncNow(
        session,
        host: _hostSide,
        approvalId: approvalId,
        snapshot: snapshot,
      );
      if (!mounted || flow != _flow) return;
      setState(() {
        _busy = false;
        _reloadApprovals();
        _notice = acknowledged
            ? 'Exchange complete. The other device confirmed its durable save.'
            : 'Not confirmed yet. Pending changes stay queued until the intended recipient confirms its save.';
      });
    } catch (_) {
      if (!mounted || flow != _flow) return;
      session.close();
      setState(() {
        _busy = false;
        _session = null;
        _stage = _Stage.idle;
        _approvalId = null;
        _reloadApprovals();
        _error = 'Exchange stopped before confirmation. Pending changes remain queued.';
      });
    }
  }

  void _unpair(String approvalId) {
    _runtime?.revoke(approvalId);
    if (_approvalId == approvalId) {
      _flow++;
      _session?.close();
      _session = null;
      _approvalId = null;
      _stage = _Stage.idle;
      _busy = false;
    }
    setState(() {
      _error = null;
      _notice = 'Unpaired on this device. Unsent changes were removed.';
      _reloadApprovals();
    });
  }

  Future<void> _reviewConflict(PairingApprovalSummary summary) async {
    final conflicts = widget.store.imports.conflicts
        .where((item) => item.owner == summary.localPerson.value)
        .toList();
    if (conflicts.isEmpty) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ConflictScreen(
          review: widget.store.imports.review(conflicts.first),
          localLabel: summary.localName,
          incomingLabel: 'Paired device',
        ),
      ),
    );
    if (!mounted) return;
    setState(_reloadApprovals);
  }

  String _received(DateTime? value) {
    if (value == null) return 'none yet';
    final local = value.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Pair a device')),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_opening) const LinearProgressIndicator(),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(_error!, key: const Key('pairing-error')),
                    ),
                  if (_notice != null)
                    Semantics(
                      liveRegion: true,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(_notice!, key: const Key('pairing-status')),
                      ),
                    ),
                  ..._body(),
                  const SizedBox(height: 16),
                  _approvalList(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _heading(String text) => Semantics(
    header: true,
    child: Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 8),
      child: Text(text, style: Theme.of(context).textTheme.titleMedium),
    ),
  );

  List<Widget> _body() {
    final person = widget.controller.person;
    final personLine = person == null
        ? 'Choose or create a person on Log before pairing.'
        : 'Pairing as ${person.displayName} on this device. Only this diary is queued.';
    if (_runtime == null && !_opening) {
      return [Text(personLine)];
    }
    if (_stage == _Stage.approval) return _approvalBody(personLine);
    if (_stage == _Stage.linked) return _linkedBody(personLine);
    return [
      Text(personLine, key: const Key('pairing-local-person')),
      const SizedBox(height: 12),
      if (_stage == _Stage.hosting && _offer != null) ...[
        _heading('Invitation open'),
        Text(
          'On the other open app choose Pair a device and enter this local address:',
        ),
        const SizedBox(height: 6),
        SelectableText(_offer!, key: const Key('pairing-offer')),
        const SizedBox(height: 8),
        const Text(
          'Both apps must remain open. No diary changes are sent until both people confirm the matching code.',
        ),
        const SizedBox(height: 12),
        OutlinedButton(
          key: const Key('pairing-cancel'),
          onPressed: () => unawaited(_stop(background: false)),
          child: const Text('Cancel pairing'),
        ),
      ] else ...[
        _heading('Start pairing'),
        const Text(
          'Both apps stay open on the same local network. No account, cloud or relay is used.',
        ),
        const SizedBox(height: 12),
        FilledButton(
          key: const Key('pairing-host'),
          onPressed: _busy || _runtime == null ? null : _startHost,
          child: const Text('Host this device'),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('pairing-address'),
          controller: _address,
          enabled: !_busy,
          decoration: const InputDecoration(
            labelText: 'Other device address',
            hintText: 'local-address:port',
          ),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          key: const Key('pairing-connect'),
          onPressed: _busy || _runtime == null ? null : _connect,
          child: const Text('Connect to host'),
        ),
        if (_stage == _Stage.connecting || _busy)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: LinearProgressIndicator(),
          ),
        if (_stage == _Stage.connecting || (_stage == _Stage.hosting))
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: OutlinedButton(
              key: const Key('pairing-cancel'),
              onPressed: () => unawaited(_stop(background: false)),
              child: const Text('Cancel pairing'),
            ),
          ),
      ],
    ];
  }

  List<Widget> _approvalBody(String personLine) {
    final session = _session!;
    final qr = pairingQr(session.handshakeHash);
    return [
      Text(personLine),
      _heading('Compare the pairing code'),
      Text(
        _hostSide
            ? 'Show this code to the intended phone. Confirm you observed the matching result on that phone, then approve here.'
            : 'Compare this full result with the other device before approving on this phone. The other device must approve too.',
        key: const Key('pairing-confirm-instruction'),
      ),
      const SizedBox(height: 12),
      Center(
        child: Semantics(
          image: true,
          label: 'Pairing result QR code',
          child: CustomPaint(
            key: const Key('pairing-qr'),
            size: const Size.square(220),
            painter: _QrPainter(qr),
          ),
        ),
      ),
      const SizedBox(height: 12),
      Text('Local owner: ${_localName ?? ''}'),
      Text('Other diary owner: ${_remoteOwner ?? ''}'),
      CheckboxListTile(
        key: const Key('pairing-confirm-code'),
        value: _confirmed,
        onChanged: _busy
            ? null
            : (value) => setState(() => _confirmed = value ?? false),
        title: Text(
          _hostSide
              ? 'I observed the matching result on the intended phone'
              : 'This phone confirmed the full result locally',
        ),
      ),
      FilledButton(
        key: const Key('pairing-approve'),
        onPressed: _confirmed && !_busy ? _approve : null,
        child: const Text('Approve this pair'),
      ),
      const SizedBox(height: 8),
      OutlinedButton(
        key: const Key('pairing-cancel'),
        onPressed: () => unawaited(_stop(background: false)),
        child: const Text('Cancel pairing'),
      ),
    ];
  }

  List<Widget> _linkedBody(String personLine) {
    final session = _session;
    return [
      Text(personLine),
      _heading('Paired'),
      const Text(
        'Both devices approved. Each change is sent over the encrypted local session and waits until its recipient confirms a durable save.',
      ),
      const SizedBox(height: 12),
      if (_busy) const LinearProgressIndicator(),
      FilledButton(
        key: const Key('pairing-sync'),
        onPressed: session != null && session.isOpen && !_busy ? _sync : null,
        child: const Text('Send and receive changes'),
      ),
      const SizedBox(height: 8),
      OutlinedButton(
        key: const Key('pairing-cancel'),
        onPressed: () => unawaited(_stop(background: false)),
        child: const Text('Stop pairing'),
      ),
    ];
  }

  Widget _approvalList() {
    if (_runtime == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(),
        _heading('Paired devices on this device'),
        if (_approvals.isEmpty)
          const Text('No paired devices yet.')
        else
          for (final summary in _approvals) ...[
            Text(
              '${summary.localName} · ${summary.active ? 'Paired' : 'Unpaired on this device'}',
              key: Key('pairing-peer-${summary.id}'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            if (summary.active) ...[
              Text(
                summary.pending > 0
                    ? 'Waiting for recipient confirmation: ${summary.pending} pending'
                    : 'No changes waiting for recipient confirmation.',
                key: Key('pairing-pending-${summary.id}'),
              ),
              Text(
                'Last receipt: ${_received(summary.lastReceipt)}',
                key: Key('pairing-receipt-${summary.id}'),
              ),
              if (_runtime!.conflictsFor(summary.localPerson) > 0) ...[
                Text(
                  'Conflicts for review: ${_runtime!.conflictsFor(summary.localPerson)}',
                  key: Key('pairing-conflict-count-${summary.id}'),
                ),
                OutlinedButton(
                  key: Key('pairing-conflicts-${summary.id}'),
                  onPressed: () => _reviewConflict(summary),
                  child: const Text('Review conflict'),
                ),
              ],
              OutlinedButton(
                key: Key('pairing-unpair-${summary.id}'),
                onPressed: () => _unpair(summary.id),
                child: const Text('Unpair'),
              ),
            ],
            const SizedBox(height: 8),
          ],
      ],
    );
  }
}

final class _QrPainter extends CustomPainter {
  const _QrPainter(this.image);
  final QrImage image;

  @override
  void paint(Canvas canvas, Size size) {
    final count = image.moduleCount;
    final cell = size.shortestSide / (count + 2);
    final background = Paint()..color = const Color(0xFFFFFFFF);
    final foreground = Paint()..color = const Color(0xFF000000);
    canvas.drawRect(Offset.zero & size, background);
    for (var row = 0; row < count; row++) {
      for (var col = 0; col < count; col++) {
        if (!image.isDark(row, col)) continue;
        canvas.drawRect(
          Rect.fromLTWH(
            (col + 1) * cell,
            (row + 1) * cell,
            cell + 0.25,
            cell + 0.25,
          ),
          foreground,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrPainter oldDelegate) =>
      oldDelegate.image != image;
}
