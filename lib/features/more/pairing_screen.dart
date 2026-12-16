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
import '../../platform/pairing_qr_scanner.dart';
import '../../platform/path_provider_adapter.dart';
import '../log/log_controller.dart';
import 'conflict_screen.dart';

enum _Stage { idle, hosting, connecting, approval, linked }

enum _ScanResult {
  none,
  matched,
  mismatch,
  cancelled,
  invalid,
  denied,
  unavailable,
  error,
}

/// Reachable from More → Data & devices. Enrollment is always a live native
/// Noise session followed by explicit local and peer approval before any diary
/// snapshot is queued or sent.
class PairingScreen extends StatefulWidget {
  const PairingScreen({
    super.key,
    required this.store,
    required this.controller,
    this.runtime,
    this.scanner = const PlatformPairingQrScanner(),
  });

  final SqliteStore store;
  final LogController controller;
  final PairingRuntime? runtime;
  final PairingQrScanner scanner;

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
  bool _scanning = false;
  _ScanResult _scan = _ScanResult.none;
  int _flow = 0;
  _Stage _stage = _Stage.idle;
  String? _offer;
  String? _error;
  String? _notice;
  String? _approvalId;
  String? _resumeApprovalId;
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
    // Opening the app-owned camera scan Activity and the system camera
    // permission dialog pause/inactivate MainActivity while the scanner call
    // is pending. Keep the live session alive across those owned transitions;
    // a cancelled scan still refuses, and genuine backgrounding after the scan
    // returns is handled below.
    if (_scanning) return;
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
      _scanning = false;
      _scan = _ScanResult.none;
      _offer = null;
      _error = null;
      _approvalId = null;
      _resumeApprovalId = null;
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

