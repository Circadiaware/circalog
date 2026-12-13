import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/local_store.dart';
import '../data/sqlite_store.dart';
import '../domain/clock.dart';
import '../features/log/log_controller.dart';
import '../features/log/log_screen.dart';
import 'navigation_shell.dart';
import 'strings.dart';
import 'theme.dart';

/// The application root. It owns the durable store and the Log controller; the
/// shell only lays out the four destinations.
class CircalogApp extends StatefulWidget {
  const CircalogApp({super.key, required this.databasePath});

  /// Absolute path of the durable local SQLite file used by the diary store.
  final String databasePath;

  @override
  State<CircalogApp> createState() => _CircalogAppState();
}

class _CircalogAppState extends State<CircalogApp> {
  LocalStore? _store;
  LogController? _controller;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_initialise());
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
      final controller = LogController(
        store: store,
        clock: const SystemClock(),
      );
      await controller.load();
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
    _controller?.dispose();
    final store = _store;
    if (store != null) {
      unawaited(store.close());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: CircalogStrings.appTitle,
      theme: circalogTheme(),
      home: _buildHome(),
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
    return NavigationShell(
      pages: <Widget?>[
        LogScreen(controller: controller),
        null,
        null,
        null,
      ],
    );
  }
}
