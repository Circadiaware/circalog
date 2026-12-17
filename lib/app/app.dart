import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/local_store.dart';
import '../data/pairing/pairing_runtime.dart';
import '../data/sqlite_store.dart';
import '../domain/clock.dart';
import '../domain/event.dart';
import '../domain/event_type.dart';
import '../features/editor/editor_controller.dart';
import '../features/editor/event_editor.dart';
import '../features/graph/graph_screen.dart';
import '../features/history/history_screen.dart';
import '../features/log/log_controller.dart';
import '../features/log/log_screen.dart';
import '../features/more/more_screen.dart';
import '../features/more/profiles_screen.dart';
import '../platform/exchange_files.dart';
import '../platform/haptics.dart';
import '../platform/light_sensor.dart';
import '../platform/platform_light_sensor.dart';
import 'navigation_shell.dart';
import 'night_mode.dart';
import 'strings.dart';
import 'theme.dart';

/// The application root. It owns the durable store and the Log controller; the
/// shell only lays out the four destinations.
class CircalogApp extends StatefulWidget {
  const CircalogApp({
    super.key,
    required this.databasePath,
    this.clock = const SystemClock(),
    this.exchangeFiles = const ExchangeFiles(),
    this.lightSensor = PlatformLightSensor.new,
    this.saveHaptics = const PlatformSaveHaptics(),
    this.pairingRuntime,
    this.onResetPairingCustody,
  });

  /// Absolute path of the durable local SQLite file used by the diary store.
  final String databasePath;
  final Clock clock;
  final ExchangeFiles exchangeFiles;
  final LightSensor Function() lightSensor;
  final SaveHaptics saveHaptics;
  final PairingRuntime? pairingRuntime;
  final Future<void> Function()? onResetPairingCustody;

  @override
  State<CircalogApp> createState() => _CircalogAppState();
}

class _CircalogAppState extends State<CircalogApp> with WidgetsBindingObserver {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  /// The device-local Night setting lives above the shell so the whole app can
  /// swap to the ink surface while Log hides the clock and elapsed labels.
  final NightMode _nightMode = NightMode();
  LocalStore? _store;
  LogController? _controller;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initialise());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _controller?.setForeground(state == AppLifecycleState.resumed);
  }

  Future<void> _initialise() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final previousStore = _store;
    _store = null;
    _controller?.dispose();
    _controller = null;
    if (previousStore != null) {
      await previousStore.close();
    }
    try {
      final store = await SqliteStore.open(widget.databasePath);
      _nightMode.loadFrom(store.settings);
      final controller = LogController(
        store: store,
        clock: widget.clock,
        lightSensor: widget.lightSensor,
        haptics: widget.saveHaptics,
      );
      await controller.load();
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      controller.setForeground(
        lifecycle == null || lifecycle == AppLifecycleState.resumed,
      );
      if (!mounted) {
        controller.dispose();
        await store.close();
        return;
      }
      setState(() {
        _store = store;
        _controller = controller;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = CircalogStrings.localStoreUnavailable;
        _loading = false;
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller?.dispose();
    _nightMode.dispose();
    final store = _store;
    if (store != null) {
      unawaited(store.close());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _nightMode,
      builder: (context, _) => MaterialApp(
        title: CircalogStrings.appTitle,
        navigatorKey: _navigatorKey,
        theme: circalogTheme(night: _nightMode.enabled),
        home: _buildHome(),
      ),
    );
  }

  Widget _buildHome() {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final controller = _controller;
    if (controller == null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(_error ?? CircalogStrings.localStoreUnavailable),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _initialise,
                  child: const Text(CircalogStrings.retry),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final currentPerson = controller.displayedPerson;
        return NavigationShell(
          pages: <Widget?>[
            LogScreen(
              controller: controller,
              nightMode: _nightMode,
              onEditEvent: _editEvent,
              onManagePeople: _openProfiles,
            ),
            if (currentPerson != null)
              HistoryScreen(
                store: controller.store,
                person: currentPerson,
                types: controller.types,
                clock: controller.clock,
                onChanged: () => unawaited(controller.load()),
              )
            else
              null,
            if (currentPerson != null)
              GraphScreen(
                store: controller.store,
                person: currentPerson,
                types: controller.types,
                clock: controller.clock,
                onChanged: () => unawaited(controller.load()),
              )
            else
              null,
            MoreScreen(
              controller: controller,
              files: widget.exchangeFiles,
              pairingRuntime: widget.pairingRuntime,
              onResetPairingCustody: widget.onResetPairingCustody,
              onReset: () => _nightMode.loadFrom(controller.store.settings),
            ),
          ],
        );
      },
    );
  }

  Future<void> _openProfiles() async {
    final controller = _controller;
    final navigator = _navigatorKey.currentState;
    if (controller == null || navigator == null) {
      return;
    }
    await navigator.push<void>(
      MaterialPageRoute<void>(
        builder: (context) => ProfilesScreen(controller: controller),
      ),
    );
  }

  Future<void> _editEvent(EventRecord event) async {
    final controller = _controller;
    final person = controller?.displayedPerson;
    final navigator = _navigatorKey.currentState;
    if (controller == null || person == null || navigator == null) {
      return;
    }
    EventType? type;
    for (final candidate in controller.types) {
      if (candidate.id == event.typeId) {
        type = candidate;
        break;
      }
    }
    if (type == null) {
      return;
    }
    final editor = EditorController(
      store: controller.store,
      event: event,
      type: type,
      person: person,
      clock: controller.clock,
    );
    final saved = await navigator.push<bool>(
      MaterialPageRoute<bool>(
        builder: (context) => EventEditor(controller: editor),
      ),
    );
    editor.dispose();
    if (saved == true) {
      await controller.load();
    }
  }
}