  Future<void> _startHost({String? approvalId}) async {
    final runtime = _runtime;
    if (runtime == null || _busy) return;
    if (approvalId == null && _currentPersonId() == null) {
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
      final offer = await runtime.startHosting(approvalId: approvalId);
      if (!mounted || flow != _flow) return;
      setState(() => _offer = '${offer.host}:${offer.port}');
      final session = await runtime.acceptHost();
      if (!mounted || flow != _flow) {
        session.close();
        return;
      }
      if (approvalId == null) {
        await _afterHandshake(session, true, flow);
      } else {
        await _afterResume(session, true, approvalId, flow);
      }
    } catch (_) {
      if (!mounted || flow != _flow) return;
      setState(() {
        _busy = false;
        _stage = _Stage.idle;
        _offer = null;
        _error = approvalId == null
            ? 'Could not connect to the other device. No diary was sent.'
            : 'Could not reconnect to the paired device. The saved pin, owner mapping or approval may no longer match. No diary was sent.';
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
    final approvalId = _resumeApprovalId;
    if (approvalId == null && _currentPersonId() == null) {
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
      final session = await runtime.join(
        endpoint.host,
        endpoint.port,
        approvalId: approvalId,
      );
      if (!mounted || flow != _flow) {
        session.close();
        return;
      }
      if (approvalId == null) {
        await _afterHandshake(session, false, flow);
      } else {
        await _afterResume(session, false, approvalId, flow);
      }
    } catch (_) {
      if (!mounted || flow != _flow) return;
      setState(() {
        _busy = false;
        _stage = _Stage.idle;
        _error = approvalId == null
            ? 'Could not connect to the other device. No diary was sent.'
            : 'Could not reconnect to the paired device. The saved pin, owner mapping or approval may no longer match. No diary was sent.';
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
        _scanning = false;
        _scan = _ScanResult.none;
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

  Future<void> _afterResume(
    PairingUiSession session,
    bool host,
    String approvalId,
    int flow,
  ) async {
    PairingApprovalSummary? found;
    for (final item in _runtime!.approvals()) {
      if (item.id == approvalId && item.active) {
        found = item;
        break;
      }
    }
    final summary = found;
    if (summary == null) {
      session.close();
      throw StateError('The paired approval is no longer active.');
    }
    try {
      final remoteOwner = await session.exchangeProfile(
        summary.localPerson.value,
      );
      if (!mounted || flow != _flow) {
        session.close();
        return;
      }
      if (!session.isOpen ||
          session.approvalId != approvalId ||
          remoteOwner != summary.remoteOwner) {
        throw StateError('The paired owner mapping no longer matches.');
      }
      setState(() {
        _session = session;
        _hostSide = host;
        _localPerson = summary.localPerson;
        _localName = summary.localName;
        _remoteOwner = summary.remoteOwner;
        _approvalId = approvalId;
        _resumeApprovalId = null;
        _confirmed = false;
        _scanning = false;
        _scan = _ScanResult.none;
        _stage = _Stage.linked;
        _busy = false;
        _offer = null;
        _error = null;
        _reloadApprovals();
        _notice =
            'Reconnected to ${summary.localName}. Pending changes can be retried and receipts stay tied to the existing approval.';
      });
    } catch (_) {
      session.close();
      rethrow;
    }
  }

  Future<void> _scanCode() async {
    final session = _session;
    if (session == null || _hostSide || _scanning || _busy || !session.isOpen) {
      return;
    }
    final flow = _flow;
    setState(() {
      _scanning = true;
      _scan = _ScanResult.none;
      _error = null;
    });
    _ScanResult? next;
    try {
      final result = await widget.scanner.scan();
      if (!mounted || flow != _flow || _session != session) return;
      if (!session.isOpen) {
        setState(() {
          _scanning = false;
          _scan = _ScanResult.none;
        });
        return;
      }
      switch (result.status) {
        case PairingQrScanStatus.scanned:
          final bytes = result.bytes;
          if (bytes == null || bytes.length != 32) {
            next = _ScanResult.invalid;
          } else {
            final own = session.handshakeHash;
            var difference = 0;
            for (var index = 0; index < 32; index++) {
              difference |= bytes[index] ^ own[index];
            }
            next = difference == 0 ? _ScanResult.matched : _ScanResult.mismatch;
          }
        case PairingQrScanStatus.cancelled:
          next = _ScanResult.cancelled;
        case PairingQrScanStatus.invalid:
          next = _ScanResult.invalid;
        case PairingQrScanStatus.denied:
          next = _ScanResult.denied;
        case PairingQrScanStatus.unavailable:
          next = _ScanResult.unavailable;
        case PairingQrScanStatus.error:
          next = _ScanResult.error;
      }
      setState(() {
        _scanning = false;
        _scan = next!;
      });
    } catch (_) {
      if (!mounted || flow != _flow) return;
      setState(() {
        _scanning = false;
        _scan = _ScanResult.error;
      });
    }
  }

  Future<void> _approve() async {
    final runtime = _runtime;
    final session = _session;
    final localPerson = _localPerson;
    final remoteOwner = _remoteOwner;
    final localReady = _hostSide ? _confirmed : _scan == _ScanResult.matched;
    if (runtime == null ||
        session == null ||
        localPerson == null ||
        remoteOwner == null ||
        !localReady ||
        !session.isOpen ||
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
        _scanning = false;
        _scan = _ScanResult.none;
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
        _confirmed = false;
        _scanning = false;
        _scan = _ScanResult.none;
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
        _confirmed = false;
        _scanning = false;
        _scan = _ScanResult.none;
        _reloadApprovals();
        _error = 'Exchange stopped before confirmation. Pending changes remain queued.';
      });
    }
  }

  Future<void> _unpair(String approvalId) async {
    final runtime = _runtime;
    if (runtime == null) return;
    Object? failure;
    try {
      await runtime.revoke(approvalId);
    } catch (error) {
      failure = error;
    }
    if (_approvalId == approvalId) {
      _flow++;
      _session?.close();
      _session = null;
      _approvalId = null;
      _resumeApprovalId = null;
      _stage = _Stage.idle;
      _busy = false;
      _confirmed = false;
      _scanning = false;
      _scan = _ScanResult.none;
    }
    if (!mounted) return;
    setState(() {
      _error = failure == null ? null : 'Unpair could not complete cleanly. Check the paired device status and protected key storage before retrying.';
      _notice = failure == null
          ? 'Unpaired on this device. Unsent changes were removed.'
          : null;
      _reloadApprovals();
    });
  }

  void _beginReconnect(PairingApprovalSummary summary) {
    if (_busy || !summary.active) return;
    _flow++;
    _session?.close();
    _session = null;
    unawaited(_runtime?.cancel());
    setState(() {
      _resumeApprovalId = summary.id;
      _stage = _Stage.idle;
      _busy = false;
      _confirmed = false;
      _scanning = false;
      _scan = _ScanResult.none;
      _offer = null;
      _error = null;
      _notice = null;
      _approvalId = null;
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
    if (_resumeApprovalId != null) return _reconnectBody(personLine);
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
          onPressed: _busy || _runtime == null
              ? null
              : () => unawaited(_startHost()),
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

  List<Widget> _reconnectBody(String personLine) {
    final approvalId = _resumeApprovalId!;
    PairingApprovalSummary? selected;
    for (final summary in _approvals) {
      if (summary.id == approvalId && summary.active) {
        selected = summary;
        break;
      }
    }
    if (selected == null) {
      return [
        Text(personLine, key: const Key('pairing-local-person')),
        _heading('Reconnect paired device'),
        const Text('The selected paired device is no longer active.'),
        OutlinedButton(
          key: const Key('pairing-reconnect-cancel'),
          onPressed: _busy ? null : () => unawaited(_stop(background: false)),
          child: const Text('Cancel reconnect'),
        ),
      ];
    }
    if (_stage == _Stage.hosting && _offer != null) {
      return [
        Text(personLine, key: const Key('pairing-local-person')),
        _heading('Reconnect invitation open'),
        Text(
          'On the other open app choose Reconnect for ${selected.localName} and enter this local address:',
        ),
        const SizedBox(height: 6),
        SelectableText(_offer!, key: const Key('pairing-offer')),
        const SizedBox(height: 8),
        const Text(
          'The saved pin and existing approval are verified before any pending change is retried. No new QR code is created.',
        ),
        const SizedBox(height: 12),
        OutlinedButton(
          key: const Key('pairing-cancel'),
          onPressed: _busy ? null : () => unawaited(_stop(background: false)),
          child: const Text('Cancel reconnect'),
        ),
      ];
    }
    return [
      Text(personLine, key: const Key('pairing-local-person')),
      _heading('Reconnect paired device'),
      Text(
        '${selected.localName} · ${selected.remoteOwner}',
        key: const Key('pairing-reconnect-summary'),
      ),
      const Text(
        'Resume the existing approval with its saved pin. No new QR or approval is created, and pending changes keep their identity until the intended recipient confirms a durable save.',
      ),
      const SizedBox(height: 12),
      FilledButton(
        key: const Key('pairing-reconnect-host'),
        onPressed: _busy || _runtime == null
            ? null
            : () => unawaited(_startHost(approvalId: approvalId)),
        child: const Text('Wait for paired device'),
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
        child: const Text('Reconnect to host'),
      ),
      if (_busy)
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: LinearProgressIndicator(),
        ),
      const SizedBox(height: 8),
      OutlinedButton(
        key: const Key('pairing-reconnect-cancel'),
        onPressed: _busy ? null : () => unawaited(_stop(background: false)),
        child: const Text('Cancel reconnect'),
      ),
    ];
  }

  List<Widget> _approvalBody(String personLine) {
    final session = _session!;
    return [
      Text(personLine),
      _heading('Compare the pairing code'),
      if (_hostSide)
        ..._hostApproval(session)
      else
        ..._phoneScanApproval(session),
    ];
  }

  List<Widget> _hostApproval(PairingUiSession session) {
    final qr = pairingQr(session.handshakeHash);
    return [
      const Text(
        'Show this code to the intended phone. On that phone scan it and confirm its fresh local match. Confirm you observed the matching result on that phone before approving here.',
        key: Key('pairing-confirm-instruction'),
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
        title: const Text(
          'I observed the matching result on the intended phone',
        ),
      ),
      FilledButton(
        key: const Key('pairing-approve'),
        onPressed: _confirmed && session.isOpen && !_busy ? _approve : null,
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

  List<Widget> _phoneScanApproval(PairingUiSession session) {
    final matched = _scan == _ScanResult.matched && session.isOpen;
    final message = switch (_scan) {
      _ScanResult.none => 'Scan the full QR code shown on the laptop.',
      _ScanResult.matched => 'Full pairing code matched on this phone. The laptop operator must observe this fresh result too.',
      _ScanResult.mismatch =>
        'The scanned code did not match this live session. It is not approved.',
      _ScanResult.cancelled => 'Camera scan cancelled. No code was confirmed.',
      _ScanResult.invalid =>
        'The scanned code is not a valid Circalog pairing code.',
      _ScanResult.denied =>
        'Camera permission was denied; the code cannot be confirmed.',
      _ScanResult.unavailable =>
        'No camera scanner is available on this device.',
      _ScanResult.error => 'Camera scan failed. No code was confirmed.',
    };
    final resultKey = switch (_scan) {
      _ScanResult.matched => const Key('pairing-scan-match'),
      _ScanResult.mismatch => const Key('pairing-scan-mismatch'),
      _ScanResult.invalid => const Key('pairing-scan-invalid'),
      _ => const Key('pairing-scan-result'),
    };
    return [
      const Text(
        'Scan the QR code shown on the laptop. This phone compares all 32 bytes with its own live session result before approval.',
        key: Key('pairing-confirm-instruction'),
      ),
      const SizedBox(height: 12),
      Text('Local owner: ${_localName ?? ''}'),
      Text('Other diary owner: ${_remoteOwner ?? ''}'),
      const SizedBox(height: 12),
      if (_scanning) const LinearProgressIndicator(),
      Semantics(
        liveRegion: true,
        child: Text(
          _scanning ? 'Scanning the laptop code…' : message,
          key: resultKey,
        ),
      ),
      const SizedBox(height: 12),
      OutlinedButton(
        key: const Key('pairing-scan'),
        onPressed: _scanning || _busy || !session.isOpen ? null : _scanCode,
        child: Text(
          _scan == _ScanResult.matched ? 'Scan again' : 'Scan laptop code',
        ),
      ),
      const SizedBox(height: 8),
      FilledButton(
        key: const Key('pairing-approve'),
        onPressed: matched && !_busy ? _approve : null,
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
                key: Key('pairing-reconnect-${summary.id}'),
                onPressed: _busy ? null : () => _beginReconnect(summary),
                child: const Text('Reconnect'),
              ),
              OutlinedButton(
                key: Key('pairing-unpair-${summary.id}'),
                onPressed: _busy ? null : () => unawaited(_unpair(summary.id)),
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
